defmodule Cadence.Runtime.RelayLivenessTest do
  @moduledoc """
  #1190: a relay's hand-off to an origin craft's partition that can't take it costs the relay's
  stream a bounded delay, not an outage. Each attempt has a timeout and a deadline that travels with
  the request; failed attempts are retried with backoff inside a window; then that craft's packets
  in the evidence are refused (`relay_origin_unavailable`: counted, an anomaly) and the relay's
  own and the other crafts' packets proceed and are acknowledged. A refusal opens a breaker: the
  evidences that follow make one attempt instead of the whole window. The raw evidence is intact,
  so the refused packets can be replayed once the partition is healthy.
  """
  use Cadence.RuntimeCase, async: false

  import Ecto.Query

  alias Cadence.Ingress.RawEvidence
  alias Cadence.RelayMissionFixture, as: Mission

  alias Cadence.Runtime.{
    MissionCoordinator,
    PartitionKey,
    PartitionOwner,
    Persistence,
    ProcessNamespace
  }

  alias Cadence.Alarms.EpisodeRow
  alias Cadence.Runtime.RelayHandoff
  alias Cadence.Runtime.RelayHandoff.Breaker
  alias CCSDS.Core.SDUOctets
  alias CCSDS.SDLP.TM.Segmentation

  @frame_size 10
  @stream "relay-liveness-stream"

  setup do
    previous = Application.get_env(:cadence, :relay_handoff)

    Application.put_env(:cadence, :relay_handoff,
      attempt_timeout_ms: 150,
      window_ms: 500,
      backoff_initial_ms: 50,
      backoff_max_ms: 100,
      cooldown_ms: 700
    )

    on_exit(fn -> Application.put_env(:cadence, :relay_handoff, previous) end)
    Mission.setup!()
  end

  test "a hung origin partition: its packets are refused, the relay's own proceed", c do
    {r_frame, a_frame} = {frames(50, 1, 11), frames(50, 2, 21)}

    # Start A's partition, then hang it.
    assert [_] = ingest!(evidence(c, a_frame, 0)).relayed_results
    {:ok, a_owner} = PartitionOwner.lookup(c.mission.mission_id, key(c))
    before = semantic(c)
    :ok = :sys.suspend(a_owner)

    {result, ms} = timed(fn -> ingest!(evidence(c, r_frame <> a_frame, 20)) end)

    # R's own packet was processed (and acknowledged); A's were refused, not handed over.
    assert [%{spacecraft_id: relay_id}] = result.packet_records
    assert relay_id == c.relay.spacecraft_id
    assert result.relayed_results == []
    assert result.relayed_packet_records == []

    assert [%{anomaly_kind: :relay_origin_unavailable, spacecraft_id: origin, metadata: meta}] =
             Enum.filter(
               result.protocol_anomalies,
               &(&1.anomaly_kind == :relay_origin_unavailable)
             )

    assert origin == c.origin.spacecraft_id
    assert meta.packets == 1
    assert meta.window_ms == 500

    # Bounded: about the window (plus an attempt), never forever.
    assert ms < 2_500

    # The refusal is persisted (the anomaly feed), once however often the evidence is retried.
    assert anomalies(c) == 1
    :ok = Persistence.persist_semantic_processing_results([result])
    assert anomalies(c) == 1

    # The partition comes back: the late requests it held are expired and apply nothing.
    :ok = :sys.resume(a_owner)
    _ = :sys.get_state(a_owner)
    assert semantic(c) == before
  end

  test "an endpoint given up on gets one attempt, not the whole window, until it recovers", c do
    namespace = ProcessNamespace.default()
    frame = frames(50, 1, 21)
    ev = evidence(c, frame, 0)

    {:ok, relay_result} =
      MissionCoordinator.process_telemetry_ingress(
        namespace,
        c.mission.mission_id,
        ev
      )

    [packet] = relay_result.relayed_packet_records
    # An origin with no partition: every attempt fails at once.
    gone = "spacecraft_runtime:gone"
    with_gone = %{relay_result | relayed_packet_records: [%{packet | source_endpoint_ref: gone}]}

    assert {:ok, first} = RelayHandoff.run(namespace, ev, with_gone)
    assert [%{metadata: %{attempts: attempts}}] = unavailable(first)
    assert attempts > 1
    assert Breaker.open?(namespace, c.mission.mission_id, gone, now_ms())

    # While it is open: one attempt, refused at once.
    assert {:ok, second} = RelayHandoff.run(namespace, ev, with_gone)
    assert [%{metadata: %{attempts: 1}}] = unavailable(second)

    # After the cooldown it is tried for the whole window again.
    Process.sleep(750)
    refute Breaker.open?(namespace, c.mission.mission_id, gone, now_ms())
    assert {:ok, third} = RelayHandoff.run(namespace, ev, with_gone)
    assert [%{metadata: %{attempts: attempts}}] = unavailable(third)
    assert attempts > 1

    # A healthy partition succeeds, and closes it.
    assert {:ok, %{relayed_results: [_handed]}} = RelayHandoff.run(namespace, ev, relay_result)

    refute Breaker.open?(
             namespace,
             c.mission.mission_id,
             hd(relay_result.relayed_packet_records).source_endpoint_ref,
             now_ms()
           )
  end

  test "a refused evidence can be replayed once the partition is healthy", c do
    namespace = ProcessNamespace.default()
    a_frame = frames(50, 1, 21)
    ev = evidence(c, a_frame, 0)

    {:ok, relay_result} =
      MissionCoordinator.process_telemetry_ingress(
        namespace,
        c.mission.mission_id,
        ev
      )

    [packet] = relay_result.relayed_packet_records

    # A's partition is started by an earlier, unrelated stream's frame, then hangs.
    assert [_] = ingest!(evidence(c, frames(0, 9, 21), 0, "another-stream")).relayed_results
    {:ok, a_owner} = PartitionOwner.lookup(c.mission.mission_id, key(c))
    before_semantic = semantic(c)
    :ok = :sys.suspend(a_owner)

    assert {:ok, refused} = RelayHandoff.run(namespace, ev, relay_result)
    assert refused.relayed_results == []
    assert [_] = unavailable(refused)
    assert semantic(c) == before_semantic

    :ok = :sys.resume(a_owner)
    _ = :sys.get_state(a_owner)

    # The raw evidence is intact: handing the same packets over again applies them, once.
    Process.sleep(750)

    assert {:ok, %{relayed_results: [handed]} = healthy} =
             RelayHandoff.run(namespace, ev, relay_result)

    assert Enum.any?(
             handed.semantic_result.monitoring_results,
             &match?(%{transition: %{to: :critical}}, &1)
           )

    assert packet.spacecraft_id == c.origin.spacecraft_id
    :ok = Persistence.persist_semantic_processing_results([healthy])

    assert [%{state: "active"}] =
             Repo.all(from(e in EpisodeRow, where: e.mission_id == ^c.mission.mission_id))
  end

  # --- helpers ---------------------------------------------------------------------------------

  defp unavailable(result),
    do: Enum.filter(result.protocol_anomalies, &(&1.anomaly_kind == :relay_origin_unavailable))

  defp anomalies(c) do
    Repo.one(
      from(a in "protocol_anomalies",
        where:
          a.mission_id == ^c.mission.mission_id and a.anomaly_kind == "relay_origin_unavailable",
        select: count(a.anomaly_id)
      )
    )
  end

  defp semantic(c) do
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key(c))
    state = :sys.get_state(owner).semantic_state
    own? = fn {{_m, sc}, _id} -> sc == c.origin.spacecraft_id end

    state.latest
    |> Enum.filter(fn {k, _} -> own?.(k) end)
    |> Map.new(fn {k, u} -> {k, {u.update_id, u.value}} end)
  end

  defp key(c),
    do: %PartitionKey{affinity: :source_endpoint, value: c.origin_endpoint.source_endpoint_id}

  defp timed(fun) do
    started = now_ms()
    result = fun.()
    {result, now_ms() - started}
  end

  defp now_ms, do: System.monotonic_time(:millisecond)

  defp ingest!(evidence) do
    {:ok, result} = Cadence.process_telemetry_ingress(evidence)
    :ok = Persistence.persist_semantic_processing_results([result])
    result
  end

  defp evidence(c, bytes, offset, stream \\ @stream) do
    RawEvidence.new(%{
      mission_id: c.mission.mission_id,
      source_endpoint_ref: c.endpoint.source_endpoint_id,
      spacecraft_id: c.relay.spacecraft_id,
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

  defp frames(mode, sequence, scid) do
    packet = <<0::3, 0::1, 0::1, 42::11, 3::2, sequence::14, 1::16, mode::8, 0::8>>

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
