# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.MissionRuntime.Engine.RelayHandoffE2ETest do
  @moduledoc """
  #1078 P5 slice E1b-2, end to end. A relay endpoint (craft R, SCID 11) declares craft A (SCID 21)
  in `relay.origin_spacecraft_ids`. A's TM frames arrive on R's endpoint, in R's journal stream.
  R's partition decodes them; A's own partition (its managed source endpoint) processes the
  packets: A's revision, plans and limit, with the relayed origin descriptor. Then the crash window
  of DECISIONS #99, for the relayed path: A's effects were written but its semantic state didn't
  survive, and R's journal replays the same bytes (as one batch, and re-cut mid-frame): the
  replay-safe ids are the relay stream's journal positions, so every id is the one written before.
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  import Ecto.Query
  import Cadence.RelayMissionFixture, only: [assert_eventually: 1]
  import ExUnit.CaptureLog

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Protocol.Contracts.Origin
  alias Cadence.Platform.{ReplayId, ScopedReadUpdates}
  alias Cadence.Telemetry.Alarms.{EpisodeEventRow, EpisodeRow}

  alias Cadence.MissionRuntime.ProcessNamespace

  alias Cadence.MissionRuntime.Engine.Contracts.PartitionKey

  alias Cadence.MissionRuntime.Engine.{
    MissionCoordinator,
    PartitionOwner,
    Persistence,
    RelayHandoff
  }

  alias CCSDS.Core.SDUOctets
  alias CCSDS.SDLP.TM.Segmentation

  @frame_size 10
  @stream "relay-e2e-stream"
  @stream2 "relay-e2e-stream-2"
  @relay_scid 11
  @origin_scid 21
  @semantic_tables [
    "mission_runtime.semantic_runtime_heads",
    "mission_runtime.semantic_runtime_snapshots"
  ]

  setup do
    Cadence.RelayMissionFixture.setup!()
  end

  test "a relay's frame for another craft is processed by that craft's partition", c do
    result = ingest!(evidence(c, frames(mode: 50, aux: 0, sequence: 1), 0))

    # The relay's own partition kept nothing of A's: its packets are A's, handed off.
    assert result.packet_records == []
    assert [relayed] = result.relayed_results

    # A's partition applied A's limit.
    assert transition?(relayed, :critical)
    assert Enum.all?(relayed.outputs, &(&1.spacecraft_id == c.origin.spacecraft_id))

    [packet] = relayed.packet_records
    assert packet.source_endpoint_ref == c.origin_endpoint.source_endpoint_id
    assert packet.spacecraft_id == c.origin.spacecraft_id

    assert %{
             v: 1,
             kind: :relayed,
             scid: @origin_scid,
             relay: %{
               via_source_endpoint_id: relay_endpoint,
               via_scid: @relay_scid
             },
             source_endpoint_id: relay_endpoint
           } = Origin.from_packet(packet)

    assert relay_endpoint == c.endpoint.source_endpoint_id
    assert [%{state: "active"}] = episodes(c)
  end

  test "the relay's own frames still go to the relay's partition", c do
    result = ingest!(evidence(c, frames(mode: 1, aux: 0, sequence: 1, scid: @relay_scid), 0))

    assert [%{spacecraft_id: relay_id}] = result.packet_records
    assert relay_id == c.relay.spacecraft_id
    assert Map.get(result, :relayed_results, []) == []
  end

  test "a replay after the crash window, as one batch or re-cut, finds the same ids", c do
    raise_frames = frames(mode: 50, aux: 0, sequence: 1)
    clear_frames = frames(mode: 0, aux: 0, sequence: 2)
    clear_at = byte_size(raise_frames)

    log =
      capture_log(fn ->
        assert [r1] = ingest!(evidence(c, raise_frames, 0)).relayed_results
        assert transition?(r1, :critical)
        assert [r2] = ingest!(evidence(c, clear_frames, clear_at)).relayed_results
        assert transition?(r2, :normal)
        first = effect_ids(c)

        assert [_episode] = first.episodes
        assert length(first.events) == 2
        assert Enum.all?(first.episodes ++ first.events, &match?({:ok, _}, ReplayId.parse(&1)))

        # The crash window: A's effects were written, its semantic state wasn't. R's journal replays
        # the first frame; A re-derives the raise and finds the ids it already wrote.
        crash_window!(c)
        assert [again] = ingest!(evidence(c, raise_frames, 0)).relayed_results
        assert transition?(again, :critical)
        assert effect_ids(c) == first
        assert [%{state: "cleared"}] = episodes(c)

        # The same replay, re-cut mid-frame: two evidences, the second starting inside a frame.
        crash_window!(c)
        cut = div(@frame_size, 2) + 1
        <<head::binary-size(^cut), tail::binary>> = raise_frames
        assert Map.get(ingest!(evidence(c, head, 0)), :relayed_results, []) == []
        assert [recut] = ingest!(evidence(c, tail, cut)).relayed_results
        assert transition?(recut, :critical)
        assert effect_ids(c) == first
        assert [%{state: "cleared"}] = episodes(c)
      end)

    refute log =~ "MM_REPLAY_ID_CONFLICT"
  end

  # The gate for the shared stream: A's recovery makes the relay's journal consumer re-read the
  # stream from its durable resume point into R's LIVE partition. R already applied its own
  # frames, and must not apply them again; A, recovered from nothing, applies its own, once.
  test "A's recovery rewinds the relay's stream: R's state is unchanged, A's applied once", c do
    r_frame = frames(mode: 50, aux: 0, sequence: 1, scid: @relay_scid)
    a_frame = frames(mode: 50, aux: 0, sequence: 2)
    a_at = byte_size(r_frame)

    log =
      capture_log(fn ->
        r_first = ingest!(evidence(c, r_frame, 0))
        assert transition?(r_first, :critical)
        assert [a_first] = ingest!(evidence(c, a_frame, a_at)).relayed_results
        assert transition?(a_first, :critical)
        first = effect_ids(c)
        r_state = semantic_state(c, :relay)
        a_state = semantic_state(c, :origin)

        # A recovers from nothing (its effects were written, its state was not); R is untouched.
        crash_window!(c, :origin)

        # The consumer restarts and re-reads the stream from the start into R, then A's frames.
        r_again = ingest!(evidence(c, r_frame, 0))

        # R's own frame was applied before: R's semantic state is not touched again.
        assert r_again.semantic_result.parameter_updates == []
        assert r_again.semantic_result.monitoring_results == []
        assert [_one_packet] = r_again.packet_records
        assert semantic_state(c, :relay) == r_state

        # A's frame is handed to A again: A, recovered, applies it, once, with the same ids.
        assert [a_again] = ingest!(evidence(c, a_frame, a_at)).relayed_results
        assert transition?(a_again, :critical)
        assert effect_ids(c) == first
        assert semantic_state(c, :origin) == a_state
      end)

    refute log =~ "MM_REPLAY_ID_CONFLICT"
  end

  # The other direction: R crashes alone and its stream is read again (a new evidence id, so the
  # same-evidence retry cannot catch it). A, live, must not apply what it already applied.
  test "R's recovery rewinds the stream: A's state is unchanged, R's applied once", c do
    r_frame = frames(mode: 50, aux: 0, sequence: 1, scid: @relay_scid)
    a_frame = frames(mode: 50, aux: 0, sequence: 2)
    a_at = byte_size(r_frame)

    capture_log(fn ->
      assert transition?(ingest!(evidence(c, r_frame, 0)), :critical)
      assert [a_first] = ingest!(evidence(c, a_frame, a_at)).relayed_results
      assert transition?(a_first, :critical)
      first = effect_ids(c)
      a_state = semantic_state(c, :origin)

      # R recovers from nothing; A is live.
      crash_window!(c, :relay)

      # R re-reads its own frame (applied again: R recovered from nothing, and applies it once)...
      r_again = ingest!(evidence(c, r_frame, 0))
      assert transition?(r_again, :critical)

      # ...and A's, re-decoded and handed to the live A. The same range again is a retry of what A
      # has already done: it answers from that result and the stream is not marked again.
      assert [a_again] = ingest!(evidence(c, a_frame, a_at)).relayed_results
      assert a_again.semantic_result == a_first.semantic_result
      assert semantic_state(c, :origin) == a_state
      assert effect_ids(c) == first

      # The same bytes re-cut (another range) are a rewind: A already includes them, applies nothing.
      cut = div(@frame_size, 2) + 1
      <<head::binary-size(^cut), tail::binary>> = a_frame
      assert Map.get(ingest!(evidence(c, head, a_at)), :relayed_results, []) == []
      assert [recut] = ingest!(evidence(c, tail, a_at + cut)).relayed_results
      assert recut.semantic_result.parameter_updates == []
      assert recut.semantic_result.monitoring_results == []
      assert semantic_state(c, :origin) == a_state
      assert effect_ids(c) == first
    end)
  end

  # One craft through two relays: each stream has its own position, so A's frame on the second
  # relay's stream (starting at offset 0, below the first relay's) is new to A, not a rewind.
  test "a craft carried by two relays applies each stream's frames", c do
    first = frames(mode: 50, aux: 0, sequence: 1)
    second = frames(mode: 0, aux: 0, sequence: 2)

    assert [via_one] = ingest!(evidence(c, first, 0)).relayed_results
    assert transition?(via_one, :critical)
    before_second = semantic_state(c, :origin)

    assert [via_two] = ingest!(evidence(c, second, 0, :relay2)).relayed_results
    assert transition?(via_two, :normal)
    assert via_two.semantic_result.parameter_updates != []
    refute semantic_state(c, :origin) == before_second

    # And the origin of each is the relay it came through.
    [one] = via_one.packet_records
    [two] = via_two.packet_records
    assert Origin.from_packet(one).relay.via_source_endpoint_id == c.endpoint.source_endpoint_id
    assert Origin.from_packet(two).relay.via_source_endpoint_id == c.endpoint2.source_endpoint_id
  end

  # Some origins take the hand-off and another can't: A's packets are handed over and the other's
  # are refused (#1190), the evidence goes on, and the same evidence again applies nothing twice.
  test "a partial hand-off failure refuses the missing origin's packets and keeps A's", c do
    frame = frames(mode: 50, aux: 0, sequence: 1)
    evidence = evidence(c, frame, 0)

    {:ok, relay_result} =
      MissionCoordinator.process_telemetry_ingress(
        ProcessNamespace.default(),
        c.mission.mission_id,
        evidence
      )

    [packet] = relay_result.relayed_packet_records
    namespace = ProcessNamespace.default()

    # The groups go in endpoint order: A's succeeds, one with no partition is refused.
    missing = %{packet | source_endpoint_ref: "spacecraft_runtime:zzz-missing"}
    with_failure = %{relay_result | relayed_packet_records: [packet, missing]}

    assert {:ok, %{relayed_results: [handed]} = result} =
             RelayHandoff.run(namespace, evidence, with_failure)

    # A's packet was applied and handed over; the missing origin's were refused, the evidence
    # goes on (it is acknowledged), and the refusal is an anomaly.
    assert transition?(handed, :critical)
    assert [^packet] = result.relayed_packet_records

    assert [%{anomaly_kind: :relay_origin_unavailable, metadata: meta}] =
             Enum.filter(
               result.protocol_anomalies,
               &(&1.anomaly_kind == :relay_origin_unavailable)
             )

    assert meta.origin_endpoint_id == "spacecraft_runtime:zzz-missing"
    assert meta.attempts >= 1

    after_first_attempt = semantic_state(c, :origin)
    assert [_one] = Map.values(after_first_attempt.latest) |> Enum.filter(&match?({_, 50}, &1))
    assert episodes(c) == []

    ScopedReadUpdates.subscribe(:protocol_anomalies_changed, c.org, c.mission.mission_id)
    ScopedReadUpdates.subscribe(:attention_changed, c.org, c.mission.mission_id)

    :ok = Persistence.persist_semantic_processing_results([result])

    # After the commit, the console is told (#1211): the anomalies changed, and a relay refusal is
    # an attention item.
    assert_received {:protocol_anomalies_changed, _org, _mission}
    assert_received {:attention_changed, _org, _mission}

    # Written exactly once: one episode and its event, one alarm transition, one anomaly.
    assert [%{state: "active"}] = episodes(c)
    assert length(effect_ids(c).events) == 1
    assert row_count(c, "telemetry.semantic_alarm_transitions") == 1
    assert row_count(c, "mission_runtime.protocol_anomalies") == 1

    # The same evidence again: A answers with what it produced, the anomaly's id is the same, and
    # persisting adds nothing.
    assert {:ok, %{relayed_results: [retried]} = again} =
             RelayHandoff.run(namespace, evidence, with_failure)

    assert transition?(retried, :critical)
    assert semantic_state(c, :origin) == after_first_attempt
    :ok = Persistence.persist_semantic_processing_results([again])
    assert [%{state: "active"}] = episodes(c)
    assert row_count(c, "telemetry.semantic_alarm_transitions") == 1
    assert row_count(c, "mission_runtime.protocol_anomalies") == 1
  end

  defp row_count(c, table) do
    %{rows: [[count]]} =
      Repo.query!("SELECT count(*) FROM #{table} WHERE mission_id = $1", [c.mission.mission_id])

    count
  end

  test "a rewind gives the relay's partition a fresh decoder", c do
    frame = frames(mode: 1, aux: 0, sequence: 1, scid: @relay_scid)
    cut = div(@frame_size, 2)
    <<head::binary-size(^cut), _tail::binary>> = frame

    # R holds half a frame, then the stream is read again from the frame's start.
    refute Map.has_key?(ingest!(evidence(c, head, 0)), :relayed_results)
    again = ingest!(evidence(c, frame, 0))

    # Without a fresh decoder the held half would be prepended to the whole frame: garbage.
    assert [%{spacecraft_id: relay_id}] = again.packet_records
    assert relay_id == c.relay.spacecraft_id
    assert again.protocol_anomalies == []
  end

  test "the same evidence retried (a lost acknowledgement) is not applied twice", c do
    evidence = evidence(c, frames(mode: 50, aux: 0, sequence: 1), 0)

    first = ingest!(evidence)
    assert [%{outputs: outputs}] = first.relayed_results

    again = ingest!(evidence)
    assert [%{outputs: ^outputs}] = again.relayed_results
    assert length(episodes(c)) == 1
  end

  test "a relay's frame for an SCID outside its set is refused, never handed off", c do
    result = ingest!(evidence(c, frames(mode: 50, aux: 0, sequence: 1, scid: 99), 0))

    assert result.packet_records == []
    assert Map.get(result, :relayed_results, []) == []
    assert episodes(c) == []
  end

  # --- helpers --------------------------------------------------------------------------------

  defp ingest!(evidence) do
    {:ok, result} = Cadence.IngressTestSupport.process_telemetry_ingress(evidence)

    # The result persists with the results of the partitions its packets were handed to.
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

  # A's effects were written but its semantic state was lost: its snapshot rows go, and A's own
  # partition (not the relay's) is killed and recovers from nothing.
  defp crash_window!(c, which \\ :origin) do
    for table <- Enum.reverse(@semantic_tables) do
      Repo.query!("DELETE FROM #{table} WHERE mission_id = $1", [c.mission.mission_id])
    end

    Repo.delete_all(
      from(row in "semantic_latest_alarm_states",
        prefix: "telemetry",
        where: row.mission_id == ^c.mission.mission_id
      )
    )

    kill_partition!(c, which)
  end

  defp endpoint_of(c, :origin), do: c.origin_endpoint.source_endpoint_id
  defp endpoint_of(c, :relay), do: c.endpoint.source_endpoint_id
  defp endpoint_of(c, :relay2), do: c.endpoint2.source_endpoint_id

  defp key(c, which), do: %PartitionKey{affinity: :source_endpoint, value: endpoint_of(c, which)}

  defp kill_partition!(c, which) do
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key(c, which))
    Process.exit(owner, :kill)

    assert_eventually(fn ->
      match?(
        {:ok, pid} when pid != owner,
        PartitionOwner.lookup(c.mission.mission_id, key(c, which))
      )
    end)
  end

  # What a partition's semantic engine holds right now, the state a double application would
  # change: each monitoring rule's state and counters, and each parameter's latest value and update
  # id. (Not the update's metadata: it names the evidence that carried it, and a re-read stream
  # arrives as a new one.)
  defp semantic_state(c, which) do
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key(c, which))
    state = :sys.get_state(owner).semantic_state
    craft = craft_of(c, which)

    # The partition's own craft only: a fresh partition also seeds the other crafts' alarm states
    # from the store, which a recovery from nothing does not have.
    own = fn {{_mission, spacecraft}, _id} -> spacecraft == craft end

    %{
      monitoring:
        state.monitoring_state |> Enum.filter(fn {key, _} -> own.(key) end) |> Map.new(),
      latest:
        state.latest
        |> Enum.filter(fn {key, _} -> own.(key) end)
        |> Map.new(fn {key, update} -> {key, {update.update_id, update.value}} end)
    }
  end

  defp craft_of(c, :origin), do: c.origin.spacecraft_id
  defp craft_of(c, :relay), do: c.relay.spacecraft_id
  defp craft_of(c, :relay2), do: c.relay2.spacecraft_id

  # The evidence arrives on the relay's endpoint, in the relay's journal stream.
  defp evidence(c, bytes, offset, via \\ :relay) do
    {endpoint, craft, stream} =
      case via do
        :relay -> {c.endpoint, c.relay, @stream}
        :relay2 -> {c.endpoint2, c.relay2, @stream2}
      end

    RawEvidence.new(%{
      mission_id: c.mission.mission_id,
      source_endpoint_ref: endpoint.source_endpoint_id,
      spacecraft_id: craft.spacecraft_id,
      protocol_family: :tm,
      receipt_time: ~U[2026-11-17 01:00:00.000000Z],
      receipt_times: records(offset, byte_size(bytes)),
      raw: bytes,
      metadata: %{
        "journal_stream_id" => stream,
        "journal_start_offset" => offset,
        "journal_end_offset" => offset + byte_size(bytes),
        frame_size: @frame_size,
        ocf_length: 0
      }
    })
  end

  defp records(offset, size) do
    for start <- offset..(offset + size - 1)//2,
        do: {start, DateTime.add(~U[2026-11-17 01:00:00.000000Z], start, :millisecond)}
  end

  # One TM frame of A's by default (SCID 21), on the relay's endpoint.
  defp frames(opts) do
    mode = Keyword.fetch!(opts, :mode)
    aux = Keyword.fetch!(opts, :aux)
    sequence = Keyword.fetch!(opts, :sequence)
    scid = Keyword.get(opts, :scid, @origin_scid)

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
end
