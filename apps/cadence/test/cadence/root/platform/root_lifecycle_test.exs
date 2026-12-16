defmodule Cadence.Platform.RootLifecycleTest do
  use Cadence.ProcessDataCase, async: false, support: Cadence.ControlRuntimeTestSupport

  @moduletag :ingest_journal_matrix

  alias Cadence.Commanding.ProcessNamespace
  alias Cadence.Commanding.Queue.CommandQueueEntryRow
  alias Cadence.Commanding.Queue.{CommandRequestRow, Dispatcher, DispatchSupervisor}
  alias Cadence.Commanding.Queue.Contracts.CommandQueueEntry
  alias Cadence.Commanding.Queue.VerifierScheduler
  alias Cadence.Commanding.Requests.Contracts.CommandRequest
  alias Cadence.Contacts.Composition, as: ContactsComposition
  alias Cadence.Contacts.Schedule
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.Fleet.MissionControl, as: ControlMissions
  alias Cadence.Fleet.MissionControl.Reconciler
  alias Cadence.Fleet.ProcessNamespace, as: ControlProcessNamespace
  alias Cadence.GroundNetwork.LinkProfiles.Contracts.Path, as: ContactPath
  alias Cadence.MissionRuntime.Composition, as: DataComposition
  alias Cadence.MissionRuntime.Engine
  alias Cadence.MissionRuntime.Engine.Contracts.Facts
  alias Cadence.MissionRuntime.ProcessNamespace, as: RuntimeProcessNamespace
  alias Cadence.Workspace.Dashboards.{DashboardResolveResult, RuntimeCache, RuntimeCacheKey}
  alias Cadence.Workspace.Dashboards.{RuntimeComposition, SourceCircuitBreaker}

  alias Cadence.MissionRuntime.Engine.Contracts.{ManagedRecordsPersisted, TransportActionRequest}
  alias Cadence.MissionRuntime.Engine.IngressArchiveConsumer

  alias Cadence.MissionRuntime.Engine.Contracts.{
    ProcessingResultsPersisted,
    RealizedContactRuntimeSpec
  }

  alias Cadence.MissionRuntime.Engine.MissionRuntime

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.MissionRuntime.Engine.Contracts.TransportRecordsPersisted
  alias Cadence.MissionRuntime.Ingress.Profiler
  alias Cadence.MissionRuntime.IngressArchive
  alias Cadence.MissionRuntime.IngressJournal.{FileSystem, Identity}
  alias Cadence.MissionRuntime.Protocol.RecordArchive
  alias Cadence.Platform.Repo
  alias Cadence.RootComposition
  alias Cadence.Telemetry.Storage.CurrentValueStore
  alias Cadence.Telemetry.Storage.HistoryStore
  alias Cadence.Telemetry.Storage.Runtime.Plugin, as: TelemetryPlugin
  alias Cadence.Telemetry.Storage.RuntimeHealth

  @tag :tmp_dir
  test "two composed roots isolate same-identity behavior and survivor lifecycle", %{
    tmp_dir: test_root
  } do
    unique = System.unique_integer([:positive])
    organization_id = "root-lifecycle-org-#{unique}"
    mission_id = "root-lifecycle-mission-#{unique}"
    test_pid = self()

    Cadence.DataCase.persist_mission_scope(organization_id, mission_id)

    alpha = instance(:alpha, test_root, organization_id, mission_id, test_pid)
    bravo = instance(:bravo, test_root, organization_id, mission_id, test_pid)

    alpha_roots = start_roots(alpha.composition, organization_id)
    bravo_roots = start_roots(bravo.composition, organization_id)
    attach_verifier_notification_telemetry()
    persist_pending_command_lane(organization_id, mission_id)

    assert_root_behavior(alpha, mission_id, organization_id, 10)
    assert_root_behavior(bravo, mission_id, organization_id, 20)
    assert_contact_command_routing(alpha, organization_id, mission_id)
    refute_received {:root_lane_dispatch, :bravo, _lane, _opts}
    assert_contact_command_routing(bravo, organization_id, mission_id)
    assert_fact_routing(alpha, mission_id)
    assert_fact_routing(bravo, mission_id)

    {alpha_runtime, alpha_control, alpha_scheduler} =
      start_same_identity_missions(alpha, mission_id)

    {bravo_runtime, bravo_control, bravo_scheduler} =
      start_same_identity_missions(bravo, mission_id)

    refute alpha_runtime == bravo_runtime
    refute alpha_control == bravo_control
    refute alpha_scheduler == bravo_scheduler

    assert_command_owner(alpha, organization_id, mission_id)
    assert_command_owner(bravo, organization_id, mission_id)

    {alpha_journal, alpha_journal_pid, alpha_entry} =
      start_and_append_path(alpha, mission_id, "alpha")

    {bravo_journal, bravo_journal_pid, bravo_entry} =
      start_and_append_path(bravo, mission_id, "bravo")

    refute Identity.evidence_id(alpha_entry) == Identity.evidence_id(bravo_entry)
    assert {:ok, alpha_snapshot} = FileSystem.snapshot(alpha_journal)
    assert {:ok, bravo_snapshot} = FileSystem.snapshot(bravo_journal)
    refute alpha_snapshot.stream_id == bravo_snapshot.stream_id
    refute alpha_snapshot.stream_path == bravo_snapshot.stream_path

    assert_archived(alpha, mission_id, alpha_entry, "alpha")
    assert_archived(bravo, mission_id, bravo_entry, "bravo")

    stop_root_set(alpha.composition)

    refute Process.alive?(alpha_roots.platform)
    refute Process.alive?(alpha_roots.runtime)
    refute Process.alive?(alpha_roots.control)
    refute Process.alive?(alpha_roots.contacts)
    refute Process.alive?(alpha_roots.commanding)
    refute Process.alive?(alpha_roots.fleet)
    refute Process.alive?(alpha_roots.projections)
    refute Process.alive?(alpha_journal_pid)
    refute Process.alive?(alpha_scheduler)
    assert_stopped(alpha)

    assert Process.alive?(bravo_roots.platform)
    assert Process.alive?(bravo_roots.runtime)
    assert Process.alive?(bravo_roots.control)
    assert Process.alive?(bravo_roots.contacts)
    assert Process.alive?(bravo_roots.commanding)
    assert Process.alive?(bravo_roots.fleet)
    assert Process.alive?(bravo_roots.projections)
    assert Process.alive?(bravo_journal_pid)

    assert_surviving_behavior(
      bravo,
      mission_id,
      organization_id,
      bravo_runtime,
      bravo_control,
      bravo_scheduler
    )

    receipt_time = DateTime.add(bravo_entry.receipt_time, 1, :second)
    metadata = %{mission_id: mission_id, protocol_family: :tm, ingress_metadata: %{}}

    assert {:ok, bravo_after_stop} =
             FileSystem.append(bravo_journal, "alive", receipt_time, metadata)

    assert {:ok, survivor_snapshot} = FileSystem.snapshot(bravo_journal)
    assert survivor_snapshot.next_offset == bravo_after_stop.end_offset
    assert String.starts_with?(survivor_snapshot.stream_path, bravo.journal_root)
  end

  defp start_roots(composition, organization_id) do
    %{
      platform:
        start_supervised!(
          {Cadence.Platform.Supervisor,
           composition: composition.platform,
           event_bus_child_opts: [name: Cadence.Platform.EventBus]}
        ),
      runtime:
        start_supervised!(
          {Cadence.MissionRuntime.Engine.Supervisor,
           composition: composition.mission_runtime,
           process_namespace: RuntimeProcessNamespace.default(),
           persistence_policy: %{event_bus: Cadence.Platform.EventBus},
           mission_runtime_opts: [
             organization_id: organization_id,
             persist_runtime_records?: false,
             ingress_journal_policy: FileSystem.policy(enabled?: false)
           ]}
        ),
      fleet:
        start_supervised!(
          Supervisor.child_spec(
            {Cadence.Fleet.Supervisor,
             composition: composition.fleet,
             name: nil,
             mission_runtime_opts:
               [reconciler_opts: [reconcile_on_start?: false, safety_poll?: false]] ++
                 ContactsComposition.mission_process_opts(composition.contacts)},
            id: {Cadence.Fleet.Supervisor, composition.fleet.process_namespace.registry}
          )
        ),
      contacts:
        start_supervised!(
          Supervisor.child_spec(
            {Cadence.Contacts.Supervisor, composition: composition.contacts},
            id: {Cadence.Contacts.Supervisor, composition.fleet.process_namespace.root_supervisor}
          )
        ),
      commanding:
        start_supervised!(
          Supervisor.child_spec(
            {Cadence.Commanding.Supervisor, composition: composition.commanding},
            id:
              {Cadence.Commanding.Supervisor, composition.fleet.process_namespace.root_supervisor}
          )
        ),
      control:
        start_supervised!(
          {Cadence.Control.Supervisor,
           fleet: composition.fleet, data_connections: composition.data_connections}
        ),
      projections:
        start_supervised!(
          {Cadence.Workspace.Supervisor,
           composition: composition.workspace,
           dashboard_runtime_composition: RuntimeComposition.new!(),
           runtime_fact_consumer_opts: [event_bus: Cadence.Platform.EventBus]}
        ),
      dashboards:
        start_supervised!(
          {Cadence.Workspace.Dashboards.Supervisor,
           name: composition.workspace.dashboards_supervisor_name,
           runtime: composition.workspace.dashboard_runtime_composition,
           event_bus: composition.workspace.event_bus,
           fact_consumer_opts: composition.workspace.dashboard_runtime_fact_consumer_opts}
        )
    }
  end

  defp assert_root_behavior(instance, mission_id, organization_id, raw_value) do
    composition = instance.composition
    sample = sample(mission_id, raw_value)

    assert :ok =
             CurrentValueStore.record_samples(telemetry(composition).current_value_store_policy, [
               sample
             ])

    assert :ok =
             HistoryStore.persist_samples(telemetry(composition).history_store_policy, [sample])

    assert CurrentValueStore.latest_value(
             telemetry(composition).current_value_store_policy,
             mission_id,
             sample.point_id,
             []
           ).raw_value == raw_value

    assert [stored] =
             HistoryStore.sample_history(
               telemetry(composition).history_store_policy,
               mission_id,
               sample.point_id,
               order: :asc,
               limit: 10
             )

    assert stored.raw_value == raw_value

    profiler = composition.mission_runtime.profiler_child_opts[:name]
    count = if instance.owner == :alpha, do: 1, else: 2
    assert :ok = Profiler.record_projected_persistence(profiler, mission_id, count, count * 100)
    assert Profiler.snapshot(profiler, mission_id).stages.persistence.count == count

    runtime_health = telemetry(composition).runtime_health_child_opts[:name]

    assert :ok =
             RuntimeHealth.execute(
               runtime_health,
               [:cadence, :commanding, :dispatcher, :reconcile],
               %{pending_lane_count: count},
               %{reason: :manual, organization_id: organization_id, mission_id: mission_id}
             )

    assert RuntimeHealth.snapshot(runtime_health).total_events == 1

    cache = composition.workspace.dashboard_runtime_composition.runtime_cache
    key = cache_key(mission_id)
    result = %DashboardResolveResult{dashboard_id: Atom.to_string(instance.owner)}
    assert :ok = RuntimeCache.put_plan(key, result, cache)
    assert {:ok, ^result} = RuntimeCache.get_plan(key, cache)

    breaker = composition.workspace.dashboard_runtime_composition.source_circuit_breaker
    source_key = {organization_id, mission_id, :telemetry, "shared-source", :flight, "shared"}
    assert %{state: :open} = SourceCircuitBreaker.record_failure(breaker, source_key, :failed, [])

    assert is_pid(Process.whereis(instance.addresses.ingress_writer))
    assert is_pid(Process.whereis(instance.addresses.record_writer))

    assert IngressArchive.stats(composition.mission_runtime.ingress_archive_policy, mission_id).queue_depth ==
             0

    assert RecordArchive.stats(composition.mission_runtime.record_archive_policy, mission_id).queue_depth ==
             0
  end

  defp assert_fact_routing(instance, mission_id) do
    owner = instance.owner
    other_owner = if owner == :alpha, do: :bravo, else: :alpha
    telemetry_samples = [sample(mission_id, if(owner == :alpha, do: 40, else: 50))]

    assert :ok =
             Facts.publish(
               instance.composition.platform.event_bus,
               %ProcessingResultsPersisted{
                 batch_id: "shared-batch-#{owner}",
                 evidence_ids: [],
                 telemetry_samples: telemetry_samples,
                 persisted_at: DateTime.utc_now()
               }
             )

    assert_receive {:root_verifier_notification, ^owner, 0}, 5_000
    refute_received {:root_verifier_notification, ^other_owner, _count}
    refute_received {:root_verifier_notification, :default, _count}

    transport_action_request = transport_action_request(mission_id, owner)

    assert :ok =
             Facts.publish(
               instance.composition.platform.event_bus,
               %TransportRecordsPersisted{
                 capability_records: [],
                 action_requests: [transport_action_request],
                 timer_events: [],
                 persisted_at: DateTime.utc_now()
               }
             )

    assert_receive {:root_verifier_notification, ^owner, 0}, 5_000
    refute_received {:root_verifier_notification, ^other_owner, _count}
    refute_received {:root_verifier_notification, :default, _count}

    records = [%{request_id: "shared-action"}]

    assert :ok =
             Facts.publish(
               instance.composition.platform.event_bus,
               %ManagedRecordsPersisted{
                 capability_records: [],
                 action_requests: records,
                 timer_events: [],
                 persisted_at: DateTime.utc_now()
               }
             )

    assert_receive {:root_projection_runtime, ^owner, ^records}
  end

  defp start_same_identity_missions(instance, mission_id) do
    runtime_namespace = instance.composition.mission_runtime.runtime_process_namespace
    control_namespace = instance.composition.fleet.process_namespace

    assert {:ok, runtime} = Engine.ensure_mission_started(runtime_namespace, mission_id)
    assert {:ok, control} = ControlMissions.ensure_started(control_namespace, mission_id)

    assert %{mission_id: ^mission_id, safety_timer_scheduled?: false} =
             Reconciler.snapshot(control_namespace, mission_id)

    scheduler =
      GenServer.whereis(Schedule.scheduler_name(control_namespace, mission_id))

    assert is_pid(scheduler)

    {runtime, control, scheduler}
  end

  defp assert_command_owner(instance, organization_id, mission_id) do
    namespace = instance.composition.commanding.command_process_namespace
    assert {:ok, %{pending_lane_count: 1}} = Dispatcher.reconcile_now(namespace)
    assert_receive {:root_pending_lanes, owner} when owner == instance.owner

    assert {:ok, lane} =
             DispatchSupervisor.lane_dispatcher(
               namespace,
               organization_id,
               mission_id,
               "shared-lane"
             )

    assert Process.alive?(lane)

    assert %{projected_verifier_count: 0, timeout_timer_count: 0} =
             VerifierScheduler.snapshot(namespace)
  end

  defp start_and_append_path(instance, mission_id, payload) do
    namespace = instance.composition.mission_runtime.runtime_process_namespace
    assert {:ok, spec} = realized_contact_spec(mission_id)
    assert {:ok, _contact} = Engine.start_realized_contact(namespace, spec)

    journal =
      MissionRuntime.provider_ingress_journal_name(
        namespace,
        mission_id,
        "shared-contact",
        "shared-path",
        "shared-provider"
      )

    assert {:ok, journal_pid} = FileSystem.lookup(journal)
    receipt_time = DateTime.from_unix!(1_703_000_000, :second)
    metadata = %{mission_id: mission_id, protocol_family: :tm, ingress_metadata: %{}}
    assert {:ok, entry} = FileSystem.append(journal, payload, receipt_time, metadata)
    {journal, journal_pid, entry}
  end

  defp assert_archived(instance, mission_id, entry, expected_payload) do
    namespace = instance.composition.mission_runtime.runtime_process_namespace

    consumer =
      MissionRuntime.provider_ingress_archive_consumer_name(
        namespace,
        mission_id,
        "shared-contact",
        "shared-path",
        "shared-provider"
      )

    assert {:ok, %{status: :quiesced, archived_entries: 1}} =
             IngressArchiveConsumer.quiesce(consumer)

    assert {:ok, evidence} =
             IngressArchive.fetch_raw_evidence(
               instance.composition.mission_runtime.ingress_archive_policy,
               mission_id,
               Identity.evidence_id(entry)
             )

    assert evidence.raw == expected_payload
  end

  defp assert_stopped(instance) do
    composition = instance.composition

    for name <- [
          composition.platform.event_bus,
          instance.addresses.current_store,
          instance.addresses.history_store,
          composition.mission_runtime.profiler_child_opts[:name],
          telemetry(composition).runtime_health_child_opts[:name],
          RuntimeCache.server(composition.workspace.dashboard_runtime_composition.runtime_cache),
          composition.workspace.dashboard_runtime_composition.source_circuit_breaker,
          composition.commanding.command_process_namespace.dispatcher,
          composition.commanding.command_process_namespace.verifier_scheduler
        ] do
      assert Process.whereis(name) == nil
    end
  end

  defp assert_surviving_behavior(
         instance,
         mission_id,
         organization_id,
         runtime,
         control,
         scheduler
       ) do
    composition = instance.composition
    assert Process.whereis(composition.platform.event_bus) |> Process.alive?()

    assert {:ok, ^runtime} =
             Engine.ensure_mission_started(
               composition.mission_runtime.runtime_process_namespace,
               mission_id
             )

    assert {:ok, ^control} =
             ControlMissions.ensure_started(
               composition.fleet.process_namespace,
               mission_id
             )

    assert ^scheduler =
             GenServer.whereis(
               Schedule.scheduler_name(
                 composition.fleet.process_namespace,
                 mission_id
               )
             )

    assert_fact_routing(instance, mission_id)
    assert_command_owner(instance, organization_id, mission_id)

    survivor_sample = sample(mission_id, 30)

    assert :ok =
             CurrentValueStore.record_samples(telemetry(composition).current_value_store_policy, [
               survivor_sample
             ])

    assert CurrentValueStore.latest_value(
             telemetry(composition).current_value_store_policy,
             mission_id,
             survivor_sample.point_id,
             []
           ).raw_value == 30

    cache = composition.workspace.dashboard_runtime_composition.runtime_cache

    assert {:ok, %DashboardResolveResult{dashboard_id: "bravo"}} =
             RuntimeCache.get_plan(cache_key(mission_id), cache)

    assert %{projected_verifier_count: 0} =
             VerifierScheduler.snapshot(composition.commanding.command_process_namespace)
  end

  defp instance(owner, test_root, organization_id, mission_id, test_pid) do
    addresses = addresses(owner)
    instance_root = Path.join(test_root, Atom.to_string(owner))
    ingress_root = Path.join(instance_root, "ingress")
    record_root = Path.join(instance_root, "records")
    journal_root = Path.join(instance_root, "journal")
    cache = RuntimeCache.client(addresses.dashboard_cache)

    dashboard_runtime =
      RuntimeComposition.new!(
        runtime_cache: cache,
        runtime_cache_child_opts: [id: addresses.dashboard_cache, name: addresses.dashboard_cache],
        runtime_invalidation_cache: cache,
        source_circuit_breaker: addresses.source_circuit_breaker,
        source_circuit_breaker_child_opts: [
          id: addresses.source_circuit_breaker,
          name: addresses.source_circuit_breaker,
          runtime_composed?: true,
          failure_threshold: 1,
          backoff_ms: 60_000
        ]
      )

    composition =
      RootComposition.new!(
        platform_supervisor_name: addresses.platform_supervisor,
        platform_children: [],
        event_bus: addresses.event_bus,
        event_bus_child_opts: [delivery: :sync, before_notify: nil],
        runtime_process_namespace: runtime_namespace(owner),
        fleet_process_namespace: control_namespace(owner),
        contacts_process_namespace: Cadence.Contacts.ProcessNamespace.new!([]),
        command_process_namespace: command_namespace(owner),
        projections_supervisor_name: addresses.projections_supervisor,
        dashboards_supervisor_name: addresses.dashboards_supervisor,
        ingress_archive_config: [
          module: Cadence.MissionRuntime.IngressArchive.FileSystem,
          name: addresses.ingress_writer,
          instance_id: "root-lifecycle-#{owner}-#{mission_id}",
          base_path: ingress_root,
          repo: Repo,
          flush_interval_ms: 60_000,
          flush_count: 100
        ],
        record_archive_config: [
          module: Cadence.MissionRuntime.Protocol.RecordArchive.FileSystem,
          name: addresses.record_writer,
          instance_id: "root-lifecycle-records-#{owner}-#{mission_id}",
          base_path: record_root,
          repo: Repo,
          flush_interval_ms: 60_000,
          flush_count: 100
        ],
        current_value_store_config: [
          module: Cadence.Telemetry.Storage.CurrentValueStore.ETS,
          name: addresses.current_store,
          child_id: addresses.current_child_id,
          table_name: addresses.current_table
        ],
        telemetry_storage_config: [writer: Cadence.Telemetry.Storage.Storage.Writers.Noop],
        history_store_config: [
          module: Cadence.Telemetry.Storage.HistoryStore.ETS,
          name: addresses.history_store,
          child_id: addresses.history_child_id,
          table_name: addresses.history_table,
          config_table_name: addresses.history_config_table,
          max_samples_per_point: 10
        ],
        ingress_archive_consumer_config: [
          required_completion: :durable,
          poll_interval_ms: 60_000,
          max_batch_entries: 10,
          max_batch_bytes: 1_024,
          max_dwell_ms: 60_000,
          retry_initial_ms: 1,
          retry_max_ms: 10
        ],
        ingress_journal_policy:
          FileSystem.policy(
            enabled?: true,
            base_path: journal_root,
            durability: :page_cache,
            consumers: [:processing, :archive],
            max_bytes: 1_024 * 1_024,
            segment_bytes: 64 * 1_024,
            capture_record_bytes: 1_024,
            checkpoint_interval_ms: 60_000,
            processing_poll_interval_ms: 60_000,
            processing_max_batch_entries: 10,
            processing_max_batch_bytes: 1_024
          ),
        profiler_child_opts: [name: addresses.profiler],
        runtime_health_child_opts: [
          name: addresses.runtime_health,
          event_route: addresses.runtime_health_route
        ],
        dashboard_runtime_composition: dashboard_runtime,
        dashboard_runtime_fact_consumer_opts: [name: addresses.dashboard_fact_consumer],
        control_contact_fact_consumer_opts: [],
        control_runtime_fact_consumer_opts: [],
        projections_runtime_fact_consumer_opts: [
          name: addresses.projections_runtime_consumer,
          project_records: fn records ->
            send(test_pid, {:root_projection_runtime, owner, records})
          end
        ],
        telemetry_fact_consumer_opts: [
          name: addresses.projections_telemetry_consumer,
          refresh_point: fn _mission_id, _point_id, _opts -> {:ok, nil} end
        ],
        projections_domain_fact_consumer_opts: [
          name: addresses.projections_domain_consumer,
          project_fact: fn _fact -> :ok end
        ],
        contact_scheduler_config: [
          enabled: true,
          auto_schedule?: false,
          run_on_boot?: false,
          safety_poll_interval_ms: :timer.hours(1)
        ],
        contact_scheduler_global_safety_config: [enabled: false],
        provider_reservation_reconciler_config: [enabled: false],
        provider_event_ingestion_config: [enabled: false],
        command_dispatch_supervisor_child_opts: [
          auto_schedule?: false,
          run_on_boot?: false,
          requeue_release_pending_fun: fn -> 0 end,
          dispatch_fun: fn _organization_id,
                           mission_id,
                           queue_lane_key,
                           _released_by,
                           dispatch_opts ->
            send(test_pid, {:root_lane_dispatch, owner, self(), dispatch_opts})

            {:error, {:command_queue_lane_no_release_target, queue_lane_key, mission_id}}
          end,
          list_pending_queue_lanes_fun: fn ->
            send(test_pid, {:root_pending_lanes, owner})

            [
              %{
                organization_id: organization_id,
                mission_id: mission_id,
                queue_lane_key: "shared-lane"
              }
            ]
          end,
          lane_dispatcher_opts: [run_on_boot?: false]
        ],
        command_verifier_scheduler_child_opts: [
          auto_schedule?: false,
          run_on_boot?: false,
          projection_query_fun: fn -> [] end,
          timeout_reconcile_fun: fn _reference_time -> {:ok, []} end,
          telemetry_metadata: %{test_owner: owner}
        ],
        data_source_probe_scheduler_config: [enabled?: false],
        mission_health_observability_children: []
      )

    %{
      addresses: addresses,
      composition: composition,
      journal_root: journal_root,
      owner: owner
    }
  end

  defp realized_contact_spec(mission_id) do
    RealizedContactRuntimeSpec.new(%{
      realized_contact_id: "shared-contact",
      mission_id: mission_id,
      source_endpoint_refs: ["shared-source"],
      contact_intents: [:telemetry],
      clock_mode: :live,
      initial_time: DateTime.from_unix!(1_703_000_000, :second),
      paths: [
        %{
          path_id: "shared-path",
          direction: :downlink,
          selection_role: :selected,
          source_endpoint_ref: "shared-source",
          provider_bindings: [
            %{
              provider_binding_id: "shared-provider",
              adapter_key: :tcp_socket,
              configuration: %{
                mode: :listen,
                expected_peer_addresses: ["127.0.0.1/32", "::1/128"],
                port: 0,
                ingress_protocol_family: :tm,
                frame_size: 5,
                ingress_metadata: %{frame_size: 5, ocf_length: 0}
              }
            }
          ]
        }
      ]
    })
  end

  defp persist_pending_command_lane(organization_id, mission_id) do
    now = DateTime.utc_now()
    command_request_id = "root-lifecycle-command-request-#{mission_id}"

    command_request =
      CommandRequest.new(%{
        command_request_id: command_request_id,
        organization_id: organization_id,
        mission_id: mission_id,
        source_endpoint_ref: "contact-command-lane",
        mission_model_revision_id: "root-lifecycle-mission-model",
        command_id: "root-lifecycle-command",
        command_name: "ROOT_LIFECYCLE_COMMAND",
        lifecycle_state: :queued,
        requested_by: %{"service" => "root_lifecycle_test"},
        requested_at: now
      })

    queue_entry =
      CommandQueueEntry.new(%{
        command_queue_entry_id: "root-lifecycle-queue-entry-#{mission_id}",
        organization_id: organization_id,
        mission_id: mission_id,
        command_request_id: command_request_id,
        source_endpoint_ref: "contact-command-lane",
        queue_lane_key: "contact-command-lane",
        priority: 1,
        queue_sequence: System.unique_integer([:positive, :monotonic]),
        lifecycle_state: :pending,
        enqueued_by: %{"service" => "root_lifecycle_test"},
        enqueued_at: now
      })

    assert %CommandRequestRow{} =
             Repo.insert!(Cadence.CommandMemberFixtures.changeset(command_request))

    assert %CommandQueueEntryRow{} =
             Repo.insert!(CommandQueueEntryRow.changeset(queue_entry))
  end

  defp assert_contact_command_routing(instance, organization_id, mission_id) do
    owner = instance.owner
    namespace = instance.composition.commanding.command_process_namespace

    contact =
      RealizedContact.new(%{
        realized_contact_id: "root-lifecycle-contact-#{owner}",
        organization_id: organization_id,
        mission_id: mission_id,
        source_endpoint_refs: ["contact-command-lane"],
        paths: [
          ContactPath.new(%{
            path_id: "root-lifecycle-uplink-#{owner}",
            direction: :uplink,
            selection_role: :selected,
            source_endpoint_ref: "contact-command-lane"
          })
        ]
      })

    assert :ok =
             Cadence.Contacts.Schedule.Contracts.Facts.publish(
               instance.composition.platform.event_bus,
               contact
             )

    assert_received {:root_lane_dispatch, ^owner, lane, dispatch_opts}
    assert dispatch_opts[:process_namespace] == namespace

    assert {:ok, ^lane} =
             DispatchSupervisor.lane_dispatcher(
               namespace,
               organization_id,
               mission_id,
               "contact-command-lane"
             )

    assert :error =
             DispatchSupervisor.lane_dispatcher(
               ProcessNamespace.default(),
               organization_id,
               mission_id,
               "contact-command-lane"
             )
  end

  defp transport_action_request(mission_id, owner) do
    %TransportActionRequest{
      action_request_id: "root-lifecycle-action-#{owner}",
      mission_id: mission_id,
      realized_contact_id: "root-lifecycle-contact-#{owner}",
      path_id: "root-lifecycle-uplink-#{owner}",
      capability_instance_id: "root-lifecycle-uplink-gateway-#{owner}",
      family_key: :uplink_gateway,
      activation_id: "root-lifecycle-activation-#{owner}",
      binding_set_id: "root-lifecycle-binding-set-#{owner}",
      binding_set_version: 1,
      partition_affinity: :source_endpoint,
      partition_value: "contact-command-lane",
      command_release_attempt_id: "root-lifecycle-release-attempt-#{owner}",
      command_request_id: "root-lifecycle-command-request-#{mission_id}",
      source_endpoint_ref: "contact-command-lane",
      command_name: "ROOT_LIFECYCLE_COMMAND",
      signal_phase: :acceptance,
      action_kind: :uplink_request,
      request_document: %{},
      requested_at: DateTime.utc_now(),
      metadata: %{}
    }
  end

  defp attach_verifier_notification_telemetry do
    test_pid = self()
    handler_id = {__MODULE__, :verifier_notification, make_ref()}

    :ok =
      :telemetry.attach(
        handler_id,
        [:cadence, :commanding, :verifier_scheduler, :notification],
        fn _event, measurements, metadata, _config ->
          send(
            test_pid,
            {:root_verifier_notification, Map.get(metadata, :test_owner, :default),
             measurements.count}
          )
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  defp stop_root_set(composition) do
    assert :ok = stop_supervised(composition.fleet.process_namespace.root_supervisor)

    assert :ok =
             stop_supervised(
               {Cadence.Commanding.Supervisor,
                composition.fleet.process_namespace.root_supervisor}
             )

    assert :ok =
             stop_supervised(
               {Cadence.Contacts.Supervisor, composition.fleet.process_namespace.root_supervisor}
             )

    assert :ok =
             stop_supervised(
               {Cadence.Fleet.Supervisor, composition.fleet.process_namespace.registry}
             )

    assert :ok = stop_supervised(composition.workspace.dashboards_supervisor_name)
    assert :ok = stop_supervised(composition.workspace.projections_supervisor_name)

    assert :ok =
             stop_supervised(
               composition.mission_runtime.runtime_process_namespace.root_supervisor
             )

    assert :ok = stop_supervised(composition.platform.platform_supervisor_name)
  end

  defp cache_key(mission_id),
    do: %RuntimeCacheKey{
      layer: :plan,
      fingerprint: "shared-root-plan",
      parts: %{mission_id: mission_id}
    }

  defp sample(mission_id, raw_value) do
    receipt_time = DateTime.from_unix!(1_703_000_100 + raw_value, :second)

    %Sample{
      sample_id: "shared-sample",
      mission_id: mission_id,
      point_id: "HK.shared",
      point_name: "HK.shared",
      packet_definition_id: "shared-packet-definition",
      packet_definition_version: 1,
      packet_id: "shared-packet",
      evidence_id: "shared-evidence",
      raw_value: raw_value,
      engineering_value: raw_value,
      quality_state: :good,
      receipt_time: receipt_time,
      generation_time: receipt_time,
      provenance: %{}
    }
  end

  defp runtime_namespace(:alpha) do
    RuntimeProcessNamespace.new!(
      root_supervisor: __MODULE__.AlphaRuntimeSupervisor,
      registry: __MODULE__.AlphaRuntimeRegistry,
      mission_supervisor: __MODULE__.AlphaRuntimeMissionSupervisor,
      capability_registry: __MODULE__.AlphaRuntimeCapabilityRegistry
    )
  end

  defp runtime_namespace(:bravo) do
    RuntimeProcessNamespace.new!(
      root_supervisor: __MODULE__.BravoRuntimeSupervisor,
      registry: __MODULE__.BravoRuntimeRegistry,
      mission_supervisor: __MODULE__.BravoRuntimeMissionSupervisor,
      capability_registry: __MODULE__.BravoRuntimeCapabilityRegistry
    )
  end

  defp control_namespace(:alpha) do
    ControlProcessNamespace.new!(
      root_supervisor: __MODULE__.AlphaControlSupervisor,
      registry: __MODULE__.AlphaControlRegistry,
      mission_supervisor: __MODULE__.AlphaControlMissionSupervisor,
      mission_recovery: __MODULE__.AlphaMissionRecovery
    )
  end

  defp control_namespace(:bravo) do
    ControlProcessNamespace.new!(
      root_supervisor: __MODULE__.BravoControlSupervisor,
      registry: __MODULE__.BravoControlRegistry,
      mission_supervisor: __MODULE__.BravoControlMissionSupervisor,
      mission_recovery: __MODULE__.BravoMissionRecovery
    )
  end

  defp command_namespace(:alpha) do
    ProcessNamespace.new!(
      root_supervisor: __MODULE__.AlphaCommandSupervisor,
      registry: __MODULE__.AlphaCommandRegistry,
      lane_supervisor: __MODULE__.AlphaCommandLaneSupervisor,
      dispatcher: __MODULE__.AlphaCommandDispatcher,
      verifier_scheduler: __MODULE__.AlphaCommandVerifierScheduler,
      contact_fact_consumer: __MODULE__.AlphaContactFactConsumer,
      runtime_fact_consumer: __MODULE__.AlphaControlRuntimeFactConsumer
    )
  end

  defp command_namespace(:bravo) do
    ProcessNamespace.new!(
      root_supervisor: __MODULE__.BravoCommandSupervisor,
      registry: __MODULE__.BravoCommandRegistry,
      lane_supervisor: __MODULE__.BravoCommandLaneSupervisor,
      dispatcher: __MODULE__.BravoCommandDispatcher,
      verifier_scheduler: __MODULE__.BravoCommandVerifierScheduler,
      contact_fact_consumer: __MODULE__.BravoContactFactConsumer,
      runtime_fact_consumer: __MODULE__.BravoControlRuntimeFactConsumer
    )
  end

  defp addresses(:alpha) do
    %{
      platform_supervisor: __MODULE__.AlphaPlatformSupervisor,
      event_bus: __MODULE__.AlphaEventBus,
      projections_supervisor: __MODULE__.AlphaProjectionsSupervisor,
      dashboards_supervisor: __MODULE__.AlphaDashboardsSupervisor,
      ingress_writer: __MODULE__.AlphaIngressWriter,
      record_writer: __MODULE__.AlphaRecordWriter,
      current_store: __MODULE__.AlphaCurrentStore,
      current_child_id: {__MODULE__, :alpha_current_store},
      current_table: :cadence_root_lifecycle_alpha_current,
      history_store: __MODULE__.AlphaHistoryStore,
      history_child_id: {__MODULE__, :alpha_history_store},
      history_table: :cadence_root_lifecycle_alpha_history,
      history_config_table: :cadence_root_lifecycle_alpha_history_config,
      profiler: __MODULE__.AlphaProfiler,
      runtime_health: __MODULE__.AlphaRuntimeHealth,
      runtime_health_route: {__MODULE__, :alpha_runtime_health},
      dashboard_cache: __MODULE__.AlphaDashboardCache,
      source_circuit_breaker: __MODULE__.AlphaSourceCircuitBreaker,
      dashboard_fact_consumer: __MODULE__.AlphaDashboardFactConsumer,
      projections_runtime_consumer: __MODULE__.AlphaProjectionsRuntimeConsumer,
      projections_telemetry_consumer: __MODULE__.AlphaProjectionsTelemetryConsumer,
      projections_domain_consumer: __MODULE__.AlphaProjectionsDomainConsumer
    }
  end

  defp addresses(:bravo) do
    %{
      platform_supervisor: __MODULE__.BravoPlatformSupervisor,
      event_bus: __MODULE__.BravoEventBus,
      projections_supervisor: __MODULE__.BravoProjectionsSupervisor,
      dashboards_supervisor: __MODULE__.BravoDashboardsSupervisor,
      ingress_writer: __MODULE__.BravoIngressWriter,
      record_writer: __MODULE__.BravoRecordWriter,
      current_store: __MODULE__.BravoCurrentStore,
      current_child_id: {__MODULE__, :bravo_current_store},
      current_table: :cadence_root_lifecycle_bravo_current,
      history_store: __MODULE__.BravoHistoryStore,
      history_child_id: {__MODULE__, :bravo_history_store},
      history_table: :cadence_root_lifecycle_bravo_history,
      history_config_table: :cadence_root_lifecycle_bravo_history_config,
      profiler: __MODULE__.BravoProfiler,
      runtime_health: __MODULE__.BravoRuntimeHealth,
      runtime_health_route: {__MODULE__, :bravo_runtime_health},
      dashboard_cache: __MODULE__.BravoDashboardCache,
      source_circuit_breaker: __MODULE__.BravoSourceCircuitBreaker,
      dashboard_fact_consumer: __MODULE__.BravoDashboardFactConsumer,
      projections_runtime_consumer: __MODULE__.BravoProjectionsRuntimeConsumer,
      projections_telemetry_consumer: __MODULE__.BravoProjectionsTelemetryConsumer,
      projections_domain_consumer: __MODULE__.BravoProjectionsDomainConsumer
    }
  end

  defp telemetry(composition),
    do: DataComposition.plugin_policy(composition.mission_runtime, TelemetryPlugin)
end
