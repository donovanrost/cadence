defmodule Cadence.Control.Missions.Reconciler do
  @moduledoc """
  Mission control owner that converges durable active-basis generations into
  the data plane.
  """

  use GenServer

  require Logger

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Control.ActivationExecution
  alias Cadence.Control.ActivationGenerations.Contracts.BindingSetActivation
  alias Cadence.Control.ActivationGenerations.Receipts
  alias Cadence.Control.Missions.MissionRuntime
  alias Cadence.Control.Missions.Reconciler.AdmissionLog
  alias Cadence.Control.Missions.RuntimeStatus
  alias Cadence.Control.ModelPromotion
  alias Cadence.Control.ProcessNamespace
  alias Cadence.Control.ScidRoutes.Reconciler, as: ScidRoutesReconciler
  alias Cadence.Data.MissionGenerations, as: RuntimeMissions
  alias Cadence.Data.ProcessNamespace, as: RuntimeProcessNamespace
  alias Cadence.Data.Runtime.Contracts.GenerationApplied
  alias Cadence.Data.Runtime.Contracts.MissionRuntimeSpec
  alias Cadence.Data.Semantics.Observations
  alias Cadence.Management.Governance
  alias Cadence.Management.MissionModels
  alias Cadence.Platform.ExtensionPorts
  alias Cadence.Semantics.PlanDecoder

  @default_safety_poll_interval_ms 30_000

  def start_link(opts) when is_list(opts) do
    mission_id = Keyword.fetch!(opts, :mission_id)
    process_namespace = process_namespace(opts)

    GenServer.start_link(__MODULE__, opts,
      name: MissionRuntime.reconciler_name(process_namespace, mission_id)
    )
  end

  @spec apply_generation(binary(), BindingSetActivation.t(), BindingSet.t()) ::
          {:ok, GenerationApplied.t()} | {:error, term()}
  def apply_generation(
        mission_id,
        %BindingSetActivation{} = activation,
        %BindingSet{} = binding_set
      ) do
    apply_generation(ProcessNamespace.default(), mission_id, activation, binding_set)
  end

  @spec apply_generation(
          ProcessNamespace.t(),
          binary(),
          BindingSetActivation.t(),
          BindingSet.t()
        ) :: {:ok, GenerationApplied.t()} | {:error, term()}
  def apply_generation(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        %BindingSetActivation{} = activation,
        %BindingSet{} = binding_set
      ) do
    GenServer.call(
      MissionRuntime.reconciler_name(process_namespace, mission_id),
      {:apply_generation, activation, binding_set},
      :infinity
    )
  end

  @spec reconcile(binary()) :: {:ok, GenerationApplied.t()} | {:error, term()}
  def reconcile(mission_id) when is_binary(mission_id),
    do: reconcile(ProcessNamespace.default(), mission_id)

  @spec reconcile(ProcessNamespace.t(), binary()) ::
          {:ok, GenerationApplied.t()} | {:error, term()}
  def reconcile(%ProcessNamespace{} = process_namespace, mission_id) when is_binary(mission_id) do
    GenServer.call(
      MissionRuntime.reconciler_name(process_namespace, mission_id),
      :reconcile,
      :infinity
    )
  end

  @spec snapshot(binary()) :: map()
  def snapshot(mission_id) when is_binary(mission_id),
    do: snapshot(ProcessNamespace.default(), mission_id)

  @spec snapshot(ProcessNamespace.t(), binary()) :: map()
  def snapshot(%ProcessNamespace{} = process_namespace, mission_id) when is_binary(mission_id) do
    GenServer.call(MissionRuntime.reconciler_name(process_namespace, mission_id), :snapshot)
  end

  @doc """
  Waits until all reconciliation work sent before this call has settled.

  The periodic safety timer may remain scheduled.
  """
  @spec await_settled(binary()) :: {:ok, map()} | {:error, :noproc}
  def await_settled(mission_id) when is_binary(mission_id),
    do: await_settled(ProcessNamespace.default(), mission_id)

  @spec await_settled(ProcessNamespace.t(), binary()) :: {:ok, map()} | {:error, :noproc}
  def await_settled(%ProcessNamespace{} = process_namespace, mission_id)
      when is_binary(mission_id) do
    {:ok,
     GenServer.call(
       MissionRuntime.reconciler_name(process_namespace, mission_id),
       :await_settled,
       :infinity
     )}
  catch
    :exit, {:noproc, _details} -> {:error, :noproc}
    :exit, {:normal, _details} -> {:error, :noproc}
  end

  @impl true
  def code_change(_old_version, state, _extra),
    do: {:ok, Map.put(state, :applied_basis, nil)}

  @impl true
  def init(opts) do
    state = %{
      mission_id: Keyword.fetch!(opts, :mission_id),
      process_namespace: process_namespace(opts),
      runtime_process_namespace: runtime_process_namespace(opts),
      desired_generation: nil,
      applied_generation: nil,
      last_observation: nil,
      last_error: nil,
      # 2026-11-12: when applying the desired generation started failing, and when the runtime
      # last applied one (MissionRuntimeStatus; the console's runtime banner).
      failing_since: nil,
      applied_at: nil,
      applied_basis: nil,
      safety_poll_interval_ms:
        Keyword.get(opts, :safety_poll_interval_ms, @default_safety_poll_interval_ms),
      safety_poll?: Keyword.get(opts, :safety_poll?, true),
      safety_timer: nil
    }

    if Keyword.get(opts, :reconcile_on_start?, true) do
      {:ok, state, {:continue, :reconcile}}
    else
      {:ok, state}
    end
  end

  @impl true
  def handle_continue(:reconcile, state) do
    {_reply, state} = reconcile_and_record(state)
    {:noreply, schedule_safety_poll(state)}
  end

  @impl true
  def handle_call(
        {:apply_generation, %BindingSetActivation{} = activation, %BindingSet{} = binding_set},
        _from,
        state
      ) do
    {reply, state} = apply_state(state, activation, binding_set)
    {:reply, reply, state}
  end

  def handle_call(:reconcile, _from, state) do
    {reply, state} = reconcile_and_record(state)
    {:reply, reply, state}
  end

  def handle_call(:snapshot, _from, state) do
    {:reply, snapshot_from_state(state), state}
  end

  def handle_call(:await_settled, _from, state) do
    {:reply, snapshot_from_state(state), state}
  end

  @impl true
  def handle_info(:safety_reconcile, state) do
    {_reply, state} = reconcile_and_record(%{state | safety_timer: nil})
    {:noreply, schedule_safety_poll(state)}
  end

  # The status debounce passed (U91): record again so the newly visible item is announced at
  # once, not at the next 30 s poll. Nothing else changes.
  def handle_info(:runtime_status_check, state) do
    :ok = RuntimeStatus.record(state, nil)
    {:noreply, state}
  end

  # Every reconcile records the mission's runtime status (MissionRuntimeStatus), so /counts and
  # the attention read never call this process; and says, once, when admission starts failing,
  # changes reason or recovers (11-17: it failed for minutes with nothing logged).
  defp reconcile_and_record(state) do
    {reply, next} = reconcile_state(state)
    :ok = RuntimeStatus.record(next, desired_activation(state, next))
    :ok = AdmissionLog.transition(state, next)
    maybe_check_status(state, next)
    {reply, next}
  end

  defp maybe_check_status(%{failing_since: nil}, %{failing_since: %DateTime{}}),
    do: Process.send_after(self(), :runtime_status_check, RuntimeStatus.debounce_ms() + 500)

  defp maybe_check_status(_state, _next), do: :ok

  # The activation's time and change set, read only when the desired generation is new.
  defp desired_activation(%{desired_generation: generation}, %{desired_generation: generation})
       when is_integer(generation),
       do: nil

  defp desired_activation(_previous, next) do
    case ActivationExecution.fetch_active_basis_for_reconciliation(next.mission_id) do
      {:ok, %BindingSetActivation{} = activation} -> activation
      _none -> nil
    end
  rescue
    _exception -> nil
  end

  defp reconcile_state(state) do
    case ActivationExecution.fetch_active_identity_for_reconciliation(state.mission_id) do
      {:ok, identity} ->
        case confirm_unchanged(state, identity) do
          {:ok, observation} ->
            {{:ok, observation},
             %{state | last_observation: observation, last_error: nil, failing_since: nil}}

          :rebuild ->
            materialize_and_apply(state)
        end

      {:error, reason} = error ->
        reconciliation_error(state, error, reason)
    end
  rescue
    # A generation that can't be built (2026-11-12: a stored model that wouldn't decode) is a
    # reconciliation error, not a crash: crashing lost the state, then the supervisor gave up
    # after 128 restarts and nothing said so. Keep polling and report it.
    exception ->
      Logger.error(
        "Mission runtime reconcile failed for #{state.mission_id}: " <>
          Exception.format(:error, exception, __STACKTRACE__)
      )

      reason = {:reconcile_crashed, Exception.message(exception)}
      {{:error, reason}, failing(%{state | last_error: reason, applied_basis: nil})}
  end

  defp failing(%{failing_since: nil} = state), do: %{state | failing_since: DateTime.utc_now()}
  defp failing(state), do: state

  defp confirm_unchanged(%{applied_basis: %{durable: identity, runtime: guard}} = state, identity) do
    if MissionRuntimeSpec.reconciliation_guard_current?(guard) do
      case RuntimeMissions.confirm_applied(
             state.runtime_process_namespace,
             state.mission_id,
             guard.identity
           ) do
        {:ok, observation} -> {:ok, observation}
        _other -> :rebuild
      end
    else
      :rebuild
    end
  end

  defp confirm_unchanged(_state, _identity), do: :rebuild

  defp materialize_and_apply(state) do
    case ActivationExecution.fetch_active_basis_for_reconciliation(state.mission_id) do
      {:ok, %BindingSetActivation{} = activation} -> admit_and_apply(state, activation)
      {:error, reason} = error -> reconciliation_error(state, error, reason)
    end
  end

  # A version the runtime refuses to admit (its stored hash isn't the activation's, an artifact or
  # member isn't the version's, #450) is a failure of this generation, said as one.
  defp admit_and_apply(state, activation) do
    case fetch_binding_set(activation) do
      {:ok, binding_set} ->
        apply_state(state, activation, binding_set)

      {:error, reason} = error ->
        {error,
         failing(%{
           state
           | desired_generation: activation.generation,
             applied_basis: nil,
             last_error: reason
         })}
    end
  end

  defp reconciliation_error(state, error, :no_active_binding_set),
    do: {error, %{state | last_error: nil, applied_basis: nil, failing_since: nil}}

  defp reconciliation_error(state, error, reason),
    do: {error, failing(%{state | last_error: reason, applied_basis: nil})}

  defp apply_state(state, activation, binding_set) do
    with :ok <- matching_mission(state.mission_id, activation.mission_id),
         {:ok, %MissionRuntimeSpec{} = runtime_spec} <- runtime_spec(activation, binding_set),
         # The routes first: a partition of this generation starts with its endpoint's routes.
         :ok <- push_scid_routes(state, runtime_spec),
         {:ok, %GenerationApplied{} = observation} <-
           RuntimeMissions.apply(state.runtime_process_namespace, runtime_spec),
         :ok <- record_receipt(state.applied_basis, activation, observation.applied_at) do
      retire_dropped_rules(state.applied_basis, activation, runtime_spec, observation.applied_at)

      {{:ok, observation},
       %{
         state
         | desired_generation: activation.generation,
           applied_generation: observation.generation,
           last_observation: observation,
           last_error: nil,
           failing_since: nil,
           applied_at: observation.applied_at,
           applied_basis: %{
             durable: BindingSetActivation.identity(activation),
             runtime: MissionRuntimeSpec.reconciliation_guard(runtime_spec)
           }
       }}
    else
      {:error, reason} = error ->
        {error,
         failing(%{
           state
           | desired_generation: activation.generation,
             applied_basis: nil,
             last_error: reason
         })}
    end
  end

  # A doubt refuses no frame: routes that can't be pushed don't stop a generation being applied (the
  # push is retried on the reconciler's clock and after a refusal).
  defp push_scid_routes(state, runtime_spec) do
    _ = ScidRoutesReconciler.push(state.process_namespace, state.mission_id, runtime_spec)
    :ok
  end

  # A new generation drops the rules its plan no longer has: their open episodes clear with
  # `rule_retired` and their states go (#451 T3b). Once per generation (the receipt's gate), best
  # effort: a failure is logged and the next generation's run, or a restart's, repeats it (it is
  # idempotent), so it never fails the application of a generation. Only a ready monitoring plan
  # says what is live; a mission model with none (or an activation with no organization)
  # retires nothing.
  defp retire_dropped_rules(basis, activation, runtime_spec, applied_at) do
    if is_nil(basis) or basis.durable != BindingSetActivation.identity(activation) do
      do_retire_dropped_rules(activation, runtime_spec, applied_at)
    end

    :ok
  end

  defp do_retire_dropped_rules(%BindingSetActivation{organization_id: nil}, _spec, _at), do: :ok

  defp do_retire_dropped_rules(activation, runtime_spec, applied_at) do
    case live_groups(activation, runtime_spec, applied_at) do
      {:ok, groups} ->
        case Observations.retire_rules(
               activation.organization_id,
               activation.mission_id,
               groups,
               activation.activation_id,
               applied_at,
               activation.generation
             ) do
          {:ok, _counts} ->
            :ok

          {:error, reason} ->
            Logger.warning(
              "retiring dropped rules failed for #{activation.mission_id}: #{inspect(reason)}"
            )
        end

      :unknown ->
        :ok
    end
  end

  # What the generation keeps, per group of spacecraft: each revision in use (a craft runs the head
  # of its composition, `GenerationReceipts.revisions_at/3`) with its own compiled monitoring plan; a
  # mission with no per-craft assignment keeps the activation's plan on every craft. Any plan that
  # is not ready, or not there, is a doubt, and a doubt retires nothing.
  @doc false
  def live_groups(activation, runtime_spec, applied_at) do
    case Receipts.revisions_at(
           activation.organization_id,
           activation.mission_id,
           applied_at
         ) do
      assignments when map_size(assignments) > 0 ->
        assignments
        |> Enum.map(fn {revision_id, spacecraft} ->
          revision_policies(activation, revision_id, spacecraft)
        end)
        |> collect_groups()

      _no_assignments ->
        collect_groups([plan_group(runtime_spec.runtime_plans, :all)])
    end
  end

  defp revision_policies(activation, revision_id, spacecraft) do
    case MissionModels.fetch_plan(
           activation.organization_id,
           activation.mission_id,
           revision_id,
           :monitoring
         ) do
      {:ok, plan} -> plan_group(%{monitoring: plan}, spacecraft)
      {:error, _not_found} -> :unknown
    end
  end

  defp plan_group(%{monitoring: %{status: :ready}} = plans, spacecraft) do
    policies =
      plans
      |> PlanDecoder.decode(ExtensionPorts.registered_algorithms())
      |> Map.fetch!(:monitoring)
      |> Enum.map(& &1.policy_id)

    %{policies: Enum.uniq(policies), spacecraft: spacecraft}
  end

  defp plan_group(_no_ready_monitoring_plan, _spacecraft), do: :unknown

  defp collect_groups(groups) do
    if Enum.any?(groups, &(&1 == :unknown)), do: :unknown, else: {:ok, groups}
  end

  defp record_receipt(%{durable: identity}, activation, applied_at) do
    if identity == BindingSetActivation.identity(activation),
      do: :ok,
      else: Receipts.record(activation, applied_at)
  end

  defp record_receipt(nil, activation, applied_at),
    do: Receipts.record(activation, applied_at)

  defp fetch_binding_set(%BindingSetActivation{organization_id: nil} = activation) do
    Governance.fetch_binding_set(
      activation.mission_id,
      activation.binding_set_id,
      activation.binding_set_version
    )
  end

  # A membership version arrives as the compact index it is stored as (its integrity checked
  # against the activation's recorded hash), not as 10,000 hydrated rows (#450).
  defp fetch_binding_set(%BindingSetActivation{} = activation) do
    Governance.fetch_binding_set_for_runtime(
      activation.organization_id,
      activation.mission_id,
      activation.binding_set_id,
      activation.binding_set_version,
      activation.binding_set_content_sha256
    )
  end

  defp runtime_spec(activation, binding_set) do
    with {:ok, mission_model_basis} <- ModelPromotion.runtime_basis(activation) do
      %{
        activation_id: activation.activation_id,
        activation_request_id: activation.activation_request_id,
        organization_id: activation.organization_id,
        mission_id: activation.mission_id,
        generation: activation.generation,
        binding_set_id: activation.binding_set_id,
        binding_set_version: activation.binding_set_version,
        binding_set_content_sha256: activation.binding_set_content_sha256,
        binding_set: binding_set,
        activated_at: activation.activated_at,
        metadata: activation.metadata
      }
      |> Map.merge(mission_model_basis)
      |> MissionRuntimeSpec.new()
    end
  end

  defp matching_mission(mission_id, mission_id), do: :ok
  defp matching_mission(_mission_id, _other), do: {:error, :activation_mission_mismatch}

  defp schedule_safety_poll(%{safety_poll?: false} = state), do: state

  defp schedule_safety_poll(state) do
    if is_reference(state.safety_timer), do: Process.cancel_timer(state.safety_timer)

    %{
      state
      | safety_timer: Process.send_after(self(), :safety_reconcile, state.safety_poll_interval_ms)
    }
  end

  defp snapshot_from_state(state) do
    state
    |> Map.drop([
      :process_namespace,
      :runtime_process_namespace,
      :applied_basis,
      :safety_poll?,
      :safety_timer
    ])
    |> Map.put(:status, :settled)
    |> Map.put(:safety_timer_scheduled?, is_reference(state.safety_timer))
  end

  defp process_namespace(opts) do
    Keyword.get_lazy(opts, :process_namespace, &ProcessNamespace.default/0)
  end

  defp runtime_process_namespace(opts) do
    Keyword.get_lazy(
      opts,
      :runtime_process_namespace,
      &RuntimeProcessNamespace.default/0
    )
  end
end
