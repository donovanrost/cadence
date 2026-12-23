defmodule Cadence.Fleet.ActivationExecution do
  @moduledoc """
  Control-plane executor for binding-set activation generations.

  This boundary resolves one immutable governed binding set, records the next
  operational generation, and hands the complete receiver-owned specification
  to the data plane.
  """

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Fleet.ActivationExecution.{Approval, Preflight}

  alias Cadence.Fleet.ActivationExecution.{Execution, ExecutionLock, ExecutionRow, ExecutionView}

  alias Cadence.Fleet.ActivationExecution.Resume
  alias Cadence.Fleet.ActivationGenerations
  alias Cadence.Fleet.ActivationGenerations.Contracts.BindingSetActivation
  alias Cadence.Fleet.ActivationParticipants
  alias Cadence.Fleet.Activations.Contracts.ApprovedActivation
  alias Cadence.Fleet.BindingSetHash
  alias Cadence.Fleet.Governance
  alias Cadence.Fleet.MissionControl, as: ControlMissions
  alias Cadence.Fleet.MissionControl.Reconciler
  alias Cadence.Fleet.Snapshot
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Repo

  @spec execute(ApprovedActivation.t(), keyword()) ::
          {:ok, Execution.t()} | {:error, term()}
  def execute(%ApprovedActivation{} = approved_activation, opts \\ []) when is_list(opts) do
    # The set is read and hashed for the check, the record and the runtime spec: one hash (QA-14501).
    BindingSetHash.scoped(fn ->
      approved_activation.activation_request_id
      |> ExecutionLock.run(fn -> execute_locked(approved_activation, opts) end)
      |> settle(opts)
    end)
  rescue
    # No connection to run on, or the database dropped before the execution was recorded.
    _exception in [DBConnection.ConnectionError, Postgrex.Error] ->
      {:error, :activation_execution_interrupted}
  end

  @doc """
  Resumes an approved activation whose apply failed or stalled midway (L10): the approver's
  `Retry apply`. See `Cadence.Fleet.ActivationExecution.Resume`.
  """
  def resume(%Scope{} = scope, mission_id, request_id, opts \\ []),
    do: Resume.run(scope, mission_id, request_id, opts)

  defp execute_locked(approved_activation, opts) do
    # A resume records itself here, once it holds the lock (Resume's audit).
    :ok = Keyword.get(opts, :on_locked, fn -> :ok end).()

    with {:ok, execution_row, already_succeeded?} <-
           begin_execution(approved_activation, opts, now(opts)) do
      if already_succeeded? do
        {:ok, ExecutionRow.to_domain(execution_row)}
      else
        execute_and_record(execution_row, approved_activation, opts)
      end
    end
  end

  # Recorded after the lock's connection is given back: it may be the one that dropped.
  defp settle({:interrupted, execution_row, exception}, opts) do
    _ = record_interrupted(execution_row, exception, opts)
    {:error, :activation_execution_interrupted}
  end

  defp settle(result, _opts), do: result

  @doc """
  Approves `request_id` only if its apply could run; otherwise nothing is recorded and the request
  stays pending. Every approve path goes through here (director 11-17): `Cadence.Fleet.ActivationExecution.Approval`.
  """
  @spec approve(Scope.t(), binary(), binary(), keyword()) ::
          {:ok, term(), term(), term()} | {:error, term()}
  def approve(%Scope{} = scope, request_id, reason, opts \\ []),
    do: Approval.approve(scope, request_id, reason, opts)

  @spec approve_and_execute(Scope.t(), binary(), binary(), keyword()) ::
          {:ok, Execution.t()} | {:error, term()}
  def approve_and_execute(%Scope{} = current_scope, request_id, reason, opts \\ []) do
    with {:ok, _request, _decision, approved} <- approve(current_scope, request_id, reason, opts) do
      execute(approved, Keyword.delete(opts, :checks))
    end
  end

  @spec fetch_execution(binary()) :: {:ok, Execution.t()} | {:error, term()}
  def fetch_execution(activation_request_id) when is_binary(activation_request_id) do
    case Repo.get_by(ExecutionRow, activation_request_id: activation_request_id) do
      nil -> {:error, :activation_execution_not_found}
      row -> {:ok, ExecutionRow.to_domain(row)}
    end
  end

  @spec fetch_active_basis(binary(), binary()) ::
          {:ok, BindingSetActivation.t()} | {:error, term()}
  def fetch_active_basis(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    ActivationGenerations.fetch_active_activation(organization_id, mission_id)
  end

  @doc false
  def fetch_active_basis_for_reconciliation(mission_id) when is_binary(mission_id) do
    ActivationGenerations.fetch_active_activation(mission_id)
  end

  @doc false
  def fetch_active_identity_for_reconciliation(mission_id) when is_binary(mission_id) do
    ActivationGenerations.fetch_active_identity(mission_id)
  end

  @doc false
  def list_active_bases, do: ActivationGenerations.list_active_activations()

  defp execute_activation(
         organization_id,
         mission_id,
         %BindingSet{} = binding_set,
         content_sha256,
         opts
       ) do
    persistence_opts = Keyword.put(opts, :binding_set_content_sha256, content_sha256)

    with {:ok, %BindingSetActivation{} = activation} <-
           record_activation(
             organization_id,
             mission_id,
             binding_set.binding_set_id,
             binding_set.version,
             persistence_opts
           ),
         {:ok, _mission_control} <- ControlMissions.ensure_started(mission_id),
         {:ok, _generation_applied} <-
           Reconciler.apply_generation(mission_id, activation, binding_set) do
      {:ok, activation}
    end
  end

  # The set the apply runs, and its hash: the one the approval already read and hashed when it
  # was handed down for this very version (immutable), else read and hashed here. Hashed once: the
  # content check, the recorded activation and the runtime spec all name the same set.
  defp binding_set_of(
         %{binding_set_id: id, binding_set_version: version},
         %{binding_set_id: id, binding_set_version: version} = prepared
       ),
       do: {:ok, prepared.binding_set, prepared.content_sha256}

  defp binding_set_of(approved_activation, _prepared) do
    with {:ok, %BindingSet{} = binding_set} <-
           Governance.fetch_binding_set(
             approved_activation.organization_id,
             approved_activation.mission_id,
             approved_activation.binding_set_id,
             approved_activation.binding_set_version
           ) do
      {:ok, binding_set, BindingSetHash.content_sha256(binding_set)}
    end
  end

  defp execute_and_record(execution_row, approved_activation, opts) do
    result =
      with {:ok, %BindingSet{} = binding_set, content_sha256} <-
             binding_set_of(approved_activation, Keyword.get(opts, :prepared)),
           opts = Keyword.delete(opts, :prepared),
           :ok <-
             Preflight.run_checks(
               approved_activation,
               binding_set,
               [executing?: true, content_sha256: content_sha256] ++ opts
             ),
           {:ok, %BindingSetActivation{} = activation} <-
             execute_activation(
               approved_activation.organization_id,
               approved_activation.mission_id,
               binding_set,
               content_sha256,
               opts
               |> Keyword.put(
                 :activation_request_id,
                 approved_activation.activation_request_id
               )
               |> Keyword.put(:metadata, approved_activation.metadata)
             ),
           :ok <-
             ActivationParticipants.after_activation(
               approved_activation.organization_id,
               approved_activation.mission_id,
               %{
                 stage: :converged,
                 origin: :activation,
                 impacts: [],
                 outputs: %{},
                 binding_set: binding_set,
                 applied: applied(approved_activation.metadata),
                 fetch_active: fn ->
                   ActivationGenerations.fetch_active_activation(
                     approved_activation.organization_id,
                     approved_activation.mission_id
                   )
                 end
               }
             ) do
        complete_execution(execution_row, activation, now(opts))
      end

    case result do
      {:ok, %Execution{} = execution} ->
        {:ok, execution}

      {:error, %module{} = exception}
      when module in [DBConnection.ConnectionError, Postgrex.Error] ->
        {:interrupted, execution_row, exception}

      {:error, reason} ->
        _ = fail_execution(execution_row, reason, now(opts))
        {:error, reason}
    end
  rescue
    # The database dropped mid-way (a connection closed or timed out). Each step is idempotent, so
    # the execution is recorded failed (by `settle/2`) and can be resumed; never left silently in
    # progress.
    exception in [DBConnection.ConnectionError, Postgrex.Error] ->
      {:interrupted, execution_row, exception}
  end

  defp record_interrupted(execution_row, exception, opts) do
    fail_execution(
      execution_row,
      {:activation_execution_interrupted, Exception.message(exception)},
      now(opts)
    )
  rescue
    # Still unreachable: the row stays in progress, which a resume treats as stalled.
    _exception in [DBConnection.ConnectionError, Postgrex.Error] -> :error
  end

  defp begin_execution(approved_activation, opts, started_at) do
    case Repo.get_by(ExecutionRow,
           activation_request_id: approved_activation.activation_request_id
         ) do
      %ExecutionRow{status: :succeeded} = row ->
        {:ok, row, true}

      # Failed or stalled, and this executor holds the lock: start it again.
      %ExecutionRow{} = row ->
        row
        |> ExecutionRow.restart_changeset(executor_actor(opts), started_at)
        |> Repo.update()
        |> case do
          {:ok, row} -> {:ok, row, false}
          {:error, changeset} -> {:error, changeset}
        end

      nil ->
        execution =
          Execution.new(%{
            activation_request_id: approved_activation.activation_request_id,
            organization_id: approved_activation.organization_id,
            mission_id: approved_activation.mission_id,
            status: :in_progress,
            executor_actor_document: executor_actor(opts),
            activation_id: nil,
            generation: nil,
            binding_set_content_sha256: approved_activation.binding_set_content_sha256,
            error_document: %{},
            started_at: started_at,
            completed_at: nil
          })

        case Repo.insert(ExecutionRow.changeset(execution)) do
          {:ok, row} -> {:ok, row, false}
          {:error, changeset} -> {:error, changeset}
        end
    end
  end

  defp complete_execution(execution_row, activation, completed_at) do
    execution_row
    |> ExecutionRow.completion_changeset(%{
      status: :succeeded,
      activation_id: activation.activation_id,
      generation: activation.generation,
      error_document: %{},
      completed_at: completed_at
    })
    |> Repo.update()
    |> case do
      {:ok, row} -> {:ok, ExecutionRow.to_domain(row)}
      {:error, changeset} -> {:error, changeset}
    end
  end

  defp fail_execution(execution_row, reason, completed_at) do
    execution_row
    |> ExecutionRow.completion_changeset(%{
      status: :failed,
      error_document: %{"reason" => inspect(reason), "code" => error_code(reason)},
      completed_at: completed_at
    })
    |> Repo.update()
  end

  # A stable code for the console (the reason's atom), beside the inspected reason.
  defp error_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp error_code({reason, _detail}) when is_atom(reason), do: Atom.to_string(reason)
  defp error_code(_reason), do: nil

  @doc "Whether an approval of `request` could apply: `Cadence.Fleet.ActivationExecution.Preflight.run/2`."
  @spec preflight(map(), keyword()) :: :ok | {:error, term()}
  def preflight(request, opts \\ []), do: Preflight.run(request, opts)

  @doc "The deterministic checks both an apply and an approval run: `Cadence.Fleet.ActivationExecution.Preflight.checks/0`."
  def deterministic_check_list, do: Preflight.checks()

  # The words and rules the console's activation rows and the Now item both tell (ux U41).

  @doc "Whether an execution failed, or stalled with no executor holding its lock."
  @spec stuck_execution?(map(), DateTime.t()) :: boolean()
  def stuck_execution?(execution, %DateTime{} = now), do: ExecutionView.stuck?(execution, now)

  @doc "When an execution became a problem: its failure, else its start."
  @spec execution_since(map()) :: DateTime.t()
  def execution_since(execution), do: ExecutionView.since(execution)

  @doc "What the approved request activates, for an execution's sentences."
  @spec describe_activation(binary()) :: map()
  def describe_activation(request_id), do: ExecutionView.describe(request_id)

  @doc "The sentence for a failed or stalled execution (ux U41)."
  @spec execution_error_sentence(atom(), binary() | nil, map(), [binary()]) :: binary()
  def execution_error_sentence(status, code, execution, spacecraft_ids),
    do: ExecutionView.error_sentence(status, code, execution, spacecraft_ids)

  @doc "Whether a failed apply can be retried: `Cadence.Fleet.ActivationExecution.Resume.retryable_code?/1`."
  @spec retryable_error_code?(binary() | nil) :: boolean()
  def retryable_error_code?(code), do: Resume.retryable_code?(code)

  defp executor_actor(opts) do
    Keyword.get(opts, :executor_actor_document, %{
      "kind" => "service",
      "id" => "cadence:activation_executor",
      "display_name" => "Cadence Activation Executor"
    })
  end

  defp now(opts) do
    datetime = Keyword.get(opts, :now, DateTime.utc_now())
    {microsecond, _precision} = datetime.microsecond
    %{datetime | microsecond: {microsecond, 6}}
  end

  defp record_activation(nil, mission_id, binding_set_id, version, opts) do
    ActivationGenerations.record_binding_set_activation(mission_id, binding_set_id, version, opts)
  end

  defp record_activation(organization_id, mission_id, binding_set_id, version, opts) do
    ActivationGenerations.record_binding_set_activation(
      organization_id,
      mission_id,
      binding_set_id,
      version,
      opts
    )
  end

  # TelemetryDecom runs in the data plane and can't read stored fleets; hand it the entries.
  defp applied(%{"spacecraft_configuration_version" => 2} = metadata) do
    case Snapshot.entries(metadata) do
      {:ok, entries} -> {:fleet, entries}
      {:error, _reason} -> metadata
    end
  end

  defp applied(metadata), do: metadata
end
