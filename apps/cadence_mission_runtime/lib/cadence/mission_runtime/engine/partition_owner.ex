# credo:disable-for-this-file Credo.Check.Refactor.Nesting
defmodule Cadence.MissionRuntime.Engine.PartitionOwner do
  @moduledoc """
  Active owner for one mission execution partition.
  """

  use GenServer

  require Logger

  alias Cadence.Boundary.Ids
  alias Cadence.MissionRuntime.Engine
  alias Cadence.MissionRuntime.Engine.AdmittedFraming
  alias Cadence.MissionRuntime.Engine.Cluster
  alias Cadence.MissionRuntime.Engine.PartitionOwner.SemanticSnapshots
  alias Cadence.MissionRuntime.SemanticRuntime.Writer
  alias Cadence.Platform.ExtensionPorts
  alias Cadence.Platform.SnapshotCall

  alias Cadence.Capability.Dispatch.{BindingSet, CapabilityInstance}
  alias Cadence.MissionRuntime.Dispatch.Contracts.{DispatchDecision, WorkItem}
  alias Cadence.MissionRuntime.Dispatch.Dispatcher

  alias Cadence.Capability.Descriptor
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Capabilities.ExecutionResult

  alias Cadence.MissionRuntime.Protocol.Contracts.PacketRecord
  alias Cadence.MissionRuntime.Protocol.Contracts.{ScidRefused, ScidRoutes, ScidRoutesBasis}
  alias Cadence.MissionRuntime.Protocol.{SpacePacketDecoder, TMFrameIngress, TMFramePipeline}

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.MissionRuntime.Ingress.Profiler, as: TelemetryProfiler

  alias Cadence.MissionRuntime.ProcessNamespace

  alias Cadence.MissionRuntime.Engine.{
    ActionExecutor,
    CapabilityRegistry,
    Clock,
    MissionAdmission,
    MissionRuntime,
    MonitoringPlanCache,
    PacketDefinitionCache,
    Persistence,
    TimerService
  }

  alias Cadence.MissionRuntime.Engine.Contracts.PartitionKey

  alias Cadence.MissionRuntime.Engine.Contracts.{Facts, MissionRuntimeSpec}

  alias Cadence.Semantics

  alias Cadence.MissionRuntime.Engine.Sinks
  alias Cadence.MissionRuntime.SemanticRuntime.{Carry, Store}
  alias Cadence.Semantics.{PlanDecoder, PlanSource, Result, Scope, State, Update}

  alias Cadence.Platform.ReplayId

  alias Cadence.MissionRuntime.Engine.PartitionOwner.{
    DerivedSamples,
    DispatchCache,
    EffectIds,
    MonitoringSeed,
    PartitionBuilder,
    RuntimeRecords,
    ScidRoutesCache,
    SemanticTimerSchedule,
    StreamMarks
  }

  @max_async_outputs 20

  @type state :: %{
          process_namespace: ProcessNamespace.t(),
          mission_id: binary(),
          profiler: TelemetryProfiler.dependency(),
          partition_key: PartitionKey.t(),
          active_activation: MissionRuntimeSpec.t(),
          dispatch_cache: DispatchCache.t(),
          packet_definition_cache: GenServer.server(),
          monitoring_plan_cache: GenServer.server(),
          plan_index: PlanSource.t(),
          binding_set: BindingSet.t(),
          runtime_binding_set: BindingSet.t(),
          managed_application_states: %{required(binary()) => term()},
          timer_service: TimerService.t(),
          semantic_timers: map(),
          tm_pipeline_state: TMFramePipeline.state(),
          tm_continuity_state: map(),
          tm_frame_remainder: binary(),
          persist_runtime_records?: boolean(),
          persistence_policy: Persistence.policy(),
          pending_runtime_records: map(),
          async_outputs: [term()],
          semantic_state: State.t(),
          semantic_writer: Writer.t() | nil
        }

  def start_link(opts) when is_list(opts) do
    mission_id = Keyword.fetch!(opts, :mission_id)
    partition_key = Keyword.fetch!(opts, :partition_key)
    process_namespace = process_namespace(opts)
    register? = Keyword.get(opts, :register?, true)

    if register? do
      GenServer.start_link(__MODULE__, opts,
        name: MissionRuntime.partition_owner_name(process_namespace, mission_id, partition_key)
      )
    else
      GenServer.start_link(__MODULE__, opts)
    end
  end

  def start_link(runtime_opts, opts) when is_list(runtime_opts) and is_list(opts) do
    start_link(Keyword.merge(runtime_opts, opts))
  end

  @spec lookup(binary(), PartitionKey.t()) :: {:ok, pid()} | {:error, :partition_not_running}
  def lookup(mission_id, %PartitionKey{} = partition_key) when is_binary(mission_id),
    do: lookup(ProcessNamespace.default(), mission_id, partition_key)

  @spec lookup(ProcessNamespace.t(), binary(), PartitionKey.t()) ::
          {:ok, pid()} | {:error, :partition_not_running}
  def lookup(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        %PartitionKey{} = partition_key
      )
      when is_binary(mission_id) do
    case Cluster.lookup(
           process_namespace,
           {:partition_owner, mission_id, PartitionKey.registry_key(partition_key)}
         ) do
      [{partition_pid, _value}] -> {:ok, partition_pid}
      [] -> {:error, :partition_not_running}
    end
  end

  @spec binding_set(pid()) :: {:ok, BindingSet.t()} | {:error, term()}
  def binding_set(partition_owner) do
    GenServer.call(partition_owner, :binding_set)
  end

  @spec snapshot(pid()) :: {:ok, map()} | {:error, term()}
  def snapshot(partition_owner) do
    # #334: a read never takes its caller down.
    SnapshotCall.call(partition_owner, :snapshot, :partition)
  end

  @spec reconcile(pid(), MissionRuntimeSpec.t(), BindingSet.t()) :: :ok
  def reconcile(
        partition_owner,
        %MissionRuntimeSpec{} = activation,
        %BindingSet{} = binding_set
      ) do
    GenServer.call(partition_owner, {:reconcile, activation, binding_set})
  end

  @spec process_raw_evidence(pid(), RawEvidence.t()) ::
          {:ok, Engine.processing_result()} | {:error, term()}
  def process_raw_evidence(partition_owner, %RawEvidence{} = raw_evidence) do
    GenServer.call(partition_owner, {:process_raw_evidence, raw_evidence}, :infinity)
  end

  @doc """
  Processes the packets a relay's partition decoded for this partition's craft (#1078 E1b-2):
  `%{raw_evidence: <the relay's evidence>, packet_records: [...], resume_offset: integer | nil}`.
  """
  @spec process_relayed_packets(pid(), map()) ::
          {:ok, Engine.processing_result()} | {:error, term()}
  def process_relayed_packets(partition_owner, %{} = request) do
    GenServer.call(partition_owner, {:process_relayed_packets, request}, :infinity)
  end

  @spec drain_runtime_records(pid()) :: {:ok, map()} | {:error, term()}
  def drain_runtime_records(partition_owner) do
    GenServer.call(partition_owner, :drain_runtime_records)
  end

  @spec stop(pid()) :: :ok
  def stop(partition_owner) when is_pid(partition_owner) do
    GenServer.stop(partition_owner)
  end

  @impl true
  def init(opts) do
    monitor =
      case Keyword.get(opts, :spec_source) do
        pid when is_pid(pid) -> Process.monitor(pid)
        _ -> nil
      end

    if Keyword.get(opts, :defer_init?, false) do
      # A DynamicSupervisor waits for init/1. Replay belongs to this partition,
      # after that handshake, so other partitions can start independently.
      {:ok,
       %{
         initialization_options: opts,
         admission_monitor: monitor,
         admission_source: Keyword.get(opts, :spec_source)
       }, {:continue, :initialize}}
    else
      case initialize(opts) do
        {:ok, state} ->
          {:ok,
           state
           |> start_semantic_snapshots(opts)
           |> Map.put(:admission_monitor, monitor)
           |> Map.put(:admission_source, Keyword.get(opts, :spec_source))}

        error ->
          error
      end
    end
  end

  @impl true
  def terminate(_reason, %{semantic_resume: _resume} = state) do
    _ = SemanticSnapshots.stop(state)
    :ok
  end

  def terminate(_reason, _state), do: :ok

  @impl true
  def handle_continue(:initialize, %{initialization_options: opts} = initial_state) do
    case resolve_initialization_options(opts) do
      {:ok, resolved} ->
        finish_initialization(resolved, initial_state)

      {:error, reason} ->
        {:stop, {:shutdown, {:partition_initialization_failed, reason}}, initial_state}
    end
  end

  defp resolve_initialization_options(opts) do
    case Keyword.fetch(opts, :spec_source) do
      {:ok, coordinator} ->
        key = Keyword.fetch!(opts, :partition_key)
        mission_id = Keyword.fetch!(opts, :mission_id)

        case GenServer.call(coordinator, {:partition_spec, key}, :infinity) do
          {:ok, %MissionRuntimeSpec{mission_id: ^mission_id} = spec} ->
            {:ok,
             opts
             |> Keyword.put(:active_activation, spec)
             |> Keyword.put(:binding_set, spec.binding_set)}

          {:ok, _} ->
            {:error, {:mission_runtime_spec_mismatch, :mission_id}}

          {:error, reason} ->
            {:error, reason}
        end

      :error ->
        {:ok, opts}
    end
  catch
    :exit, reason -> {:error, {:admission_unavailable, reason}}
  end

  defp finish_initialization(opts, initial_state) do
    metadata = %{
      mission_id: Keyword.fetch!(opts, :mission_id),
      partition_id: opts |> Keyword.fetch!(:partition_key) |> PartitionKey.identifier(),
      generation: Keyword.fetch!(opts, :active_activation).generation
    }

    started = System.monotonic_time(:millisecond)
    Logger.info("Partition recovery started", Map.to_list(metadata))

    result =
      :telemetry.span([:cadence, :runtime, :partition, :recovery], metadata, fn ->
        result = initialize(opts)
        {result, Map.put(metadata, :status, elem(result, 0))}
      end)

    Logger.info(
      "Partition recovery completed",
      Map.to_list(metadata) ++
        [duration_ms: System.monotonic_time(:millisecond) - started, status: elem(result, 0)]
    )

    case result do
      {:ok, state} ->
        {:noreply,
         state
         |> start_semantic_snapshots(opts)
         |> Map.put(:admission_monitor, initial_state.admission_monitor)
         |> Map.put(:admission_source, initial_state.admission_source)}

      {:stop, reason} ->
        {:stop, {:shutdown, {:partition_initialization_failed, reason}}, initial_state}
    end
  end

  # Once recovered (a partition blocked in recovery must still die on a supervisor's signal), an
  # owner that snapshots traps exits, so a shutdown reaches terminate/2 and writes the last
  # snapshot.
  defp start_semantic_snapshots(state, opts) do
    state =
      Keyword.get(opts, :semantic_snapshot, [])
      |> SemanticSnapshots.init()
      |> Map.merge(state)
      |> Map.put(
        :semantic_replay_floor,
        SemanticSnapshots.replay_floor(
          Map.get(state, :semantic_resume, %{}),
          Map.get(state, :semantic_applied, %{})
        )
      )

    if SemanticSnapshots.gated?(state), do: Process.flag(:trap_exit, true)
    SemanticSnapshots.schedule(state)
    SemanticSnapshots.announce_recovery(state)

    Sinks.partition_started(state.persistence_policy.sinks, %{
      mission_id: state.mission_id,
      organization_id: state.active_activation.organization_id,
      partition_key: state.partition_key,
      persist_runtime_records?: state.persist_runtime_records?,
      opts: Keyword.get(opts, :partition_started, [])
    })

    state
  end

  defp initialize(opts) do
    mission_id = Keyword.fetch!(opts, :mission_id)
    process_namespace = process_namespace(opts)
    partition_key = Keyword.fetch!(opts, :partition_key)
    active_activation = Keyword.fetch!(opts, :active_activation)
    binding_set = Keyword.fetch!(opts, :binding_set)

    # The decoded packet definitions live in a cache the host provides: its namespace's (the
    # runtime's `Runtime.Supervisor` starts one), or a pid a host with its own tree passes in
    # (`ReplaySession`).
    packet_definition_cache =
      Keyword.get_lazy(opts, :packet_definition_cache, fn ->
        PacketDefinitionCache.name(process_namespace)
      end)

    # The decoded monitoring and algorithm plans, the same way (#451 T1): the partition holds an
    # index over the node's cache, not a decode of its own per batch.
    monitoring_plan_cache =
      Keyword.get_lazy(opts, :monitoring_plan_cache, fn ->
        MonitoringPlanCache.name(process_namespace)
      end)

    persist_runtime_records? = Keyword.get(opts, :persist_runtime_records?, true)

    persistence_policy =
      opts
      |> Keyword.get_lazy(:persistence_policy, &Persistence.configured_policy/0)
      |> Map.put(:runtime_writer, Keyword.get(opts, :runtime_writer, Persistence))

    clock_mode = Keyword.get(opts, :clock_mode, :live)

    initial_time =
      Keyword.get_lazy(opts, :initial_time, fn ->
        default_initial_time(clock_mode, active_activation)
      end)

    with {:ok, active_activation} <-
           MissionRuntimeSpec.execution_input(active_activation, partition_key),
         {:ok, tm_pipeline_state} <- TMFrameIngress.init(),
         {:ok, runtime_binding_set, managed_application_states, timer_service, runtime_records} <-
           build_runtime_partition_state(
             process_namespace,
             binding_set,
             active_activation,
             partition_key,
             clock_mode,
             initial_time
           ),
         {:ok, semantic_recovery} <-
           recover_semantic_runtime(
             persist_runtime_records?,
             active_activation,
             partition_key,
             persistence_policy.sinks
           ),
         semantic_timers <-
           build_semantic_timers(
             active_activation,
             timer_service,
             semantic_recovery.state.timer_cursors
           ) do
      case maybe_persist_runtime_records(
             persist_runtime_records?,
             runtime_records,
             persistence_policy
           ) do
        {:ok, pending_runtime_records} ->
          {:ok,
           %{
             process_namespace: process_namespace,
             mission_id: mission_id,
             profiler: Keyword.get(opts, :profiler, TelemetryProfiler),
             partition_key: partition_key,
             active_activation: active_activation,
             packet_definition_cache: packet_definition_cache,
             monitoring_plan_cache: monitoring_plan_cache,
             plan_index: acquire_plan_index(monitoring_plan_cache, active_activation),
             dispatch_cache:
               DispatchCache.acquire(packet_definition_cache, active_activation.runtime_plans),
             binding_set: binding_set,
             runtime_binding_set: runtime_binding_set,
             managed_application_states: managed_application_states,
             timer_service: timer_service,
             semantic_timers: semantic_timers,
             persistence_policy: persistence_policy,
             tm_pipeline_state: tm_pipeline_state,
             scid_routes:
               ScidRoutesCache.build(
                 active_activation,
                 partition_key,
                 Keyword.get(opts, :scid_routes_basis, Keyword.get(opts, :spec_source))
               ),
             tm_continuity_state: %{},
             tm_frame_remainder: <<>>,
             persist_runtime_records?: persist_runtime_records?,
             pending_runtime_records: pending_runtime_records,
             async_outputs: [],
             semantic_state: SemanticSnapshots.live_state(semantic_recovery.state),
             semantic_writer: semantic_recovery.writer,
             semantic_resume: semantic_recovery.resume,
             semantic_applied: semantic_recovery.state.applied_through,
             semantic_dirty?: semantic_recovery.dirty?
           }}

        {:error, reason} ->
          _ = TimerService.cancel_all(timer_service)
          cancel_semantic_timers(semantic_timers)
          {:stop, reason}
      end
    else
      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl true
  def handle_call(:binding_set, _from, state) do
    {:reply, {:ok, state.runtime_binding_set}, state}
  end

  def handle_call(:drain_runtime_records, _from, state) do
    case drain_timer_records(state) do
      {:ok, drained_state} ->
        {:reply, {:ok, drained_state.pending_runtime_records},
         %{drained_state | pending_runtime_records: empty_runtime_records()}}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  def handle_call(:snapshot, _from, state) do
    case snapshot_managed_applications(state) do
      {:ok, managed_applications} ->
        tm_stats = TMFramePipeline.stats(state.tm_pipeline_state)

        snapshot = %{
          mission_id: state.mission_id,
          activation_id: state.active_activation.activation_id,
          generation: state.active_activation.generation,
          runtime_basis_sha256: state.active_activation.runtime_basis_sha256,
          binding_set_content_sha256: state.active_activation.binding_set_content_sha256,
          binding_set_id: state.runtime_binding_set.binding_set_id,
          binding_set_version: state.runtime_binding_set.version,
          partition_key: PartitionKey.identifier(state.partition_key),
          partition_affinity: state.partition_key.affinity,
          partition_value: state.partition_key.value,
          rule_count: length(state.runtime_binding_set.rules),
          capability_instance_count: length(state.runtime_binding_set.capability_instances),
          handler_keys: Enum.map(state.runtime_binding_set.capability_instances, & &1.family_key),
          managed_application_count: length(managed_applications),
          managed_applications: managed_applications,
          timer_count: TimerService.count(state.timer_service),
          timers: TimerService.snapshot(state.timer_service),
          semantic_timer_count: map_size(state.semantic_timers),
          semantic_timers: semantic_timer_snapshot(state.semantic_timers),
          tm_frame_remainder_bytes: byte_size(state.tm_frame_remainder),
          tm_packet_buffer_vcid_count: tm_stats.buffered_virtual_channels,
          tm_continuation_vcid_count: tm_stats.continuation_virtual_channels,
          async_output_count: length(state.async_outputs),
          semantic_sequence: state.semantic_state.sequence
        }

        {:reply, {:ok, snapshot}, state}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  def handle_call(
        {:reconcile, %MissionRuntimeSpec{} = activation, %BindingSet{} = binding_set},
        _from,
        state
      ) do
    current = state.active_activation

    cond do
      MissionRuntimeSpec.identity(activation) == MissionRuntimeSpec.identity(current) ->
        {:reply, :ok, state}

      activation.generation < current.generation ->
        {:reply, {:error, {:stale_generation, current.generation}}, state}

      activation.generation == current.generation ->
        {:reply, {:error, {:generation_conflict, current.generation}}, state}

      true ->
        reconcile_partition(state, activation, binding_set)
    end
  end

  def handle_call({:process_raw_evidence, %RawEvidence{} = raw_evidence}, _from, state) do
    TelemetryProfiler.with_ingress_context(state.profiler, raw_evidence, fn ->
      TelemetryProfiler.with_stage(:runtime, fn ->
        raw_evidence
        |> process_raw_evidence_reply(state)
        |> handle_processing_reply(state)
      end)
    end)
  end

  @impl true
  def handle_call(
        {:process_relayed_packets, %{raw_evidence: %RawEvidence{}} = request},
        _from,
        state
      ) do
    if relayed_expired?(request) do
      # The caller gave up on this attempt while the partition was busy or blocked: applying it
      # now would change the state with no one left to persist the result.
      {:reply, {:error, :relay_handoff_expired}, state}
    else
      TelemetryProfiler.with_ingress_context(state.profiler, request.raw_evidence, fn ->
        TelemetryProfiler.with_stage(:runtime, fn ->
          request
          |> process_relayed_reply_once(state)
          |> handle_relayed_reply(request, state)
        end)
      end)
    end
  end

  defp relayed_expired?(%{deadline_ms: deadline}) when is_integer(deadline),
    do: System.os_time(:millisecond) > deadline

  defp relayed_expired?(_request), do: false

  @impl true
  # Control pushed a newer basis of SCID routes (`Missions.update_scid_routes/2`).
  def handle_cast({:scid_routes, %ScidRoutesBasis{} = basis}, %{scid_routes: cache} = state),
    do:
      {:noreply,
       %{state | scid_routes: ScidRoutesCache.apply_basis(cache, basis, state.partition_key)}}

  def handle_cast({:scid_routes, _basis}, state), do: {:noreply, state}

  def handle_cast({:process_raw_evidence, %RawEvidence{} = raw_evidence, from}, state) do
    case handle_call({:process_raw_evidence, raw_evidence}, from, state) do
      {:reply, result, next_state} ->
        GenServer.reply(from, result)
        {:noreply, next_state}

      {:stop, reason, result, next_state} ->
        GenServer.reply(from, result)
        {:stop, reason, next_state}
    end
  end

  defp reconcile_partition(state, activation, binding_set) do
    state = refresh_live_clock(state)

    case MissionRuntimeSpec.execution_input(activation, state.partition_key) do
      {:ok, activation} ->
        case build_runtime_partition_state(
               state.process_namespace,
               binding_set,
               activation,
               state.partition_key,
               state.timer_service.clock.mode,
               current_runtime_time(state)
             ) do
          {:ok, runtime_binding_set, managed_application_states, timer_service, runtime_records} ->
            previous_timer_events = build_timer_cancellation_records(state)

            with {:ok, semantic_recovery} <-
                   recover_semantic_runtime(
                     state.persist_runtime_records?,
                     activation,
                     state.partition_key,
                     state.persistence_policy.sinks
                   ),
                 semantic_timers <-
                   build_semantic_timers(
                     activation,
                     timer_service,
                     semantic_recovery.state.timer_cursors
                   ),
                 {:ok, pending_runtime_records} <-
                   maybe_persist_runtime_records(
                     state.persist_runtime_records?,
                     merge_runtime_records(runtime_records, %{
                       capability_records: [],
                       action_requests: [],
                       timer_events: previous_timer_events
                     }),
                     state.persistence_policy
                   ) do
              _ = TimerService.cancel_all(state.timer_service)
              cancel_semantic_timers(state.semantic_timers)

              {:reply, :ok,
               %{
                 state
                 | active_activation: activation,
                   scid_routes:
                     ScidRoutesCache.build(
                       activation,
                       state.partition_key,
                       state.admission_source
                     ),
                   plan_index: acquire_plan_index(state.monitoring_plan_cache, activation),
                   dispatch_cache:
                     DispatchCache.acquire(
                       state.packet_definition_cache,
                       activation.runtime_plans
                     ),
                   binding_set: binding_set,
                   runtime_binding_set: runtime_binding_set,
                   managed_application_states: managed_application_states,
                   timer_service: timer_service,
                   semantic_timers: semantic_timers,
                   pending_runtime_records: pending_runtime_records,
                   async_outputs: [],
                   semantic_state: SemanticSnapshots.live_state(semantic_recovery.state),
                   semantic_writer: semantic_recovery.writer,
                   semantic_resume: semantic_recovery.resume,
                   semantic_applied: semantic_recovery.state.applied_through,
                   semantic_replay_floor:
                     SemanticSnapshots.replay_floor(
                       semantic_recovery.resume,
                       semantic_recovery.state.applied_through
                     ),
                   semantic_dirty?: semantic_recovery.dirty?
               }}
            else
              {:error, reason} ->
                _ = TimerService.cancel_all(timer_service)
                {:stop, tripped(reason), {:error, reason}, state}
            end

          {:error, reason} ->
            {:stop, tripped(reason), {:error, reason}, state}
        end

      {:error, reason} ->
        {:stop, tripped(reason), {:error, reason}, state}
    end
  end

  # Retain one result per journal stream for the ordered journal consumer. A downstream failure or
  # lost acknowledgement may retry this exact range after the decoder advanced. Reuse its result
  # without applying the bytes or managed applications twice. Per stream: a partition serves every
  # journal stream of its endpoint, and one stream's evidence must not make another's retry look
  # like a rewind (its effects would be lost).
  defp process_raw_evidence_reply(%RawEvidence{} = raw_evidence, state) do
    case retained_journal_result(state, raw_evidence) do
      {:ok, result} -> reroute_relayed(result, state)
      :none -> decode_and_process(raw_evidence, state)
    end
  end

  defp retained_journal_result(state, raw_evidence) do
    with stream when is_binary(stream) <- StreamMarks.stream(raw_evidence),
         %{raw_evidence: ^raw_evidence} = result <-
           state |> Map.get(:last_journal_results, %{}) |> Map.get(stream) do
      {:ok, result}
    else
      _not_retained -> :none
    end
  end

  defp decode_and_process(%RawEvidence{} = raw_evidence, state) do
    # A stream read again from an earlier offset starts from a fresh decoder, and what this
    # partition already applied is not applied again (StreamMarks).
    state = StreamMarks.before_decode(state, raw_evidence)

    with {:ok, prepared_state, pre_runtime_records} <-
           TelemetryProfiler.with_runtime_component(
             raw_evidence.mission_id,
             :partition_prepare,
             fn ->
               with {:ok, prepared_state, pre_runtime_records} <-
                      prepare_for_raw_evidence(state, raw_evidence),
                    :ok <- validate_partition(raw_evidence, prepared_state.partition_key) do
                 {:ok, prepared_state, pre_runtime_records}
               end
             end
           ),
         {:ok, decode_result, next_state, decode_runtime_records} <-
           TelemetryProfiler.with_runtime_component(
             raw_evidence.mission_id,
             :partition_decode,
             fn ->
               decode_packet_records(raw_evidence, prepared_state)
             end
           ) do
      process_decoded(
        raw_evidence,
        decode_result,
        next_state,
        merge_runtime_records(pre_runtime_records, decode_runtime_records)
      )
    end
  end

  # A retry of the evidence reuses the result without decoding again, but a relay's packets are
  # routed again: an origin that has stopped being routable since (its craft archived, its endpoint
  # not in the active generation) gets none, counted as a refusal, never handed to a partition
  # that isn't there.
  defp reroute_relayed(%{relayed_packet_records: [_ | _] = packets} = result, state) do
    # The routes of now: a relay's are re-read on their clock, as for a new evidence.
    routes = ScidRoutesCache.routes(state.scid_routes)

    {kept, dropped} =
      Enum.split_with(packets, fn packet ->
        ScidRoutes.endpoint_for(routes, packet.spacecraft_id) == packet.source_endpoint_ref
      end)

    for {craft, refused} <- Enum.group_by(dropped, & &1.spacecraft_id) do
      :telemetry.execute(
        [:cadence, :protocol, :scid_check, :refused],
        %{frames: length(refused)},
        %{
          mission_id: result.raw_evidence.mission_id,
          source_endpoint_id: result.raw_evidence.source_endpoint_ref,
          reason: :relay_origin_unroutable,
          scid: get_in(hd(refused).provenance, [:tm, :scid]),
          expected_scid: routes.own_scid,
          origin_spacecraft_id: craft
        }
      )
    end

    {:ok, %{result | relayed_packet_records: kept}, state}
  end

  defp reroute_relayed(result, state), do: {:ok, result, state}

  # What a relay partition handed this one (#1078 E1b-2): the packets of this craft that arrived on
  # the relay's evidence, decoded and reassembled there. Dispatch, semantics and the result are this
  # partition's own, exactly as for evidence that arrived here; the evidence is the relay's, so the
  # packets' journal positions (and with them every replay-safe id) are the relay stream's.
  defp process_relayed_reply(%{raw_evidence: %RawEvidence{} = raw_evidence} = request, state) do
    state = StreamMarks.before_relayed(state, raw_evidence)

    with {:ok, prepared_state, pre_runtime_records} <-
           prepare_for_raw_evidence(state, raw_evidence) do
      decode_result = %{
        packet_records: request.packet_records,
        transfer_frame_records: [],
        protocol_anomalies: [],
        resume_offset: Map.get(request, :resume_offset),
        applied_through: Map.get(request, :applied_through)
      }

      process_decoded(raw_evidence, decode_result, prepared_state, pre_runtime_records)
    end
  end

  defp process_decoded(%RawEvidence{} = raw_evidence, decode_result, next_state, early_records) do
    with {:ok, dispatch_result, next_state, dispatch_runtime_records} <-
           TelemetryProfiler.with_runtime_component(
             raw_evidence.mission_id,
             :partition_dispatch,
             fn ->
               execute_dispatches(decode_result, next_state)
             end
           ),
         all_runtime_records <- early_records,
         all_runtime_records <-
           merge_runtime_records(all_runtime_records, next_state.pending_runtime_records),
         all_runtime_records <-
           merge_runtime_records(all_runtime_records, dispatch_runtime_records),
         raw_outputs <- Enum.flat_map(dispatch_result.dispatch_results, & &1.outputs),
         {:ok, outputs, semantic_result, next_state} <-
           process_semantic_outputs(raw_outputs, next_state),
         {:ok, effect_ordinals} <-
           semantic_effect_ordinals(raw_evidence.mission_id, semantic_result, next_state),
         {:ok, pending_runtime_records} <-
           TelemetryProfiler.with_runtime_component(
             raw_evidence.mission_id,
             :runtime_record_persistence,
             fn ->
               maybe_persist_runtime_records(
                 next_state.persist_runtime_records?,
                 all_runtime_records,
                 next_state.persistence_policy
               )
             end
           ) do
      dispatch_decisions = Enum.map(dispatch_result.dispatch_results, & &1.dispatch_decision)

      annotations =
        Sinks.annotate_all(next_state.persistence_policy.sinks, %{
          plans: next_state.plan_index,
          result: semantic_result
        })

      {:ok,
       Map.merge(annotations, %{
         raw_evidence: raw_evidence,
         packet_records: decode_result.packet_records,
         relayed_packet_records: Map.get(decode_result, :relayed_packet_records, []),
         transfer_frame_records: decode_result.transfer_frame_records,
         protocol_anomalies: decode_result.protocol_anomalies,
         # Where this stream may durably resume (TMFrameIngress.resume_offset/3); nil without one.
         resume_offset: Map.get(decode_result, :resume_offset),
         # What the stream's state includes now: not the resume offset (StreamMarks).
         applied_through: StreamMarks.applied_through(raw_evidence, decode_result),
         incomplete: Map.get(decode_result, :incomplete),
         scid_check: Map.get(decode_result, :scid_check),
         dispatch_decisions: dispatch_decisions,
         outputs: outputs,
         semantic_result: semantic_result,
         # The stream ordinals of this result's monitoring effects (DECISIONS #99), for the alarm
         # writer's replay-safe ids.
         effect_ordinals: effect_ordinals,
         observation_context:
           MissionRuntimeSpec.observation_context(next_state.active_activation),
         runtime_records: all_runtime_records
       }), %{next_state | pending_runtime_records: pending_runtime_records}}
    end
  end

  defp semantic_effect_ordinals(mission_id, semantic_result, state),
    do: result_effect_ordinals(mission_id, state.partition_key, semantic_result)

  # The stream ordinals of a semantic result's effect sources (DECISIONS #99), for the alarm
  # writer's replay-safe ids.
  defp result_effect_ordinals(mission_id, partition_key, result) do
    stream_keys =
      result.parameter_updates
      |> Enum.map(&metadata_value(&1, :effect_source))
      |> ReplayId.stream_keys()

    EffectIds.ordinals(mission_id, PartitionKey.identifier(partition_key), stream_keys)
  end

  defp process_semantic_outputs(outputs, %{active_activation: activation} = state) do
    plan = state.plan_index
    annotated_outputs = Enum.map(outputs, &annotate_semantic_basis(&1, activation))

    if PlanSource.empty?(plan) do
      {:ok, annotated_outputs, %Result{}, state}
    else
      # A replay after recovery applies only the frames the snapshot does not already include.
      updates =
        annotated_outputs
        |> Enum.reject(&SemanticSnapshots.skip_replayed?(state, &1))
        |> Enum.flat_map(&sample_update/1)

      case evaluate_semantic_updates(state, updates, plan) do
        {:ok, %Result{} = result, semantic_state} ->
          origins = DerivedSamples.origins(annotated_outputs)

          derived_samples =
            result.parameter_updates
            |> Enum.filter(&(&1.producer_kind == :algorithm))
            |> Enum.map(&DerivedSamples.build(&1, activation, origins))

          {:ok, annotated_outputs ++ derived_samples, result,
           %{state | semantic_state: semantic_state}}

        {:error, reason} ->
          {:error, {:semantic_runtime_failed, reason}}
      end
    end
  end

  defp evaluate_semantic_updates(state, [], _plan),
    do: {:ok, %Result{}, state.semantic_state}

  defp evaluate_semantic_updates(state, updates, plan),
    do: Semantics.process(state.semantic_state, updates, plan)

  # A partition that persists semantic state takes the partition (a new ownership epoch) and loads
  # its last snapshot; the journal replays what the snapshot does not cover. `dirty?`: the state
  # differs from the snapshot (it was seeded), so the next cadence snapshots it.
  defp recover_semantic_runtime(false, _activation, _partition_key, _sinks),
    do: {:ok, no_semantic_state()}

  defp recover_semantic_runtime(true, activation, partition_key, sinks) do
    plan = PlanDecoder.decode(activation.runtime_plans, ExtensionPorts.registered_algorithms())

    if plan.algorithms == [] and plan.monitoring == [] do
      {:ok, no_semantic_state()}
    else
      with {:ok, recovered, writer, resume} <- Store.recover(activation, partition_key),
           {carried, report} =
             Carry.carry(recovered, Carry.fingerprints(activation.runtime_plans, plan)),
           :ok <- announce_carry(activation, partition_key, report),
           {:ok, seeded} <-
             MonitoringSeed.maybe_seed(activation, partition_key, plan, carried, sinks) do
        {:ok, %{state: seeded, writer: writer, resume: resume, dirty?: seeded != recovered}}
      end
    end
  end

  # The activation's plans as an index over the node's cache (held until the next activation).
  defp acquire_plan_index(cache, %MissionRuntimeSpec{runtime_plans: plans}) do
    {:ok, index} = MonitoringPlanCache.acquire(cache, plans)
    index
  end

  # What a new runtime basis kept of the partition's state (#443); nothing to say when the state
  # was empty or nothing was dropped.
  defp announce_carry(_activation, _partition_key, %{kept: 0, dropped: 0}), do: :ok

  defp announce_carry(activation, partition_key, report) do
    :telemetry.execute(
      [:cadence, :runtime, :partition, :state_carried],
      %{kept: report.kept, dropped: report.dropped},
      %{mission_id: activation.mission_id, partition_id: PartitionKey.identifier(partition_key)}
    )

    :ok
  end

  defp no_semantic_state,
    do: %{state: Semantics.new(), writer: nil, resume: %{}, dirty?: false}

  defp annotate_semantic_basis(%Sample{} = sample, activation) do
    telemetry_plan = Map.get(activation.runtime_plans, :telemetry)

    %Sample{
      sample
      | mission_model_revision_id: activation.mission_model_revision_id,
        runtime_plan_id: telemetry_plan && telemetry_plan.plan_id,
        provenance:
          Map.merge(sample.provenance, %{
            mission_model_revision_id: activation.mission_model_revision_id,
            runtime_plan_id: telemetry_plan && telemetry_plan.plan_id
          })
    }
  end

  defp annotate_semantic_basis(output, _activation), do: output

  defp sample_update(%Sample{semantic_id: semantic_id} = sample) when is_binary(semantic_id) do
    [
      Update.new(%{
        update_id: sample.sample_id,
        parameter_id: semantic_id,
        qualified_name: sample.qualified_name || sample.point_name,
        value: sample.engineering_value,
        raw_value: sample.raw_value,
        quality: sample.quality_state,
        generation_time: sample.generation_time,
        receipt_time: sample.receipt_time,
        producer_kind: sample.producer_kind || :container,
        producer_id: sample.producer_id || sample.packet_definition_id,
        metadata: %{
          mission_id: sample.mission_id,
          spacecraft_id: sample.spacecraft_id,
          packet_id: sample.packet_id,
          evidence_id: sample.evidence_id,
          trigger_sample_id: sample.sample_id,
          trigger_frame_ref: Sample.encode_frame_ref(sample.frame_ref),
          effect_source: Sample.encode_journal_frame(sample.journal_frame),
          generation_time_source:
            sample.generation_time_source && Atom.to_string(sample.generation_time_source)
        }
      })
    ]
  end

  defp sample_update(_output), do: []

  defp metadata_value(update, key),
    do: Map.get(update.metadata, key, Map.get(update.metadata, Atom.to_string(key)))

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, reason}, %{admission_monitor: ref} = state) do
    {:stop, {:shutdown, {:admission_lost, reason}}, state}
  end

  # A stream's consumer settled (nothing in flight): drop the results kept for a retry. Its journal
  # was reclaimed (never read again): forget the rest (StreamMarks).
  def handle_info({:semantic_stream_settled, stream}, state) do
    {:noreply, StreamMarks.settle(state, stream)}
  end

  def handle_info({:semantic_stream_released, stream}, state) do
    {:noreply, StreamMarks.release(state, stream)}
  end

  def handle_info(:semantic_snapshot_tick, state) do
    case SemanticSnapshots.tick(state) do
      {:ok, next_state} ->
        {:noreply, next_state}

      # Another owner has the partition: retire as a fenced batch would have.
      {:fenced, next_state} ->
        reason = {:semantic_runtime_failed, :semantic_runtime_fenced}
        {:stop, tripped(retirement_reason(reason, next_state)), next_state}
    end
  end

  # Trapping exits: a linked process's normal exit changes nothing; any other stops the owner
  # with the same reason, as an untrapped link would.
  def handle_info({:EXIT, _pid, :normal}, state), do: {:noreply, state}
  def handle_info({:EXIT, _pid, reason}, state), do: {:stop, reason, state}

  def handle_info({:global_name_conflict, _name}, state) do
    {:stop, {:shutdown, :name_conflict}, state}
  end

  def handle_info({:semantic_algorithm_timer, timer_key, timer_id}, state) do
    state = refresh_live_clock(state)

    case Map.get(state.semantic_timers, timer_key) do
      %{timer_id: ^timer_id} = entry ->
        timer_state = %{
          state
          | semantic_timers: Map.delete(state.semantic_timers, timer_key)
        }

        case execute_semantic_timer(entry, timer_state) do
          {:ok, next_state} -> {:noreply, next_state}
          {:error, reason} -> {:stop, tripped(retirement_reason(reason, state)), state}
        end

      _other ->
        {:noreply, state}
    end
  end

  @impl true
  def handle_info(
        {:managed_application_timer, capability_instance_id, timer_key, timer_id},
        state
      ) do
    state = refresh_live_clock(state)

    case TimerService.fire(state.timer_service, capability_instance_id, timer_key, timer_id) do
      {:ok, timer_service, timer_entry} ->
        handle_fired_managed_application_timer(
          capability_instance_id,
          timer_key,
          timer_entry,
          timer_service,
          state
        )

      {:error, :stale_timer} ->
        {:noreply, state}
    end
  end

  defp handle_fired_managed_application_timer(
         capability_instance_id,
         timer_key,
         timer_entry,
         %TimerService{} = timer_service,
         state
       ) do
    case execute_timer(
           capability_instance_id,
           timer_key,
           timer_entry,
           %{state | timer_service: timer_service}
         ) do
      {:ok, next_state, runtime_records} ->
        persist_timer_runtime_records(next_state, runtime_records, state)

      {:error, reason} ->
        {:stop, reason, state}
    end
  end

  defp execute_semantic_timer(entry, state) do
    plan = state.plan_index

    scopes =
      case Scope.all(state.semantic_state.latest) do
        [{"__mission__", "__mission__"}] -> [Scope.new(state.mission_id, nil)]
        scoped -> scoped
      end

    with {:ok, result, semantic_state} <-
           evaluate_semantic_timer_scopes(scopes, entry, plan, state, %Result{}),
         derived_samples <-
           result.parameter_updates
           |> Enum.filter(&(&1.producer_kind == :algorithm))
           |> Enum.map(&DerivedSamples.build(&1, state.active_activation)),
         :ok <- maybe_persist_semantic_timer(state, entry, result, derived_samples) do
      next_entry =
        entry
        |> Map.put(
          :due_at,
          SemanticTimerSchedule.next_due(
            entry.due_at,
            entry.interval_ms,
            TimerService.current_time(state.timer_service),
            TimerService.live?(state.timer_service)
          )
        )
        |> schedule_semantic_timer(state.timer_service)

      {:ok,
       state
       |> Map.put(:semantic_state, fired(semantic_state, entry))
       |> SemanticSnapshots.touch()
       |> Map.put(
         :semantic_timers,
         Map.put(state.semantic_timers, entry.timer_key, next_entry)
       )
       |> store_async_outputs(derived_samples)}
    end
  end

  defp evaluate_semantic_timer_scopes(scopes, entry, plan, state, result) do
    Enum.reduce_while(scopes, {:ok, result, state.semantic_state}, fn scope,
                                                                      {:ok, acc, semantic_state} ->
      case Semantics.timer(semantic_state, scope, entry.algorithm_id, entry.due_at, plan) do
        {:ok, result, next_state} ->
          {:cont, {:ok, merge_semantic_results(acc, result), next_state}}

        {:error, reason} ->
          {:halt, {:error, {:semantic_runtime_timer_failed, reason}}}
      end
    end)
  end

  # The timer's cursor (when it last fired) is part of the state a snapshot holds.
  defp fired(%State{} = semantic_state, entry),
    do: %State{
      semantic_state
      | timer_cursors: Map.put(semantic_state.timer_cursors, entry.timer_key, entry.due_at)
    }

  defp maybe_persist_semantic_timer(
         %{persist_runtime_records?: true} = state,
         entry,
         result,
         derived_samples
       ) do
    with {:ok, effect_ordinals} <-
           result_effect_ordinals(state.active_activation.mission_id, state.partition_key, result) do
      runtime_writer(state.persistence_policy).persist_semantic_timer_result(
        state.persistence_policy,
        state.active_activation,
        result,
        derived_samples,
        at: entry.due_at,
        timer_key: entry.timer_key,
        effect_ordinals: effect_ordinals
      )
    end
  end

  defp maybe_persist_semantic_timer(_state, _entry, _result, _derived_samples), do: :ok

  defp merge_semantic_results(left, right) do
    %Result{
      parameter_updates: left.parameter_updates ++ right.parameter_updates,
      monitoring_results: left.monitoring_results ++ right.monitoring_results,
      alarm_transitions: left.alarm_transitions ++ right.alarm_transitions,
      diagnostics: left.diagnostics ++ right.diagnostics
    }
  end

  # The relay's journal may retry the exact evidence (a failed persistence, another origin's failed
  # hand-off, a lost acknowledgement): the result this partition already produced for it, never
  # persisted by the failed attempt, is the answer, and the stream is not marked again. A retry
  # that is NOT identical (a re-cut replay, another range of the same stream) is a rewind
  # (StreamMarks): the outputs below what the state includes are not applied again.
  defp process_relayed_reply_once(request, state) do
    case retained_relayed(state, request) do
      {:ok, result} -> {:retained, result, state}
      :none -> process_relayed_reply(request, state)
    end
  end

  defp retained_relayed(%{last_relayed_results: retained}, request) do
    case Map.get(retained, relayed_stream(request)) do
      {key, result} -> if key == relayed_key(request), do: {:ok, result}, else: :none
      nil -> :none
    end
  end

  defp retained_relayed(_state, _request), do: :none

  # The exact range, and the packets in it: a re-cut of the same bytes is another range.
  defp relayed_key(%{raw_evidence: evidence, packet_records: packets}) do
    metadata = evidence.metadata || %{}

    {Map.get(metadata, "journal_start_offset") || Map.get(metadata, :journal_start_offset),
     Map.get(metadata, "journal_end_offset") || Map.get(metadata, :journal_end_offset),
     Enum.map(packets, & &1.packet_id)}
  end

  defp relayed_stream(%{raw_evidence: evidence}) do
    metadata = evidence.metadata || %{}
    Map.get(metadata, "journal_stream_id") || Map.get(metadata, :journal_stream_id) || :none
  end

  defp handle_relayed_reply({:retained, result, state}, _request, _state),
    do: {:reply, {:ok, result}, state}

  defp handle_relayed_reply({:ok, processing_result, next_state}, request, _state) do
    next_state =
      next_state
      |> StreamMarks.note(request.raw_evidence, Map.get(processing_result, :applied_through))
      |> then(&SemanticSnapshots.track(&1, processing_result))

    processing_result =
      Map.put(
        processing_result,
        :semantic_snapshot_partition,
        SemanticSnapshots.partition(next_state, processing_result)
      )

    retained = Map.get(next_state, :last_relayed_results, %{})

    {:reply, {:ok, processing_result},
     Map.put(
       next_state,
       :last_relayed_results,
       Map.put(retained, relayed_stream(request), {relayed_key(request), processing_result})
     )}
  end

  defp handle_relayed_reply({:error, reason}, _request, state),
    do: handle_processing_reply({:error, reason}, state)

  defp handle_processing_reply({:ok, processing_result, next_state}, _state) do
    next_state =
      StreamMarks.note(
        next_state,
        processing_result.raw_evidence,
        Map.get(processing_result, :applied_through)
      )

    # The reply tells the journal consumer which snapshot gates its durable ack (nil: none).
    next_state = SemanticSnapshots.track(next_state, processing_result)

    processing_result =
      Map.put(
        processing_result,
        :semantic_snapshot_partition,
        SemanticSnapshots.partition(next_state, processing_result)
      )

    next_state =
      case StreamMarks.stream(processing_result.raw_evidence) do
        stream when is_binary(stream) ->
          retained = Map.get(next_state, :last_journal_results, %{})

          Map.put(
            next_state,
            :last_journal_results,
            Map.put(retained, stream, processing_result)
          )

        _no_journal_stream ->
          next_state
      end

    {:reply, {:ok, processing_result}, next_state}
  end

  defp handle_processing_reply({:error, reason}, state) do
    case retirement_reason(reason, state) do
      {:shutdown, _} = stop -> {:stop, stop, {:error, reason}, state}
      _ -> {:reply, {:error, reason}, state}
    end
  end

  defp retirement_reason({kind, reason} = failure, state)
       when kind in [:semantic_runtime_failed, :semantic_runtime_timer_failed] and
              reason in [:semantic_runtime_fenced, :semantic_runtime_stale_predecessor] do
    if Cluster.config(state.process_namespace) do
      # Persist rejection in supervised admission before unregistering. Otherwise
      # the next ingress could lazily start a new contender and steal the epoch.
      fence_admission(state)
      {:shutdown, failure}
    else
      failure
    end
  end

  defp retirement_reason(reason, _state), do: reason

  defp fence_admission(state) do
    MissionAdmission.fence(
      state.admission_source,
      state.partition_key,
      MissionRuntimeSpec.identity(state.active_activation)
    )
  catch
    # Admission loss already invalidates every owner tied to that PID. A
    # replacement admission starts empty and requires explicit generation apply.
    :exit, _reason -> :ok
  end

  defp persist_timer_runtime_records(next_state, runtime_records, state) do
    all_runtime_records =
      merge_runtime_records(next_state.pending_runtime_records, runtime_records)

    case maybe_persist_runtime_records(
           next_state.persist_runtime_records?,
           all_runtime_records,
           next_state.persistence_policy
         ) do
      {:ok, pending_runtime_records} ->
        {:noreply, %{next_state | pending_runtime_records: pending_runtime_records}}

      {:error, reason} ->
        {:stop, tripped(reason), state}
    end
  end

  defp build_runtime_partition_state(
         %ProcessNamespace{} = process_namespace,
         %BindingSet{} = binding_set,
         %MissionRuntimeSpec{} = activation,
         %PartitionKey{} = partition_key,
         clock_mode,
         %DateTime{} = current_time
       ) do
    PartitionBuilder.build(
      binding_set,
      activation,
      partition_key,
      clock_mode,
      current_time,
      process_namespace: process_namespace
    )
  end

  defp decode_packet_records(%RawEvidence{protocol_family: protocol_family} = raw_evidence, state)
       when protocol_family in [:space_packet, :packet, :space_packet_stream] do
    with {:ok, %PacketRecord{} = packet_record} <- SpacePacketDecoder.decode(raw_evidence) do
      {:ok,
       %{
         packet_records: [packet_record],
         transfer_frame_records: [],
         protocol_anomalies: []
       }, state, empty_runtime_records()}
    end
  end

  defp decode_packet_records(%RawEvidence{protocol_family: protocol_family} = raw_evidence, state)
       when protocol_family in [:tm, :tm_transfer_frame] do
    decode_tm_packet_records(protocol_family, raw_evidence, state)
  end

  defp decode_packet_records(%RawEvidence{protocol_family: protocol_family}, _state) do
    {:error, {:unsupported_ingress_protocol_family, protocol_family}}
  end

  defp decode_tm_packet_records(protocol_family, %RawEvidence{} = raw_evidence, state) do
    raw_evidence = AdmittedFraming.overlay(raw_evidence, state.active_activation.source_framing)

    routes = ScidRoutesCache.routes(state.scid_routes)

    case TMFrameIngress.process(
           raw_evidence,
           state.tm_pipeline_state,
           state.tm_continuity_state,
           state.tm_frame_remainder,
           scid_routes: routes
         ) do
      {:ok, decode_result, rest, next_tm_pipeline_state, next_tm_continuity_state} ->
        {:ok, decode_result,
         %{
           state
           | scid_routes: tell_control_of_refusals(state, decode_result),
             tm_pipeline_state: next_tm_pipeline_state,
             tm_continuity_state: next_tm_continuity_state,
             tm_frame_remainder: rest
         }, empty_runtime_records()}

      {:error, reason, _next_tm_pipeline_state, _next_tm_continuity_state} ->
        {:error, {protocol_family, reason}}
    end
  end

  # A refused batch is the sign a stale SCID shows: control is told (at most every few seconds), and
  # pushes the routes it reads now (`ScidRefused`, `Missions.update_scid_routes/2`).
  defp tell_control_of_refusals(state, decode_result) do
    cache = ScidRoutesCache.note_refusals(state.scid_routes, decode_result)

    case ScidRoutesCache.take_refusal(cache) do
      {:notify, cache} ->
        Facts.publish_scid_refused(%ScidRefused{
          organization_id: state.active_activation.organization_id,
          mission_id: state.mission_id,
          source_endpoint_id: state.partition_key.value,
          observed_at: DateTime.utc_now()
        })

        cache

      {:none, cache} ->
        cache
    end
  end

  defp execute_dispatches(
         %{packet_records: []} = decode_result,
         state
       ) do
    {:ok, Map.put(decode_result, :dispatch_results, []), state, empty_runtime_records()}
  end

  defp execute_dispatches(%{packet_records: packet_records} = decode_result, state)
       when is_list(packet_records) do
    Enum.reduce_while(
      packet_records,
      {:ok, [], state, empty_runtime_records()},
      fn %PacketRecord{} = packet_record, {:ok, results, acc_state, runtime_records} ->
        with {:ok, %DispatchDecision{} = dispatch_decision} <-
               Dispatcher.dispatch(packet_record, acc_state.runtime_binding_set),
             {:ok, outputs, next_state, dispatch_runtime_records} <-
               execute_dispatch(packet_record, dispatch_decision, acc_state) do
          {:cont,
           {:ok,
            [
              %{
                packet_record: packet_record,
                dispatch_decision: dispatch_decision,
                outputs: outputs
              }
              | results
            ], next_state, merge_runtime_records(runtime_records, dispatch_runtime_records)}}
        else
          {:error, reason} ->
            {:halt, {:error, reason}}
        end
      end
    )
    |> case do
      {:ok, dispatch_results_reversed, next_state, runtime_records} ->
        {:ok, Map.put(decode_result, :dispatch_results, Enum.reverse(dispatch_results_reversed)),
         next_state, runtime_records}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp execute_dispatch(
         %PacketRecord{} = packet_record,
         %DispatchDecision{} = dispatch_decision,
         state
       ) do
    Enum.reduce_while(
      dispatch_decision.work_items,
      {:ok, [], state, empty_runtime_records()},
      fn %WorkItem{} = work_item, {:ok, outputs, acc_state, runtime_records} ->
        case execute_work_item(packet_record, work_item, acc_state) do
          {:ok, work_item_outputs, next_state, work_item_runtime_records} ->
            {:cont,
             {:ok, Enum.reverse(work_item_outputs, outputs), next_state,
              merge_runtime_records(runtime_records, work_item_runtime_records)}}

          {:error, reason} ->
            {:halt, {:error, reason}}
        end
      end
    )
    |> case do
      {:ok, outputs_reversed, next_state, runtime_records} ->
        {:ok, Enum.reverse(outputs_reversed), next_state, runtime_records}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp execute_work_item(%PacketRecord{} = packet_record, %WorkItem{} = work_item, state) do
    with {:ok, %Descriptor{} = descriptor, state} <- fetch_descriptor(state, work_item) do
      case descriptor.kind do
        :semantic_handler ->
          execute_semantic_handler(packet_record, work_item, state)

        :managed_application ->
          execute_managed_application(packet_record, work_item, state)

        kind ->
          {:error, {:unsupported_runtime_execution_kind, kind}}
      end
    end
  end

  defp fetch_descriptor(state, %WorkItem{handler_key: handler_key}) do
    with {:ok, descriptor, cache} <-
           DispatchCache.fetch_descriptor(
             state.dispatch_cache,
             state.process_namespace.capability_registry,
             handler_key
           ) do
      {:ok, descriptor, %{state | dispatch_cache: cache}}
    end
  end

  defp execute_semantic_handler(%PacketRecord{} = packet_record, %WorkItem{} = work_item, state) do
    with {:ok, handler_module, cache} <-
           DispatchCache.fetch_module(
             state.dispatch_cache,
             state.process_namespace.capability_registry,
             work_item.handler_key
           ),
         state = %{state | dispatch_cache: cache},
         {:ok, runtime_configuration} <-
           DispatchCache.resolve_packet_definition(
             state.dispatch_cache,
             work_item.handler_configuration
           ),
         runtime_work_item <- %WorkItem{
           work_item
           | handler_configuration: runtime_configuration
         },
         {:ok, outputs} <- handler_module.handle(packet_record, runtime_work_item) do
      {:ok, outputs, state, empty_runtime_records()}
    end
  end

  defp execute_managed_application(
         %PacketRecord{} = packet_record,
         %WorkItem{} = work_item,
         state
       ) do
    with {:ok, capability_instance_id} <- fetch_work_item_capability_instance_id(work_item),
         {:ok, %CapabilityInstance{} = capability_instance} <-
           fetch_runtime_capability_instance(state.runtime_binding_set, capability_instance_id),
         {:ok, application_state} <-
           fetch_managed_application_state(state, capability_instance_id),
         execution_context <-
           build_execution_context(
             state.active_activation,
             state.runtime_binding_set,
             state.partition_key,
             capability_instance,
             current_runtime_time(state)
           ),
         {:ok, %ExecutionResult{} = execution_result} <-
           CapabilityRegistry.handle_managed_record(
             state.process_namespace.capability_registry,
             capability_instance.family_key,
             packet_record,
             application_state,
             execution_context
           ),
         {:ok, %{timer_service: timer_service, timer_events: timer_events}} <-
           ActionExecutor.execute_many(
             execution_result.action_requests,
             capability_instance.capability_instance_id,
             state.timer_service
           ),
         {:ok, state_snapshot} <-
           CapabilityRegistry.snapshot_managed_state(
             state.process_namespace.capability_registry,
             capability_instance.family_key,
             execution_result.state,
             execution_context
           ) do
      {:ok, execution_result.records,
       put_managed_application_state(
         state,
         capability_instance.capability_instance_id,
         execution_result.state,
         timer_service
       ),
       managed_execution_runtime_records(
         :record_handled,
         capability_instance,
         execution_context,
         execution_result,
         execution_result.action_requests,
         timer_events,
         packet_record: packet_record,
         state_snapshot: state_snapshot
       )}
    end
  end

  defp execute_timer(capability_instance_id, timer_key, timer_entry, state) do
    with {:ok, %CapabilityInstance{} = capability_instance} <-
           fetch_runtime_capability_instance(state.runtime_binding_set, capability_instance_id),
         {:ok, application_state} <-
           fetch_managed_application_state(state, capability_instance_id),
         execution_context <-
           build_execution_context(
             state.active_activation,
             state.runtime_binding_set,
             state.partition_key,
             capability_instance,
             current_runtime_time(state),
             %{
               timer_key: timer_key,
               timer_due_at: timer_entry.due_at,
               timer_fired_at: current_runtime_time(state),
               timer_metadata: timer_entry.metadata
             }
           ),
         {:ok, %ExecutionResult{} = execution_result} <-
           CapabilityRegistry.handle_managed_timer(
             state.process_namespace.capability_registry,
             capability_instance.family_key,
             timer_key,
             application_state,
             execution_context
           ),
         {:ok, %{timer_service: timer_service, timer_events: timer_events}} <-
           ActionExecutor.execute_many(
             execution_result.action_requests,
             capability_instance.capability_instance_id,
             state.timer_service
           ),
         {:ok, state_snapshot} <-
           CapabilityRegistry.snapshot_managed_state(
             state.process_namespace.capability_registry,
             capability_instance.family_key,
             execution_result.state,
             execution_context
           ) do
      runtime_records =
        managed_execution_runtime_records(
          :timer_handled,
          capability_instance,
          execution_context,
          execution_result,
          execution_result.action_requests,
          [
            %{
              event_kind: :fired,
              timer_key: timer_key,
              due_at: timer_entry.due_at,
              metadata: timer_entry.metadata
            }
            | timer_events
          ],
          timer_key: timer_key,
          state_snapshot: state_snapshot
        )

      {:ok,
       state
       |> put_managed_application_state(
         capability_instance.capability_instance_id,
         execution_result.state,
         timer_service
       )
       |> store_async_outputs(execution_result.records), runtime_records}
    end
  end

  defp snapshot_managed_applications(state),
    do: PartitionBuilder.snapshot_managed_applications(state)

  defp validate_partition(%RawEvidence{} = raw_evidence, %PartitionKey{} = partition_key) do
    if PartitionKey.from_raw_evidence(raw_evidence) == partition_key do
      :ok
    else
      {:error, {:partition_mismatch, PartitionKey.identifier(partition_key)}}
    end
  end

  defp build_execution_context(
         %MissionRuntimeSpec{} = activation,
         %BindingSet{} = runtime_binding_set,
         %PartitionKey{} = partition_key,
         %CapabilityInstance{} = capability_instance,
         %DateTime{} = current_time,
         metadata \\ %{}
       ) do
    PartitionBuilder.execution_context(
      activation,
      runtime_binding_set,
      partition_key,
      capability_instance,
      current_time,
      metadata
    )
  end

  defp fetch_runtime_capability_instance(
         %BindingSet{} = runtime_binding_set,
         capability_instance_id
       ) do
    case BindingSet.fetch_capability_instance(runtime_binding_set, capability_instance_id) do
      {:ok, %CapabilityInstance{} = capability_instance} -> {:ok, capability_instance}
      :error -> {:error, {:unknown_capability_instance, capability_instance_id}}
    end
  end

  defp fetch_work_item_capability_instance_id(%WorkItem{
         capability_instance_id: capability_instance_id
       })
       when is_binary(capability_instance_id),
       do: {:ok, capability_instance_id}

  defp fetch_work_item_capability_instance_id(%WorkItem{}),
    do: {:error, :missing_capability_instance_id}

  defp fetch_managed_application_state(state, capability_instance_id)
       when is_binary(capability_instance_id) do
    case Map.fetch(state.managed_application_states, capability_instance_id) do
      {:ok, application_state} -> {:ok, application_state}
      :error -> {:error, {:managed_application_not_initialized, capability_instance_id}}
    end
  end

  defp put_managed_application_state(
         state,
         capability_instance_id,
         application_state,
         timer_service
       ) do
    %{
      state
      | managed_application_states:
          Map.put(state.managed_application_states, capability_instance_id, application_state),
        timer_service: timer_service
    }
  end

  defp store_async_outputs(state, outputs) when outputs == [], do: state

  defp store_async_outputs(state, outputs) when is_list(outputs) do
    %{state | async_outputs: Enum.take(state.async_outputs ++ outputs, -@max_async_outputs)}
  end

  defp empty_runtime_records, do: RuntimeRecords.empty()

  defp merge_runtime_records(left, right), do: RuntimeRecords.merge(left, right)

  defp managed_execution_runtime_records(
         event_kind,
         capability_instance,
         execution_context,
         execution_result,
         action_requests,
         timer_events,
         opts
       ) do
    RuntimeRecords.for_execution(
      event_kind,
      capability_instance,
      execution_context,
      execution_result,
      action_requests,
      timer_events,
      opts
    )
  end

  defp build_managed_timer_event(
         capability_instance,
         execution_context,
         timer_event,
         packet_record
       ) do
    RuntimeRecords.timer_event(
      capability_instance,
      execution_context,
      timer_event,
      packet_record
    )
  end

  defp persist_runtime_records(
         %{
           capability_records: capability_records,
           action_requests: action_requests,
           timer_events: timer_events
         },
         _policy
       )
       when capability_records == [] and action_requests == [] and timer_events == [] do
    :ok
  end

  defp persist_runtime_records(
         %{
           capability_records: capability_records,
           action_requests: action_requests,
           timer_events: timer_events
         },
         policy
       ) do
    runtime_writer(policy).persist_managed_runtime_records(
      capability_records,
      action_requests,
      timer_events
    )
  end

  defp maybe_persist_runtime_records(true, runtime_records, policy) do
    with {:ok, runtime_records} <- EffectIds.assign(runtime_records),
         :ok <- persist_runtime_records(runtime_records, policy) do
      {:ok, empty_runtime_records()}
    end
  end

  defp maybe_persist_runtime_records(false, runtime_records, _policy) do
    {:ok, runtime_records}
  end

  # Where runtime records and semantic timer results are written: Persistence, unless the owner
  # was started with `runtime_writer:` (a module with the same two functions; tests).
  defp runtime_writer(policy), do: Map.get(policy, :runtime_writer, Persistence)

  # A replay-id conflict (DECISIONS #99) is a bug the retry hits again. On the timer and activation
  # reconcile paths (reconcile runs in every live partition at once) the owner stops with a shutdown
  # so its transient child isn't restarted: one restart per tripped partition
  # would let a few partitions tripping together exhaust the mission's partition pool and take
  # every partition of the mission down. The coordinator backs the partition off instead
  # (MissionCoordinator.owner_down/3) and starts it again on the next request after the delay.
  # check_replay has already logged MM_REPLAY_ID_CONFLICT at error level.
  defp tripped(reason) do
    if replay_id_conflict?(reason), do: {:shutdown, {:replay_id_tripped, reason}}, else: reason
  end

  # Today's error reasons nest the conflict in tuples only. A conflict wrapped in a map or list
  # isn't found and falls back to the abnormal exit (restart and count): the old behaviour.
  defp replay_id_conflict?({:replay_id_conflict, _kind, _id}), do: true

  defp replay_id_conflict?(reason) when is_tuple(reason),
    do: reason |> Tuple.to_list() |> Enum.any?(&replay_id_conflict?/1)

  defp replay_id_conflict?(_reason), do: false

  defp drain_timer_records(state) do
    case next_timer_entry(state.timer_service) do
      nil ->
        {:ok, state}

      {capability_instance_id, timer_entry} ->
        advanced_state = advance_state_time(state, timer_entry.due_at)

        case execute_timer(
               capability_instance_id,
               timer_entry.timer_key,
               timer_entry,
               %{
                 advanced_state
                 | timer_service: remove_timer_entry(advanced_state.timer_service, timer_entry)
               }
             ) do
          {:ok, next_state, runtime_records} ->
            drain_timer_records(%{
              next_state
              | pending_runtime_records:
                  merge_runtime_records(next_state.pending_runtime_records, runtime_records)
            })

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  defp next_timer_entry(%TimerService{timers: timers}) do
    timers
    |> Map.values()
    |> Enum.sort_by(&{&1.due_at, &1.capability_instance_id, &1.timer_key})
    |> List.first()
    |> case do
      nil -> nil
      entry -> {entry.capability_instance_id, entry}
    end
  end

  defp remove_timer_entry(%TimerService{} = timer_service, timer_entry) do
    %TimerService{
      timer_service
      | timers:
          Map.delete(
            timer_service.timers,
            {timer_entry.capability_instance_id, timer_entry.timer_key}
          )
    }
  end

  defp build_timer_cancellation_records(state) do
    state.timer_service
    |> TimerService.snapshot()
    |> Enum.reduce([], fn timer_snapshot, acc ->
      case fetch_runtime_capability_instance(
             state.runtime_binding_set,
             timer_snapshot.capability_instance_id
           ) do
        {:ok, %CapabilityInstance{} = capability_instance} ->
          execution_context =
            build_execution_context(
              state.active_activation,
              state.runtime_binding_set,
              state.partition_key,
              capability_instance,
              current_runtime_time(state),
              %{reconciliation: true}
            )

          acc ++
            [
              build_managed_timer_event(
                capability_instance,
                execution_context,
                %{
                  event_kind: :canceled,
                  timer_key: timer_snapshot.timer_key,
                  due_at: timer_snapshot.due_at,
                  metadata: Map.put(timer_snapshot.metadata, :reason, :reconciled)
                },
                nil
              )
            ]

        {:error, _reason} ->
          acc
      end
    end)
  end

  defp default_initial_time(:replay, %MissionRuntimeSpec{} = activation),
    do: activation.activated_at

  defp default_initial_time(_clock_mode, %MissionRuntimeSpec{}), do: DateTime.utc_now()

  defp build_semantic_timers(activation, timer_service, cursors) do
    activation.runtime_plans
    |> PlanDecoder.decode(ExtensionPorts.registered_algorithms())
    |> Map.fetch!(:algorithms)
    |> Enum.flat_map(fn algorithm ->
      algorithm.triggers
      |> Enum.with_index()
      |> Enum.flat_map(fn {trigger, index} ->
        kind = value(trigger, :kind)
        interval_ms = value(trigger, :interval_ms)

        if kind in [:periodic, "periodic", :timer, "timer"] and
             is_integer(interval_ms) and interval_ms > 0 do
          timer_key =
            "semantic:" <> algorithm.algorithm_id <> ":" <> Integer.to_string(index)

          anchor = Map.get(cursors, timer_key, activation.activated_at)

          [
            %{
              timer_key: timer_key,
              timer_id: nil,
              timer_ref: nil,
              algorithm_id: algorithm.algorithm_id,
              interval_ms: interval_ms,
              due_at:
                SemanticTimerSchedule.first_due(
                  anchor,
                  interval_ms,
                  TimerService.current_time(timer_service),
                  TimerService.live?(timer_service)
                )
            }
          ]
        else
          []
        end
      end)
    end)
    |> Map.new(fn entry ->
      scheduled = schedule_semantic_timer(entry, timer_service)
      {scheduled.timer_key, scheduled}
    end)
  end

  defp schedule_semantic_timer(entry, timer_service) do
    timer_id = Ids.new("semantic_timer")

    timer_ref =
      if TimerService.live?(timer_service) do
        delay_ms =
          entry.due_at
          |> DateTime.diff(TimerService.current_time(timer_service), :millisecond)
          |> max(0)

        Process.send_after(
          self(),
          {:semantic_algorithm_timer, entry.timer_key, timer_id},
          delay_ms
        )
      end

    %{entry | timer_id: timer_id, timer_ref: timer_ref}
  end

  defp cancel_semantic_timers(timers) do
    Enum.each(timers, fn {_key, entry} ->
      if is_reference(entry.timer_ref), do: Process.cancel_timer(entry.timer_ref)
    end)

    :ok
  end

  defp semantic_timer_snapshot(timers) do
    timers
    |> Map.values()
    |> Enum.sort_by(&{&1.due_at, &1.algorithm_id, &1.timer_key})
    |> Enum.map(&Map.drop(&1, [:timer_ref]))
  end

  defp current_runtime_time(state), do: TimerService.current_time(state.timer_service)

  defp refresh_live_clock(%{timer_service: %TimerService{} = timer_service} = state) do
    if TimerService.live?(timer_service) do
      %{state | timer_service: TimerService.set_current_time(timer_service, DateTime.utc_now())}
    else
      state
    end
  end

  defp advance_state_time(
         %{timer_service: %TimerService{} = timer_service} = state,
         %DateTime{} = target_time
       ) do
    %{state | timer_service: TimerService.advance_to(timer_service, target_time)}
  end

  defp prepare_for_raw_evidence(state, %RawEvidence{} = raw_evidence) do
    case state.timer_service.clock do
      %Clock{} = clock when clock.mode == :replay ->
        advance_replay_time(state, raw_evidence_time(raw_evidence))

      %Clock{} ->
        {:ok, refresh_live_clock(state), empty_runtime_records()}
    end
  end

  defp advance_replay_time(state, %DateTime{} = target_time) do
    with {:ok, advanced_state, runtime_records} <-
           fire_due_timers_until(state, target_time, empty_runtime_records()) do
      {:ok, advance_state_time(advanced_state, target_time), runtime_records}
    end
  end

  defp fire_due_timers_until(state, %DateTime{} = target_time, runtime_records) do
    case next_due_runtime_timer(state, target_time) do
      nil ->
        {:ok, state, runtime_records}

      {:managed, capability_instance_id, timer_entry} ->
        timer_state = advance_state_time(state, timer_entry.due_at)

        case execute_timer(
               capability_instance_id,
               timer_entry.timer_key,
               timer_entry,
               %{
                 timer_state
                 | timer_service: remove_timer_entry(timer_state.timer_service, timer_entry)
               }
             ) do
          {:ok, next_state, timer_runtime_records} ->
            fire_due_timers_until(
              next_state,
              target_time,
              merge_runtime_records(runtime_records, timer_runtime_records)
            )

          {:error, reason} ->
            {:error, reason}
        end

      {:semantic, entry} ->
        timer_state =
          state
          |> advance_state_time(entry.due_at)
          |> Map.put(:semantic_timers, Map.delete(state.semantic_timers, entry.timer_key))

        case execute_semantic_timer(entry, timer_state) do
          {:ok, next_state} ->
            fire_due_timers_until(next_state, target_time, runtime_records)

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  defp next_due_runtime_timer(state, target_time) do
    managed =
      case next_due_timer_entry(state.timer_service, target_time) do
        nil ->
          []

        {capability_instance_id, entry} ->
          [{entry.due_at, :managed, capability_instance_id, entry}]
      end

    semantic =
      state.semantic_timers
      |> Map.values()
      |> Enum.filter(&(DateTime.compare(&1.due_at, target_time) != :gt))
      |> Enum.map(&{&1.due_at, :semantic, &1.timer_key, &1})

    (managed ++ semantic)
    |> Enum.sort_by(fn {due_at, kind, key, _entry} -> {due_at, kind, key} end)
    |> List.first()
    |> case do
      nil ->
        nil

      {_due_at, :managed, capability_instance_id, entry} ->
        {:managed, capability_instance_id, entry}

      {_due_at, :semantic, _timer_key, entry} ->
        {:semantic, entry}
    end
  end

  defp next_due_timer_entry(%TimerService{} = timer_service, %DateTime{} = target_time) do
    timer_service.timers
    |> Map.values()
    |> Enum.filter(fn entry ->
      DateTime.compare(entry.due_at, target_time) != :gt
    end)
    |> Enum.sort_by(&{&1.due_at, &1.capability_instance_id, &1.timer_key})
    |> List.first()
    |> case do
      nil -> nil
      entry -> {entry.capability_instance_id, entry}
    end
  end

  defp raw_evidence_time(%RawEvidence{} = raw_evidence) do
    raw_evidence.source_time || raw_evidence.receipt_time
  end

  defp value(map, key, default \\ nil),
    do: Map.get(map, key, Map.get(map, Atom.to_string(key), default))

  defp process_namespace(opts) do
    Keyword.get_lazy(opts, :process_namespace, &ProcessNamespace.default/0)
  end
end
