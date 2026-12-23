defmodule Cadence.Fleet.ActivationGenerations do
  @moduledoc """
  Durable activation control plane for mission-scoped binding-set bases.
  """

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Fleet.ActivationGenerations.ApprovalAdmission
  alias Cadence.Fleet.ActivationGenerations.Receipts
  alias Cadence.Fleet.ActivationGenerations.SpacecraftAdmission, as: ConfigurationActivation
  alias Cadence.Platform.ScopedReadUpdates

  import Ecto.Query

  alias Ecto.Changeset
  alias Ecto.Multi

  alias Cadence.Fleet.ActivationGenerations.{ActiveBindingSetRow, BindingSetActivationRow}
  alias Cadence.Fleet.ActivationGenerations.Contracts.BindingSetActivation

  alias Cadence.Fleet.ActivationGenerations.Contracts.Facts

  alias Cadence.Fleet.ActivationGenerations.Contracts.OperationalEvents, as: ActivationEvents
  alias Cadence.Fleet.ActivationLocks
  alias Cadence.Fleet.Governance
  alias Cadence.Platform.EventBus
  alias Cadence.Platform.Missions
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.Repo

  @doc """
  The content hash recorded when a binding-set version was activated (its latest activation), or
  nil if it never was. What a replay of a historic version holds the stored set to, instead of the
  hash computed from the set it just read (CB-9, #512).
  """
  @spec recorded_content_sha256(binary(), binary(), pos_integer()) :: binary() | nil
  def recorded_content_sha256(mission_id, binding_set_id, version)
      when is_binary(mission_id) and is_binary(binding_set_id) and is_integer(version) do
    from(row in BindingSetActivationRow,
      where:
        row.mission_id == ^mission_id and row.binding_set_id == ^binding_set_id and
          row.binding_set_version == ^version and not is_nil(row.binding_set_content_sha256),
      order_by: [desc: row.generation],
      limit: 1,
      select: row.binding_set_content_sha256
    )
    |> Repo.one()
  end

  @doc false
  @spec record_binding_set_activation(binary(), binary(), binary(), pos_integer(), keyword()) ::
          {:ok, BindingSetActivation.t()} | {:error, term()}
  def record_binding_set_activation(organization_id, mission_id, binding_set_id, version, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(binding_set_id) and
             is_integer(version) and version > 0 and is_list(opts) do
    with {:ok, _mission} <- Missions.fetch_mission(organization_id, mission_id),
         {:ok, _content_hash} <- Keyword.fetch(opts, :binding_set_content_sha256) do
      persist_activation(
        %{
          organization_id: organization_id,
          mission_id: mission_id,
          activation_request_id: Keyword.get(opts, :activation_request_id),
          binding_set_id: binding_set_id,
          binding_set_version: version,
          binding_set_content_sha256: Keyword.fetch!(opts, :binding_set_content_sha256),
          metadata: Keyword.get(opts, :metadata, %{}),
          activated_at: Keyword.get(opts, :activated_at, DateTime.utc_now())
        },
        Keyword.get(opts, :event_bus, EventBus)
      )
    end
  end

  @doc false
  @spec record_binding_set_activation(binary(), binary(), pos_integer(), keyword()) ::
          {:ok, BindingSetActivation.t()} | {:error, term()}
  def record_binding_set_activation(mission_id, binding_set_id, version, opts)
      when is_binary(mission_id) and is_binary(binding_set_id) and is_integer(version) and
             version > 0 and is_list(opts) do
    with {:ok, _content_hash} <- Keyword.fetch(opts, :binding_set_content_sha256) do
      persist_activation(
        %{
          organization_id: Missions.organization_id_for_mission(mission_id),
          mission_id: mission_id,
          activation_request_id: Keyword.get(opts, :activation_request_id),
          binding_set_id: binding_set_id,
          binding_set_version: version,
          binding_set_content_sha256: Keyword.fetch!(opts, :binding_set_content_sha256),
          metadata: Keyword.get(opts, :metadata, %{}),
          activated_at: Keyword.get(opts, :activated_at, DateTime.utc_now())
        },
        Keyword.get(opts, :event_bus, EventBus),
        Keyword.get(opts, :publish, true)
      )
    end
  end

  @doc "Runs a bounded command-authoring operation while its active generation is locked."
  def with_locked_command_basis(organization_id, mission_id, operation)
      when is_function(operation, 1) do
    Repo.transaction(fn ->
      row =
        ActiveBindingSetRow
        |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
        |> where([row], fragment("octet_length(?::text)", row.metadata) <= 65_536)
        |> lock("FOR SHARE")
        |> Repo.one()

      result =
        case row do
          nil -> {:error, :command_authoring_basis_unavailable}
          row -> operation.(ActiveBindingSetRow.to_domain(row))
        end

      case result do
        {:ok, value} -> value
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @spec fetch_active_activation(binary()) :: {:ok, BindingSetActivation.t()} | {:error, term()}
  def fetch_active_activation(mission_id) when is_binary(mission_id) do
    case Repo.get(ActiveBindingSetRow, mission_id) do
      nil ->
        {:error, :no_active_binding_set}

      %ActiveBindingSetRow{} = active_basis_row ->
        {:ok, ActiveBindingSetRow.to_domain(active_basis_row)}
    end
  end

  @doc "Reads the durable activation identity without loading fleet configuration metadata."
  def fetch_active_identity(mission_id) when is_binary(mission_id) do
    fields = BindingSetActivation.identity_fields()

    query =
      from(row in ActiveBindingSetRow,
        where: row.mission_id == ^mission_id,
        select: map(row, ^fields)
      )

    case Repo.one(query) do
      nil -> {:error, :no_active_binding_set}
      identity -> {:ok, identity}
    end
  end

  @spec fetch_active_activation(binary(), binary()) ::
          {:ok, BindingSetActivation.t()} | {:error, term()}
  def fetch_active_activation(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    case Repo.get_by(ActiveBindingSetRow,
           organization_id: organization_id,
           mission_id: mission_id
         ) do
      nil ->
        {:error, :no_active_binding_set}

      %ActiveBindingSetRow{} = active_basis_row ->
        {:ok, ActiveBindingSetRow.to_domain(active_basis_row)}
    end
  end

  @spec fetch_active_binding_set(binary()) ::
          {:ok, BindingSet.t()} | {:error, term()}
  def fetch_active_binding_set(mission_id) when is_binary(mission_id) do
    with {:ok, %BindingSetActivation{} = activation} <- fetch_active_activation(mission_id) do
      Governance.fetch_binding_set(
        activation.mission_id,
        activation.binding_set_id,
        activation.binding_set_version
      )
    end
  end

  @spec fetch_active_binding_set(binary(), binary()) ::
          {:ok, BindingSet.t()} | {:error, term()}
  def fetch_active_binding_set(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    with {:ok, %BindingSetActivation{} = activation} <-
           fetch_active_activation(organization_id, mission_id) do
      Governance.fetch_binding_set(
        organization_id,
        activation.mission_id,
        activation.binding_set_id,
        activation.binding_set_version
      )
    end
  end

  @spec list_activations(binary()) :: [BindingSetActivation.t()]
  def list_activations(mission_id) when is_binary(mission_id) do
    BindingSetActivationRow
    |> where([activation_row], activation_row.mission_id == ^mission_id)
    |> order_by([activation_row],
      desc: activation_row.activated_at,
      desc: activation_row.activation_id
    )
    |> Repo.all()
    |> Enum.map(&BindingSetActivationRow.to_domain/1)
  end

  @spec list_activations(binary(), binary()) :: [BindingSetActivation.t()]
  def list_activations(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    BindingSetActivationRow
    |> where(
      [activation_row],
      activation_row.organization_id == ^organization_id and
        activation_row.mission_id == ^mission_id
    )
    |> order_by([activation_row],
      desc: activation_row.activated_at,
      desc: activation_row.activation_id
    )
    |> Repo.all()
    |> Enum.map(&BindingSetActivationRow.to_domain/1)
  end

  @doc false
  @spec list_active_activations() :: [BindingSetActivation.t()]
  def list_active_activations do
    ActiveBindingSetRow
    |> Repo.all()
    |> Enum.map(&ActiveBindingSetRow.to_domain/1)
  end

  defp upsert_active_basis_row(repo, %BindingSetActivation{} = activation) do
    changeset = ActiveBindingSetRow.changeset(activation)

    case repo.insert(
           changeset,
           on_conflict: [
             set: [
               activation_id: activation.activation_id,
               activation_request_id: activation.activation_request_id,
               generation: activation.generation,
               binding_set_id: activation.binding_set_id,
               binding_set_version: activation.binding_set_version,
               binding_set_content_sha256: activation.binding_set_content_sha256,
               metadata: ActiveBindingSetRow.metadata_document(activation.metadata),
               activated_at: activation.activated_at
             ]
           ],
           conflict_target: [:mission_id]
         ) do
      {:ok, %ActiveBindingSetRow{} = active_basis_row} ->
        {:ok, active_basis_row}

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp persist_activation_operational_event(repo, %BindingSetActivation{} = activation) do
    OperationalEvents.persist_event(
      repo,
      ActivationEvents.from_binding_set_activation(activation)
    )
  end

  @doc """
  Publishes an activation's facts and read updates. Callers that persisted it with
  `publish: false` inside their own transaction call this after their commit.
  """
  @spec publish_activation(BindingSetActivation.t(), module()) :: :ok
  def publish_activation(%BindingSetActivation{} = activation, event_bus \\ EventBus) do
    Facts.publish(event_bus, activation)

    announce_commanding(activation)

    ScopedReadUpdates.publish(
      :spacecraft_configuration_changed,
      activation.organization_id,
      activation.mission_id
    )

    :ok
  end

  # `:ungrouped` (the mission topic only): correct only while no command-group view reads the
  # active generation. A group view that starts to must name its group here instead (DEC-R79-2).
  defp announce_commanding(activation) do
    ScopedReadUpdates.publish(
      :commanding_changed,
      activation.organization_id,
      activation.mission_id,
      :ungrouped
    )
  end

  defp persist_activation(attrs, event_bus, publish? \\ true) do
    Multi.new()
    |> Multi.run(:approval_admission, fn _repo, _changes ->
      ApprovalAdmission.lock_and_admit(attrs)
    end)
    |> Multi.run(:generation_lock, fn repo, _changes ->
      acquire_generation_lock(repo, attrs.mission_id)
    end)
    |> Multi.run(:generation, fn repo, _changes ->
      {:ok, next_generation(repo, attrs.mission_id)}
    end)
    |> Multi.run(:activation_record, fn repo, %{generation: generation} ->
      find_or_insert_activation(repo, attrs, generation)
    end)
    |> Multi.run(:active_basis_row, fn repo, %{activation_record: activation_record} ->
      maybe_upsert_active_basis(repo, activation_record)
    end)
    |> Multi.run(:operational_event, fn repo, %{activation_record: activation_record} ->
      maybe_persist_activation_operational_event(repo, activation_record)
    end)
    # Admitting a fleet locks and re-checks every reviewed spacecraft (up to the review batch);
    # the default 15 s transaction timeout is too short at fleet scale.
    |> Repo.transaction(timeout: 120_000)
    |> case do
      {:ok, %{activation_record: %{row: activation_row, inserted?: inserted?}}} ->
        activation = BindingSetActivationRow.to_domain(activation_row)

        if inserted? and publish? do
          Facts.publish(event_bus, activation)

          announce_commanding(activation)
        end

        if inserted? and publish?,
          do:
            ScopedReadUpdates.publish_result(
              {:ok, activation},
              :spacecraft_configuration_changed,
              activation.organization_id,
              activation.mission_id
            )

        {:ok, activation}

      {:error, _operation, %Changeset{} = changeset, _changes_so_far} ->
        {:error, changeset}

      {:error, _operation, reason, _changes_so_far} ->
        {:error, reason}
    end
  end

  defp find_or_insert_activation(repo, attrs, generation) do
    case existing_activation(repo, attrs.activation_request_id) do
      %BindingSetActivationRow{} = row ->
        {:ok, %{row: row, inserted?: false}}

      nil ->
        insert_admitted_activation(repo, attrs, generation)
    end
  end

  defp insert_admitted_activation(repo, attrs, generation) do
    with {:ok, _admission} <- ConfigurationActivation.admit(attrs) do
      changeset =
        attrs
        |> Map.put(:generation, generation)
        |> BindingSetActivation.new()
        |> BindingSetActivationRow.changeset()

      case repo.insert(changeset) do
        {:ok, row} -> {:ok, %{row: row, inserted?: true}}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp existing_activation(_repo, nil), do: nil

  defp existing_activation(repo, activation_request_id) do
    repo.get_by(BindingSetActivationRow, activation_request_id: activation_request_id)
  end

  defp maybe_upsert_active_basis(repo, %{row: row, inserted?: true}) do
    upsert_active_basis_row(repo, BindingSetActivationRow.to_domain(row))
  end

  defp maybe_upsert_active_basis(_repo, %{inserted?: false}), do: {:ok, :unchanged}

  defp maybe_persist_activation_operational_event(repo, %{row: row, inserted?: true}) do
    persist_activation_operational_event(repo, BindingSetActivationRow.to_domain(row))
  end

  defp maybe_persist_activation_operational_event(_repo, %{inserted?: false}),
    do: {:ok, :unchanged}

  # The lock order (policy, generation, configuration) is Governance.ActivationLocks'.
  defp acquire_generation_lock(repo, mission_id),
    do: ActivationLocks.generation(repo, mission_id)

  defp next_generation(repo, mission_id) do
    BindingSetActivationRow
    |> where([activation], activation.mission_id == ^mission_id)
    |> select([activation], max(activation.generation))
    |> repo.one()
    |> case do
      nil -> 1
      generation -> generation + 1
    end
  end

  @doc """
  The newest generation the runtime has applied, with when: the basis a read runs against
  (`Receipts.latest/2`).
  """
  @spec latest_receipt(binary(), binary()) :: {BindingSetActivation.t(), DateTime.t()} | nil
  def latest_receipt(organization_id, mission_id),
    do: Receipts.latest(organization_id, mission_id)

  @doc "The generations in force over a window, split at its start (`Receipts.timeline/5`)."
  @spec receipt_timeline(binary(), binary(), DateTime.t(), DateTime.t(), pos_integer()) ::
          {[{DateTime.t(), binary() | nil}], boolean()}
  def receipt_timeline(organization_id, mission_id, from, to, limit),
    do: Receipts.timeline(organization_id, mission_id, from, to, limit)

  @doc "The model revision a spacecraft ran at an instant (`Receipts.revision_at/4`)."
  @spec revision_at(binary(), binary(), binary(), DateTime.t()) :: binary() | nil
  def revision_at(organization_id, mission_id, spacecraft_id, at),
    do: Receipts.revision_at(organization_id, mission_id, spacecraft_id, at)

  @doc "The spacecraft on each model revision at an instant (`Receipts.revisions_at/3`)."
  @spec revisions_at(binary(), binary(), DateTime.t()) :: %{binary() => [binary()]}
  def revisions_at(organization_id, mission_id, at),
    do: Receipts.revisions_at(organization_id, mission_id, at)
end
