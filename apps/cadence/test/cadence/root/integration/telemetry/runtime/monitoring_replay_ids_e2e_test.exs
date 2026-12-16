# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.MissionRuntime.Engine.MonitoringReplayIdsE2ETest do
  @moduledoc """
  DECISIONS #99, the end-to-end test (lead 11-17: required before #99's restart). A live mission
  runtime with a catalog limit takes journal-positioned TM frames; the limit fires and the alarm
  episode and event are written with replay-safe ids. Then the crash window #99 exists for: the
  effects were written but the partition's semantic state didn't survive. The partition owner is
  killed and recovers from the store (state from before the input), and the journal replays the
  same bytes, once as the same evidence and once re-cut mid-frame (another batching). Each replay
  re-derives the same transition and finds the same ids: no new rows, no MM_REPLAY_ID_CONFLICT.
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  import Ecto.Query
  import ExUnit.CaptureLog

  alias Cadence.CompositionFixtures
  alias Cadence.Fleet.ActivationExecution, as: ControlActivations
  alias Cadence.Fleet.ActivationPolicy
  alias Cadence.Fleet.Activations
  alias Cadence.Fleet.Applications.TelemetryDecomFixtures, as: Fixtures
  alias Cadence.Fleet.Configuration
  alias Cadence.Fleet.MissionControl.MissionRuntime, as: ControlMissionRuntime
  alias Cadence.Fleet.ProcessNamespace, as: ControlProcessNamespace
  alias Cadence.Fleet.ScidRoutes.Reconciler, as: ScidRoutesReconciler
  alias Cadence.Fleet.Spacecraft.Contracts.ConfigurationInput
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Fleet.SpacecraftConfiguration.Review
  alias Cadence.Fleet.SpacecraftDrafts
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Engine
  alias Cadence.Platform.Missions
  alias Cadence.Platform.ReplayId
  alias Cadence.Telemetry.Alarms.{EpisodeEventRow, EpisodeRow}

  alias Cadence.MissionRuntime.ProcessNamespace

  alias Cadence.MissionRuntime.Engine.Contracts.PartitionKey
  alias Cadence.Telemetry.Storage.Runtime.OutputSink, as: TelemetrySink

  alias Cadence.MissionRuntime.Engine.{
    MissionAdmission,
    MissionCoordinator,
    MissionRuntime,
    MonitoringPlanCache,
    PartitionOwner,
    Persistence
  }

  alias CCSDS.Core.SDUOctets
  alias CCSDS.SDLP.TM.Segmentation

  # HEALTH.mode and HEALTH.aux carry catalog limits; 50 is past red_high.
  @limited_yaml """
  packets:
    - name: HEALTH
      apid: 42
      items:
        - name: mode
          data_type: uint
          bit_offset: 0
          bit_size: 8
          limits:
            yellow_high: 5
            red_high: 20
        - name: aux
          data_type: uint
          bit_offset: 8
          bit_size: 8
          limits:
            yellow_high: 5
            red_high: 20
  commands: []
  """

  @frame_size 10
  @stream "e2e-replay-stream"

  setup do
    org = "org-replay-e2e-#{System.unique_integer([:positive])}"
    mid = "mission-replay-e2e-#{System.unique_integer([:positive])}"
    {craft, revision, endpoint} = Fixtures.setup_imported_mission!(org, mid)
    {:ok, mission} = Missions.fetch_mission(org, mid)
    scope = Fixtures.user_scope(org, "operator")
    policy = ActivationPolicy.load(org, mid)

    {:ok, _} =
      ActivationPolicy.save(scope, mid, policy.token, %{
        "value" => %{"approval_requirement" => "direct"}
      })

    c = %{org: org, mission: mission, scope: scope, craft: craft, endpoint: endpoint}
    configure(c, revision.catalog_revision_id)

    limited =
      Fixtures.persist_imported_revision!(org, mid, revision_label: "Limits", yaml: @limited_yaml)

    profile = profile!(c, revision.catalog_revision_id)

    apply!(c, [
      update(
        "spacecraft_profile",
        profile,
        "composition_id",
        pin!(c, limited.catalog_revision_id)
      )
    ])

    readmit!(c)

    on_exit(fn -> Engine.stop_mission(mid) end)
    c
  end

  test "a replay after the crash window, as one batch or re-cut, finds the same alarm ids", c do
    raise_frames = frames(mode: 50, aux: 0, sequence: 1)
    clear_frames = frames(mode: 0, aux: 0, sequence: 2)
    clear_at = byte_size(raise_frames)

    log =
      capture_log(fn ->
        # The limit fires, then a later frame clears it: one episode, raised and cleared.
        assert transition?(ingest!(evidence(c, raise_frames, 0)), :critical)
        assert transition?(ingest!(evidence(c, clear_frames, clear_at)), :normal)
        first = effect_ids(c)

        assert [_episode] = first.episodes
        assert length(first.events) == 2
        assert Enum.all?(first.episodes ++ first.events, &match?({:ok, _}, ReplayId.parse(&1)))

        # The crash window, then the journal replays the first frame. Monitoring re-derives the
        # raise, and with no active episode the writer would OPEN a second one (what an Ids.new id
        # did before #99); the episode's id is already stored, so it is a replay and skipped.
        crash_window!(c)
        assert transition?(ingest!(evidence(c, raise_frames, 0)), :critical)
        assert effect_ids(c) == first
        assert [%{state: "cleared"}] = episodes(c)

        # The same replay, re-cut mid-frame: two evidences, the second starting inside a frame.
        crash_window!(c)
        cut = div(@frame_size, 2) + 1
        <<head::binary-size(^cut), tail::binary>> = raise_frames
        refute transition?(ingest!(evidence(c, head, 0)), :critical)
        assert transition?(ingest!(evidence(c, tail, cut)), :critical)
        assert effect_ids(c) == first
        assert [%{state: "cleared"}] = episodes(c)
      end)

    refute log =~ "MM_REPLAY_ID_CONFLICT"
  end

  # #1078 E1b-1: the partition checks each frame's SCID against its endpoint's craft's, with no pass
  # metadata naming it, and counts what it refuses.
  test "a frame whose SCID is not its endpoint's craft's is refused and counted", c do
    {:ok, _} = SpacecraftStore.update_spacecraft(c.org, %{c.craft | scid: 11})
    pushed!(c, 11)
    handler = {__MODULE__, make_ref()}
    parent = self()

    :telemetry.attach(
      handler,
      [:cadence, :protocol, :scid_check, :refused],
      fn _event, measurements, metadata, _ ->
        send(parent, {:refused, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    own = frames(mode: 50, aux: 0, sequence: 1)
    foreign = frames(mode: 50, aux: 0, sequence: 2, scid: 7)

    assert transition?(ingest!(evidence(c, own, 0)), :critical)
    refute_received {:refused, _, _}

    refused = ingest!(evidence(c, foreign, byte_size(own)))
    refute transition?(refused, :critical)
    assert [] = refused.packet_records

    assert_received {:refused, %{frames: frames_refused},
                     %{reason: :scid_mismatch, scid: 7, expected_scid: 11}}

    assert frames_refused > 0
  end

  # SP2: control pushes a generation's routes before it applies the generation, so the partition
  # that starts at the first batch checks that batch (it never starts with routes that check
  # nothing, as it would if it waited for the next push). The edit is made with no announcement
  # (inside a transaction), so nothing but the generation's own push can have carried it.
  test "the first partition of a generation starts with its routes", c do
    {:ok, _} =
      Repo.transaction(fn ->
        {:ok, craft} = SpacecraftStore.update_spacecraft(c.org, %{c.craft | scid: 11})
        craft
      end)

    readmit!(c)

    admission = MissionRuntime.admission_name(ProcessNamespace.default(), c.mission.mission_id)
    key = PartitionKey.new(%{affinity: :source_endpoint, value: c.endpoint.source_endpoint_id})

    assert {:error, :partition_not_running} =
             PartitionOwner.lookup(c.mission.mission_id, key)

    assert MissionAdmission.scid_routes(admission, c.endpoint.source_endpoint_id).own_scid == 11

    foreign = frames(mode: 50, aux: 0, sequence: 1, scid: 7)
    refused = ingest!(evidence(c, foreign, 0))
    assert [] = refused.packet_records
    refute transition?(refused, :critical)
  end

  # A craft's SCID is edited through the spacecraft API, with no activation: the partition's routes
  # are read again after a refusal, so the next batch decodes instead of every frame being refused
  # until a restart.
  test "a SCID fixed with no activation decodes on the next batch after the refresh", c do
    # The craft is registered with the wrong SCID: its (correct) frames are refused.
    {:ok, wrong} = SpacecraftStore.update_spacecraft(c.org, %{c.craft | scid: 7})
    pushed!(c, 7)
    first = frames(mode: 50, aux: 0, sequence: 1)
    refused = ingest!(evidence(c, first, 0))
    refute transition?(refused, :critical)
    assert [] = refused.packet_records

    # The SCID is corrected: no activation, no restart.
    {:ok, _fixed} = SpacecraftStore.update_spacecraft(c.org, %{wrong | scid: 11})
    pushed!(c, 11)
    second = frames(mode: 50, aux: 0, sequence: 2)

    assert transition?(ingest!(evidence(c, second, byte_size(first))), :critical)
  end

  # #161/#162: a sample's id comes from its packet (the journal position), not from the evidence
  # that carried it, so a replay cut into other batches re-derives the same sample ids, and the
  # monitoring evaluation and transition ids built over them: nothing is written twice.
  test "a re-cut replay re-derives the same sample ids, and no evaluation or transition twice",
       c do
    raise_frames = frames(mode: 50, aux: 0, sequence: 1)

    log =
      capture_log(fn ->
        first = ingest!(evidence(c, raise_frames, 0))
        assert transition?(first, :critical)
        rows = monitoring_rows(c)
        assert [_transition] = rows.transitions
        assert [_evaluation] = rows.evaluations

        crash_window!(c)
        cut = div(@frame_size, 2) + 1
        <<head::binary-size(^cut), tail::binary>> = raise_frames
        refute transition?(ingest!(evidence(c, head, 0)), :critical)
        replay = ingest!(evidence(c, tail, cut))
        assert transition?(replay, :critical)

        assert update_ids(replay) == update_ids(first)
        assert monitoring_rows(c) == rows
      end)

    refute log =~ "MM_REPLAY_ID_CONFLICT"
  end

  # #692: the reply names the partition whose snapshot gates the journal's durable ack, and a
  # stopping partition writes that snapshot, with the offset its stream is processed through.
  # #451 T1: a running partition holds its monitoring plan in the node's cache, not a decode of its
  # own, and the plan goes when the partition does.
  test "a partition holds its activation's plans in the node cache until it stops", c do
    key = %PartitionKey{affinity: :source_endpoint, value: c.endpoint.source_endpoint_id}
    cache = MonitoringPlanCache.name(ProcessNamespace.default())

    ingest!(evidence(c, frames(mode: 50, aux: 0, sequence: 1), 0))
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key)

    assert :sys.get_state(owner).plan_index.table != nil
    assert MonitoringPlanCache.loaded(cache) >= 1
    before = MonitoringPlanCache.loaded(cache)

    :ok = PartitionOwner.stop(owner)
    # The cache learns of the exit through its monitor: a call after it sees the release.
    assert MonitoringPlanCache.loaded(cache) == before - 1
  end

  test "a stopping partition snapshots its semantic state and the stream offset", c do
    bytes = frames(mode: 50, aux: 0, sequence: 1)
    key = %PartitionKey{affinity: :source_endpoint, value: c.endpoint.source_endpoint_id}

    result = ingest!(evidence(c, bytes, 0))
    assert result.semantic_snapshot_partition == PartitionKey.identifier(key)

    snapshots = fn ->
      Repo.all(
        from(s in "semantic_runtime_snapshots",
          prefix: "mission_runtime",
          where: s.mission_id == ^c.mission.mission_id,
          select: s.resume
        )
      )
    end

    # The stop flushes it; the cadence (60 s, or 2 s idle on a 1 s tick) has not run yet.
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key)
    :ok = PartitionOwner.stop(owner)

    assert [%{@stream => offset}] = snapshots.()
    assert offset == byte_size(bytes)
  end

  # #692, the crash test for the snapshot design: a partition is killed mid-window, between two
  # snapshots. It recovers from the snapshot, the journal replays from the snapshot's offset (and,
  # to be sure, also from before it), and the state ends identical to the uninterrupted partition's,
  # with no new effect rows.
  test "a partition killed between snapshots recovers from the snapshot and the journal replay",
       c do
    raise_frames = frames(mode: 50, aux: 0, sequence: 1)
    clear_frames = frames(mode: 0, aux: 0, sequence: 2)
    clear_at = byte_size(raise_frames)
    # The journal's replay hands over the same evidence (its id derives from stream and offsets).
    raise_evidence = evidence(c, raise_frames, 0)
    clear_evidence = evidence(c, clear_frames, clear_at)

    log =
      capture_log(fn ->
        assert transition?(ingest!(raise_evidence), :critical)
        snapshot_now!(c)

        # After the snapshot, never snapshotted: the clear, and the effects it wrote.
        assert transition?(ingest!(clear_evidence), :normal)
        uninterrupted = semantic_state(c)
        effects = effect_ids(c)
        assert [%{resume: %{@stream => ^clear_at}}] = snapshot_rows(c)
        assert [_episode] = effects.episodes

        kill_partition!(c)

        # The recovered owner holds what the snapshot did: the raise, not the clear.
        recovered = semantic_state(c)
        refute recovered == uninterrupted
        assert recovered.sequence < uninterrupted.sequence

        # The journal replays from the snapshot's offset: the clear, again.
        assert transition?(ingest!(clear_evidence), :normal)
        assert semantic_state(c) == uninterrupted
        assert effect_ids(c) == effects

        # The journal replaying frames the snapshot already holds changes nothing: the state is
        # not applied to twice, and the same effects are found.
        ingest!(raise_evidence)
        assert semantic_state(c) == uninterrupted
        assert effect_ids(c) == effects
        assert [%{state: "cleared"}] = episodes(c)
      end)

    refute log =~ "MM_REPLAY_ID_CONFLICT"
  end

  # Journal off (DECISIONS #95): there is no journal to replay, and no per-batch log. A crash loses
  # the semantic memory since the last snapshot, at most 60 s of it; recovery is the snapshot. This
  # pins what is lost (latest values, algorithm memory, monitoring since the snapshot) and what is
  # not (the alarm episode, which is a projection written with the batch).
  test "with no journal to replay, a crash loses the semantic memory since the last snapshot",
       c do
    raise_frames = frames(mode: 50, aux: 0, sequence: 1)

    capture_log(fn ->
      assert transition?(ingest!(evidence(c, raise_frames, 0)), :critical)
      before = semantic_state(c)
      assert map_size(before.latest) > 0
      assert snapshot_rows(c) == []
      assert [%{state: "active"}] = episodes(c)

      kill_partition!(c)

      lost = semantic_state(c)
      assert lost.latest == %{}
      assert lost.algorithm_state == %{}
      assert lost.sequence == 0
      # The projected alarm survives; the monitoring prior is re-seeded from it.
      assert [%{state: "active"}] = episodes(c)
      assert Enum.all?(Map.values(lost.monitoring_state), &(&1.effective_state != :normal))
    end)
  end

  # #831: after a node restart the ETS current-value store is empty until each spacecraft's next
  # frame. A starting owner seeds it from QuestDB's latest values for its source endpoint, before
  # any new frame, each with its own (old) time. (The test runtime records into Postgres and has no
  # QuestDB, so the owner is started by hand under an ETS store with a QuestDB answer injected.)
  test "a starting owner seeds the ETS store from the history store before any new frame", c do
    alias Cadence.Telemetry.Storage.{CurrentValueStore, HistoryStore}
    alias Cadence.Telemetry.Storage.CurrentValueStore.ETS
    alias Cadence.Telemetry.Storage.Storage.QuestDB.ObservationReader

    mission = c.mission.mission_id
    endpoint = c.endpoint.source_endpoint_id
    key = %PartitionKey{affinity: :source_endpoint, value: endpoint}
    old = ~U[2026-11-20 10:00:00Z]

    columns = ObservationReader.select_columns()

    row = fn point, value ->
      values = %{
        "sample_id" => "q-#{point}",
        "mission_id" => mission,
        "spacecraft_id" => c.craft.spacecraft_id,
        "point_id" => point,
        "point_name" => point,
        "packet_definition_id" => "pd",
        "packet_definition_version" => 1,
        "packet_id" => "pk",
        "evidence_id" => "ev",
        "value_kind" => "double",
        "value_double" => value,
        "quality_state" => "good",
        "generation_time" => DateTime.to_iso8601(old),
        "receipt_time" => DateTime.to_iso8601(old),
        "realm" => "flight",
        "data_source_id" => "managed_questdb_primary",
        "binding_id" => "default_flight_telemetry",
        "source_endpoint_id" => endpoint,
        "validity_state" => "canonical"
      }

      Enum.map(columns, &Map.get(values, &1))
    end

    exec = fn _sql, _opts ->
      {:ok,
       %{
         "columns" => Enum.map(columns, &%{"name" => &1}),
         "dataset" => [
           row.("HEALTH.mode", 50.0),
           row.("HEALTH.aux", 7.0),
           row.("HEALTH.other", 1.0)
         ]
       }}
    end

    cache = CurrentValueStore.policy(module: ETS)
    start_supervised!(CurrentValueStore.child_spec(cache))
    assert CurrentValueStore.latest_values_for_mission(cache, mission, []) == []

    {:ok, spec} = MissionCoordinator.active_spec(mission)
    configured = Persistence.configured_policy()

    sinks =
      Enum.map(configured.sinks, fn
        {TelemetrySink, storage} ->
          {TelemetrySink, %{storage | current_value_store_policy: cache}}

        other ->
          other
      end)

    policy = %{configured | sinks: sinks}

    capture_log(fn ->
      {:ok, owner} =
        PartitionOwner.start_link(
          mission_id: mission,
          partition_key: key,
          active_activation: spec,
          binding_set: spec.binding_set,
          persistence_policy: policy,
          register?: false,
          partition_started: [
            history_store_policy: %{
              backend: HistoryStore.QuestDB,
              backend_opts: [exec_fun: exec]
            },
            spread_ms: 0,
            notify: self()
          ]
        )

      on_exit(fn -> if Process.alive?(owner), do: Process.exit(owner, :kill) end)

      # Before any frame: every point the endpoint wrote is back, as old as it is.
      assert_receive {:current_values_seeded, {:ok, 3}}, 2_000

      values =
        Map.new(
          CurrentValueStore.latest_values_for_mission(cache, mission, []),
          &{&1.point_id, &1}
        )

      assert %{engineering_value: 50.0, receipt_time: at} = values["HEALTH.mode"]
      assert DateTime.compare(at, old) == :eq
      assert %{engineering_value: 7.0} = values["HEALTH.aux"]
      # A point no semantic plan evaluates is seeded too.
      assert %{engineering_value: 1.0} = values["HEALTH.other"]
    end)
  end

  # #443: a model or configuration change that leaves the monitored parameters alone gives the
  # partition a new runtime basis, and the partition keeps what it remembered about them: its
  # latest values and the alarm's monitoring state, not just the alarm seeded back from the table.
  test "a new runtime basis keeps the state of what the change did not touch", c do
    id = {__MODULE__, self()}

    :telemetry.attach(
      id,
      [:cadence, :runtime, :partition, :state_carried],
      fn _, measurements, _, pid -> send(pid, {:carried, measurements}) end,
      self()
    )

    on_exit(fn -> :telemetry.detach(id) end)

    {:ok, before_spec} = MissionCoordinator.active_spec(c.mission.mission_id)

    assert transition?(ingest!(evidence(c, frames(mode: 50, aux: 0, sequence: 1), 0)), :critical)
    snapshot_now!(c)
    before = semantic_state(c)
    assert map_size(before.latest) > 0
    assert map_size(before.monitoring_state) > 0

    apply!(c, [update("spacecraft", c.craft.spacecraft_id, "commanding_enabled", false)])
    after_spec = readmit!(c)
    refute after_spec.runtime_basis_sha256 == before_spec.runtime_basis_sha256

    assert_receive {:carried, %{kept: kept, dropped: 0}}, 5_000
    assert kept > 0

    carried = semantic_state(c)
    assert carried.latest == before.latest
    assert carried.monitoring_state == before.monitoring_state
    assert carried.fingerprints == before.fingerprints
    assert [%{resume: %{@stream => _offset}}] = snapshot_rows(c)
  end

  # A snapshot when the cadence would not take one yet (60 s, or 2 s idle): the tick says due.
  defp snapshot_now!(c) do
    key = %PartitionKey{affinity: :source_endpoint, value: c.endpoint.source_endpoint_id}
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key)

    :sys.replace_state(owner, fn state ->
      %{
        state
        | semantic_snapshot_config: Keyword.put(state.semantic_snapshot_config, :idle_ms, 0)
      }
    end)

    send(owner, :semantic_snapshot_tick)
    _ = :sys.get_state(owner)
    assert [_snapshot] = snapshot_rows(c)
  end

  defp snapshot_rows(c) do
    Repo.all(
      from(s in "semantic_runtime_snapshots",
        prefix: "mission_runtime",
        where: s.mission_id == ^c.mission.mission_id,
        select: %{resume: s.resume}
      )
    )
  end

  defp semantic_state(c) do
    key = %PartitionKey{affinity: :source_endpoint, value: c.endpoint.source_endpoint_id}
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key)
    :sys.get_state(owner).semantic_state
  end

  # api-ops' wedge (review 11-17). A partition that starts EMPTY (its checkpoint missing, or a
  # basis change) is seeded from the latest alarm states, which hold only NON-normal states and
  # can be later than the frame the journal replays. F1 raises mode and aux; F2 clears aux. After
  # an empty start the seed has mode critical and aux normal (the default), so replaying F1
  # re-derives only aux's raise. Numbered by transition, aux would take mode's index 0 and trip
  # MM_REPLAY_ID_CONFLICT on every retry (a wedged partition); numbered by evaluation, aux keeps
  # its own index and finds its stored episode.
  test "a replay that re-derives only some of a frame's transitions keeps each effect's id", c do
    f1 = frames(mode: 50, aux: 50, sequence: 1)
    f2 = frames(mode: 50, aux: 0, sequence: 2)

    log =
      capture_log(fn ->
        assert transition?(ingest!(evidence(c, f1, 0)), :critical)
        assert transition?(ingest!(evidence(c, f2, byte_size(f1))), :normal)
        first = effect_ids(c)
        assert length(first.episodes) == 2 and length(first.events) == 3

        # Empty start: the semantic runtime rows gone, the latest alarm states (the seed) kept.
        drop_semantic_rows!(c)
        kill_partition!(c)

        replay = ingest!(evidence(c, f1, 0))
        assert [%{update_id: aux_update}] = transitions(replay)
        assert point(replay, aux_update) == "HEALTH.aux"
        assert effect_ids(c) == first
      end)

    refute log =~ "MM_REPLAY_ID_CONFLICT"
  end

  @semantic_tables [
    "mission_runtime.semantic_runtime_heads",
    "mission_runtime.semantic_runtime_snapshots"
  ]

  defp drop_semantic_rows!(c) do
    for table <- Enum.reverse(@semantic_tables) do
      Repo.query!("DELETE FROM #{table} WHERE mission_id = $1", [c.mission.mission_id])
    end
  end

  defp transitions(%{semantic_result: %{monitoring_results: results}}),
    do: Enum.filter(results, & &1.transition)

  defp update_ids(%{semantic_result: %{parameter_updates: updates}}),
    do: updates |> Enum.map(& &1.update_id) |> Enum.sort()

  defp monitoring_rows(c) do
    mission = c.mission.mission_id

    ids = fn table, column ->
      Repo.all(
        from(row in table,
          prefix: "telemetry",
          where: row.mission_id == ^mission,
          select: field(row, ^column)
        )
      )
      |> Enum.sort()
    end

    %{
      evaluations: ids.("semantic_monitoring_evaluations", :evaluation_id),
      transitions: ids.("semantic_alarm_transitions", :transition_id)
    }
  end

  defp point(result, update_id) do
    Enum.find_value(result.semantic_result.parameter_updates, fn update ->
      update.update_id == update_id && update.qualified_name |> String.split("/") |> List.last()
    end)
    |> then(&("HEALTH." <> &1))
  end

  # The window #99 covers: the alarm effects were written, the partition's monitoring state wasn't
  # kept. Drop the partition's semantic runtime rows and the latest alarm state (MonitoringSeed
  # restores monitoring from it at recovery), then kill the owner: it recovers from before the
  # input, so the replay re-derives the same transition and the writer meets the stored ids.
  defp crash_window!(c) do
    drop_semantic_rows!(c)

    Repo.delete_all(
      from(row in "semantic_latest_alarm_states",
        prefix: "telemetry",
        where: row.mission_id == ^c.mission.mission_id
      )
    )

    kill_partition!(c)
  end

  defp kill_partition!(c) do
    key = %PartitionKey{affinity: :source_endpoint, value: c.endpoint.source_endpoint_id}
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key)
    Process.exit(owner, :kill)

    assert_eventually(fn ->
      match?({:ok, pid} when pid != owner, PartitionOwner.lookup(c.mission.mission_id, key))
    end)
  end

  # The partition processes; the persistence projector then writes the results. The test makes
  # the projector's own call (journal-owned evidence: semantic outputs only), synchronously.
  defp ingest!(evidence) do
    {:ok, result} = Cadence.IngressTestSupport.process_telemetry_ingress(evidence)
    :ok = Persistence.persist_semantic_processing_results([result])
    result
  end

  defp transition?(%{semantic_result: %{monitoring_results: results}}, to),
    do: Enum.any?(results, &match?(%{transition: %{to: ^to}}, &1))

  defp transition?(_result, _to), do: false

  defp episodes(c),
    do: Repo.all(from(e in EpisodeRow, where: e.mission_id == ^c.mission.mission_id))

  defp effect_ids(c) do
    mission = c.mission.mission_id

    %{
      episodes:
        Repo.all(from(e in EpisodeRow, where: e.mission_id == ^mission, select: e.episode_id))
        |> Enum.sort(),
      events:
        Repo.all(from(e in EpisodeEventRow, where: e.mission_id == ^mission, select: e.event_id))
        |> Enum.sort()
    }
  end

  defp evidence(c, bytes, offset) do
    RawEvidence.new(%{
      mission_id: c.mission.mission_id,
      source_endpoint_ref: c.endpoint.source_endpoint_id,
      spacecraft_id: c.craft.spacecraft_id,
      protocol_family: :tm,
      receipt_time: ~U[2026-11-17 01:00:00.000000Z],
      receipt_times: records(offset, byte_size(bytes)),
      raw: bytes,
      metadata: %{
        "journal_stream_id" => @stream,
        "journal_start_offset" => offset,
        "journal_end_offset" => offset + byte_size(bytes),
        frame_size: @frame_size,
        ocf_length: 0
      }
    })
  end

  # The journal's records (socket reads): 2 bytes each, received 1 ms apart. A batch is whole
  # records (every offset used here is even), so each byte has the same record, and time, however
  # the replay batches them.
  defp records(offset, size) do
    for start <- offset..(offset + size - 1)//2,
        do: {start, DateTime.add(~U[2026-11-17 01:00:00.000000Z], start, :millisecond)}
  end

  defp frames(opts) do
    mode = Keyword.fetch!(opts, :mode)
    aux = Keyword.fetch!(opts, :aux)
    sequence = Keyword.fetch!(opts, :sequence)
    scid = Keyword.get(opts, :scid, 11)

    packet = <<0::3, 0::1, 0::1, 42::11, 3::2, sequence::14, 1::16, mode::8, aux::8>>

    sdu = %SDUOctets{
      profile: :tm,
      scid: scid,
      vcid: 2,
      map_id: nil,
      direction: :downlink,
      sdu_kind_hint: :space_packet,
      octets: packet,
      quality: :good,
      source_frames: [],
      timestamp: nil,
      meta: %{}
    }

    {:ok, state} = Segmentation.init([])

    {:ok, encoded, _state} =
      Segmentation.segment_encode(sdu, %{frame_size: @frame_size, ocf_length: 0}, state, [])

    IO.iodata_to_binary(encoded)
  end

  defp readmit!(c) do
    reconciler = ControlMissionRuntime.reconciler_name(c.mission.mission_id)
    old = GenServer.whereis(reconciler)
    Process.exit(old, :kill)

    assert_eventually(fn ->
      pid = GenServer.whereis(reconciler)

      pid not in [nil, old] and
        match?(
          %{applied_generation: g, last_error: nil} when is_integer(g),
          GenServer.call(pid, :snapshot)
        )
    end)

    {:ok, spec} = MissionCoordinator.active_spec(c.mission.mission_id)
    spec
  end

  # A craft's SCID edit reaches the partitions as a push of control's SCID routes (the edit is
  # announced, and the reconciler pushes it after a short coalescing delay).
  defp pushed!(c, scid) do
    assert_eventually(fn ->
      c.mission.mission_id
      |> then(&ScidRoutesReconciler.snapshot(ControlProcessNamespace.default(), &1))
      |> Map.fetch!(:routes)
      |> Map.values()
      |> Enum.any?(&(&1.own_scid == scid))
    end)
  end

  defp assert_eventually(fun, attempts \\ 100)
  defp assert_eventually(_fun, 0), do: flunk("condition was not satisfied in time")

  defp assert_eventually(fun, attempts) do
    if fun.() do
      :ok
    else
      Process.sleep(50)
      assert_eventually(fun, attempts - 1)
    end
  end

  defp profile!(c, catalog) do
    id = "profile-replay-e2e-#{System.unique_integer([:positive])}"

    apply!(c, [
      %{
        kind: "spacecraft_profile",
        action: :create,
        entity_id: id,
        document: %{
          "display_name" => "Replay e2e profile",
          "downlink_protocol" => "tm",
          "uplink_protocol" => "tc",
          "composition_id" => pin!(c, catalog),
          "frame_parameters" => %{"frame_size" => @frame_size, "ocf_length" => 0}
        }
      }
    ])

    apply!(c, [
      %{
        kind: "spacecraft",
        action: :update,
        entity_id: c.craft.spacecraft_id,
        changes: [
          %{path: "spacecraft_type_id", value: id},
          %{path: "spacecraft_type_version", value: 1}
        ]
      }
    ])

    id
  end

  # D3 (#544): a profile pins its catalog's composition; Cadence derives the catalog revision.
  defp pin!(c, catalog), do: CompositionFixtures.pin!(c.org, c.mission.mission_id, catalog)

  defp update(kind, id, path, value),
    do: %{kind: kind, action: :update, entity_id: id, changes: [%{path: path, value: value}]}

  defp apply!(c, ops) do
    {:ok, staged} = Configuration.stage(c.scope, c.mission.mission_id, %{summary: "E2E"}, ops)

    {:ok, %{state: :applied}} =
      Configuration.submit(c.scope, c.mission.mission_id, staged.change_set_id, %{
        reason: "Replay ids end-to-end test",
        expected_version: staged.version,
        acknowledged_holds: true
      })
  end

  defp configure(c, catalog) do
    # DECISIONS #109: the switches live on the spacecraft row, written as a change set would; a
    # saved configuration takes them from there. Left off, the generation binds no packet.
    :ok =
      Fixtures.change_set_switches!(c.org, c.mission.mission_id, c.craft.spacecraft_id, %{
        "telemetry_enabled" => true,
        "commanding_enabled" => true
      })

    current = SpacecraftDrafts.snapshot(c.mission, c.craft)

    document =
      Map.merge(ConfigurationInput.empty(), %{
        "catalog_revision_id" => catalog,
        "handled_apids" => [42]
      })

    {:ok, _} =
      SpacecraftDrafts.save(
        c.scope,
        c.mission.mission_id,
        c.craft.spacecraft_id,
        current.token,
        document
      )

    token = SpacecraftDrafts.snapshot(c.mission, c.craft).token

    {:ok, request} =
      Review.request_many(c.scope, c.mission.mission_id, %{c.craft.spacecraft_id => token})

    {:ok, approved} = Activations.fetch_approved(request.activation_request_id)
    {:ok, %{status: :succeeded}} = ControlActivations.execute(approved)
  end
end
