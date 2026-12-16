# planes:home telemetry
# Builds its persistence policy from the telemetry stores (Cadence.TestSupport.TelemetryPersistencePolicies).
defmodule Cadence.MissionRuntime.Engine.IngressPersistenceProjectorTest do
  use Cadence.UnitCase, async: false

  alias Cadence.ControllableRuntimePersistence
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Engine.{IngressPersistenceProjector, ProcessedIngressBatch}
  alias Cadence.MissionRuntime.Ingress.Profiler
  alias Cadence.TestSupport.TelemetryPersistencePolicies

  test "notify_when_below replies immediately when projector queue is below threshold" do
    name = :"ingress_persistence_projector_test_#{System.unique_integer([:positive])}"
    start_projector!(name)

    ref = make_ref()

    assert :ok = IngressPersistenceProjector.notify_when_below(name, 1, self(), ref)

    assert_receive {:ingress_persistence_capacity_available, projector_pid, ^ref, 0}, 100
    assert is_pid(projector_pid)
  end

  test "notify_when_below stores waiters when projector queue is above threshold" do
    name = :"ingress_persistence_projector_test_#{System.unique_integer([:positive])}"
    pid = start_projector!(name)

    :sys.replace_state(pid, &%{&1 | queue_depth: 10})

    ref = make_ref()

    assert :ok = IngressPersistenceProjector.notify_when_below(name, 5, self(), ref)
    refute_receive {:ingress_persistence_capacity_available, ^pid, ^ref, _queue_depth}, 50

    assert {:ok, snapshot} = IngressPersistenceProjector.snapshot(name)
    assert snapshot.capacity_waiter_count == 1
  end

  test "cancel_notify_when_below removes a stored waiter" do
    name = :"ingress_persistence_projector_test_#{System.unique_integer([:positive])}"
    pid = start_projector!(name)
    :sys.replace_state(pid, &%{&1 | queue_depth: 10})

    ref = make_ref()

    assert :ok = IngressPersistenceProjector.notify_when_below(name, 5, self(), ref)
    assert {:ok, waiting_snapshot} = IngressPersistenceProjector.snapshot(name)
    assert waiting_snapshot.capacity_waiter_count == 1

    assert :ok = IngressPersistenceProjector.cancel_notify_when_below(name, ref)

    assert {:ok, canceled_snapshot} = IngressPersistenceProjector.snapshot(name)
    assert canceled_snapshot.capacity_waiter_count == 0
  end

  test "projector notifies waiters when an empty queue pass releases capacity" do
    name = :"ingress_persistence_projector_test_#{System.unique_integer([:positive])}"
    pid = start_projector!(name)
    :sys.replace_state(pid, &%{&1 | queue_depth: 10})

    ref = make_ref()

    assert :ok = IngressPersistenceProjector.notify_when_below(name, 5, self(), ref)

    send(pid, :process_queue)

    assert_receive {:ingress_persistence_capacity_available, ^pid, ^ref, 0}, 100
    assert {:ok, snapshot} = IngressPersistenceProjector.snapshot(name)
    assert snapshot.capacity_waiter_count == 0
  end

  test "quiesce waits for in-flight persistence and rejects later batches" do
    start_supervised!({ControllableRuntimePersistence, owner: self()})

    name = :"ingress_persistence_projector_test_#{System.unique_integer([:positive])}"

    projector =
      start_projector!(name, persistence_module: ControllableRuntimePersistence)

    raw_evidence =
      RawEvidence.new(%{
        mission_id: "mission-ingress-projector",
        source_ref: "test/projector-quiescence",
        raw: <<1, 2, 3>>
      })

    batch =
      ProcessedIngressBatch.new(%{
        mission_id: "mission-ingress-projector",
        realized_contact_id: "contact-ingress-projector",
        path_id: "path-ingress-projector",
        provider_binding_id: "provider-ingress-projector",
        processing_results: [%{raw_evidence: raw_evidence}]
      })

    assert :ok = IngressPersistenceProjector.enqueue(name, batch)

    assert_receive {:runtime_persistence_started, ^projector, release_ref, [_], _},
                   500

    quiesce_task = Task.async(fn -> IngressPersistenceProjector.quiesce(name) end)
    assert Task.yield(quiesce_task, 0) == nil

    send(projector, {:release_runtime_persistence, release_ref})

    assert {:ok,
            %{
              status: :quiesced,
              persisted_count: 1,
              queue_depth: 0
            }} = Task.await(quiesce_task)

    assert [{[_], _}] = ControllableRuntimePersistence.calls()

    assert :ok = IngressPersistenceProjector.enqueue(name, batch)

    assert {:ok,
            %{
              lifecycle_status: :quiesced,
              enqueued_count: 1,
              persisted_count: 1,
              queue_depth: 0
            }} = IngressPersistenceProjector.snapshot(name)
  end

  test "records persistence measurements in the explicitly selected profiler" do
    start_supervised!({ControllableRuntimePersistence, owner: self()})

    policies = TelemetryPersistencePolicies.postgres()
    profiler_name = __MODULE__.SelectedProfiler
    mission_id = "mission-explicit-projector-profiler"

    start_supervised!(%{
      id: {Profiler, :selected},
      start:
        {Profiler, :start_link,
         [
           [
             name: profiler_name,
             ingress_archive_policy: policies.ingress_archive,
             record_archive_policy: policies.record_archive
           ]
         ]}
    })

    projector =
      start_projector!(nil,
        mission_id: mission_id,
        persistence_module: ControllableRuntimePersistence,
        profiler: profiler_name
      )

    raw_evidence =
      RawEvidence.new(%{
        mission_id: mission_id,
        source_ref: "test/projector-profiler",
        raw: <<1, 2, 3>>
      })

    batch =
      ProcessedIngressBatch.new(%{
        mission_id: raw_evidence.mission_id,
        realized_contact_id: "contact-ingress-projector",
        path_id: "path-ingress-projector",
        provider_binding_id: "provider-ingress-projector",
        processing_results: [%{raw_evidence: raw_evidence}]
      })

    assert :ok = IngressPersistenceProjector.enqueue(projector, batch)

    assert_receive {:runtime_persistence_started, ^projector, release_ref, [_], _}, 500
    send(projector, {:release_runtime_persistence, release_ref})

    assert {:ok, %{persisted_count: 1}} = IngressPersistenceProjector.quiesce(projector)

    assert Profiler.snapshot(profiler_name, raw_evidence.mission_id).stages.persistence.count == 1
  end

  # 11-14 00:39:09.829Z: a pool timeout raised inside persistence was classed "unknown".
  @tag capture_log: true
  test "a crash in persistence is classed by its exception and the batch is retried" do
    start_supervised!({ControllableRuntimePersistence, owner: self()})
    handler = "projector-error-class-#{System.unique_integer([:positive])}"
    test_pid = self()

    :ok =
      :telemetry.attach(
        handler,
        [:cadence, :runtime, :ingress_persistence_projector, :persist_result],
        fn _event, _measurements, metadata, _config ->
          send(test_pid, {:persist_result, metadata})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    projector =
      start_projector!(nil, persistence_module: ControllableRuntimePersistence, retry_delay_ms: 1)

    raw_evidence =
      RawEvidence.new(%{mission_id: "mission-ingress-projector", source_ref: "t", raw: <<1>>})

    batch =
      ProcessedIngressBatch.new(%{
        mission_id: raw_evidence.mission_id,
        realized_contact_id: "contact-ingress-projector",
        path_id: "path-ingress-projector",
        provider_binding_id: "provider-ingress-projector",
        processing_results: [%{raw_evidence: raw_evidence}]
      })

    assert :ok = IngressPersistenceProjector.enqueue(projector, batch)

    assert_receive {:runtime_persistence_started, ^projector, first_ref, [_], _}, 500
    timeout = DBConnection.ConnectionError.exception("connection is closed")
    send(projector, {:raise_runtime_persistence, first_ref, timeout})

    assert_receive {:persist_result,
                    %{outcome: :error, error_type: "DBConnection.ConnectionError"}},
                   500

    # Requeued at the head and retried: nothing is dropped.
    assert_receive {:runtime_persistence_started, ^projector, retry_ref, [_], _}, 500
    send(projector, {:release_runtime_persistence, retry_ref})
    assert_receive {:persist_result, %{outcome: :ok}}, 500

    assert {:ok, %{persisted_count: 1}} = IngressPersistenceProjector.quiesce(projector)
  end

  describe "stopping (#270)" do
    # A runtime stops through its supervisor (:shutdown, 5_000). Before #270 the projector didn't
    # trap exits, so :shutdown killed it at once, in the middle of a write; under the test sandbox
    # that took down the shared connection (the 39LEY OwnershipError).
    test "a stop lets an in-flight persist finish within the declared shutdown" do
      start_supervised!({ControllableRuntimePersistence, owner: self()})

      spec =
        IngressPersistenceProjector.child_spec(
          projector_opts(nil, persistence_module: ControllableRuntimePersistence)
        )

      supervisor =
        start_supervised!(%{
          id: :projector_supervisor,
          start: {Supervisor, :start_link, [[spec], [strategy: :one_for_one]]},
          type: :supervisor
        })

      [{_id, projector, :worker, _modules}] = Supervisor.which_children(supervisor)

      assert :ok = IngressPersistenceProjector.enqueue(projector, quiescence_batch())
      assert_receive {:runtime_persistence_started, ^projector, release_ref, [_], _}, 500

      monitor = Process.monitor(projector)
      stopping = Task.async(fn -> Supervisor.terminate_child(supervisor, spec.id) end)

      refute_receive {:DOWN, ^monitor, :process, ^projector, _reason}, 200
      assert Task.yield(stopping, 0) == nil

      send(projector, {:release_runtime_persistence, release_ref})

      assert_receive {:DOWN, ^monitor, :process, ^projector, :shutdown}, 1_000
      assert :ok = Task.await(stopping)
      assert [{[_], _}] = ControllableRuntimePersistence.calls()
    end

    test "trapping exits doesn't swallow a linked process's crash" do
      projector = start_projector!(nil)
      monitor = Process.monitor(projector)
      linked = spawn(fn -> receive(do: (:crash -> exit(:boom))) end)

      :sys.replace_state(projector, fn state ->
        Process.link(linked)
        state
      end)

      send(linked, :crash)
      assert_receive {:DOWN, ^monitor, :process, ^projector, :boom}, 1_000
    end
  end

  defp quiescence_batch do
    raw_evidence =
      RawEvidence.new(%{
        mission_id: "mission-ingress-projector",
        source_ref: "test/projector-stop",
        raw: <<1, 2, 3>>
      })

    ProcessedIngressBatch.new(%{
      mission_id: "mission-ingress-projector",
      realized_contact_id: "contact-ingress-projector",
      path_id: "path-ingress-projector",
      provider_binding_id: "provider-ingress-projector",
      processing_results: [%{raw_evidence: raw_evidence}]
    })
  end

  defp start_projector!(name, opts \\ []) do
    start_supervised!({IngressPersistenceProjector, projector_opts(name, opts)})
  end

  defp projector_opts(name, opts) do
    policies = TelemetryPersistencePolicies.postgres()

    Keyword.merge(
      [
        name: name,
        mission_id: "mission-ingress-projector",
        realized_contact_id: "contact-ingress-projector",
        path_id: "path-ingress-projector",
        provider_binding_id: "provider-ingress-projector",
        profiler: :disabled,
        persistence_policy: policies.persistence
      ],
      opts
    )
  end
end
