# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.MissionRuntime.Engine.RelayLivenessTest do
  @moduledoc """
  #1190: a relay's hand-off to an origin craft's partition that can't take it costs the relay's
  stream a bounded delay, not an outage. Each attempt has a timeout and a deadline that travels with
  the request; failed attempts are retried with backoff inside a window; then that craft's packets
  in the evidence are refused (`relay_origin_unavailable`: counted, an anomaly) and the relay's
  own and the other crafts' packets proceed and are acknowledged. A refusal opens a breaker: the
  evidences that follow make one attempt instead of the whole window. The raw evidence is intact,
  so the refused packets can be replayed once the partition is healthy.
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  import Ecto.Query

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.RelayMissionFixture, as: Mission

  alias Cadence.MissionRuntime.Engine.Contracts.PartitionKey
  alias Cadence.MissionRuntime.Engine.{MissionCoordinator, PartitionOwner, Persistence}
  alias Cadence.MissionRuntime.ProcessNamespace

  alias Cadence.MissionRuntime.Engine.RelayHandoff
  alias Cadence.MissionRuntime.Engine.RelayHandoff.Breaker
  alias Cadence.Telemetry.Alarms.EpisodeRow
  alias CCSDS.Core.SDUOctets
  alias CCSDS.SDLP.TM.Segmentation

  @frame_size 10
  @stream "relay-liveness-stream"

  setup do
    previous = Application.get_env(:cadence_mission_runtime, :relay_handoff)

    Application.put_env(:cadence_mission_runtime, :relay_handoff,
      attempt_timeout_ms: 150,
      window_ms: 500,
      backoff_initial_ms: 50,
      backoff_max_ms: 100,
      cooldown_ms: 700
    )

    on_exit(fn -> Application.put_env(:cadence_mission_runtime, :relay_handoff, previous) end)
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

  # The standard breaker: closed -> (window fails) -> open: NO attempt at all -> (cooldown) ->
  # half-open: exactly one probe -> closed on success, open again on failure.
  test "an open breaker makes no attempt; after the cooldown exactly one probe", c do
    namespace = ProcessNamespace.default()
    {ev, relay_result} = relayed_evidence(c)
    [packet] = relay_result.relayed_packet_records
    # An origin with no partition: every attempt fails at once.
    gone = "spacecraft_runtime:gone"
    with_gone = %{relay_result | relayed_packet_records: [%{packet | source_endpoint_ref: gone}]}
    watch_attempts()

    # Closed: the whole window.
    assert {:ok, first} = RelayHandoff.run(namespace, ev, with_gone)
    assert [%{metadata: %{attempts: attempts, cause: cause}}] = unavailable(first)
    assert attempts > 1

    # What identical failures share: the reason's name, never a pid or a timeout (#1211 groups on it).
    assert is_binary(cause) and cause =~ ~r/^[a-z_]+$/
    assert attempts_seen() == attempts
    assert Breaker.open?(namespace, c.mission.mission_id, gone, now_ms())

    # Open: no attempt at all, however many evidences come.
    for _evidence <- 1..3 do
      assert {:ok, refused} = RelayHandoff.run(namespace, ev, with_gone)

      assert [%{metadata: %{attempts: 0, reason: "circuit_open", cause: "circuit_open"}}] =
               unavailable(refused)

      assert refused.relayed_results == []
    end

    assert attempts_seen() == 0

    # Half-open: the first evidence after the cooldown is the one probe, with one attempt.
    Process.sleep(750)
    assert {:ok, probed} = RelayHandoff.run(namespace, ev, with_gone)
    assert [%{metadata: %{attempts: 1}}] = unavailable(probed)
    assert attempts_seen() == 1

    # The probe failed: open again, no attempt.
    assert {:ok, refused} = RelayHandoff.run(namespace, ev, with_gone)
    assert [%{metadata: %{attempts: 0}}] = unavailable(refused)
    assert attempts_seen() == 0

    # After another cooldown a healthy hand-off is the probe, succeeds, and closes the breaker.
    Process.sleep(750)
    healthy = hd(relay_result.relayed_packet_records).source_endpoint_ref
    assert {:ok, %{relayed_results: [_handed]}} = RelayHandoff.run(namespace, ev, relay_result)
    assert attempts_seen() == 1
    assert Breaker.acquire(namespace, c.mission.mission_id, healthy, now_ms(), 1_000) == :proceed
  end

  test "half-open lets exactly one evidence probe; the others refuse while it is in flight", c do
    namespace = ProcessNamespace.default()
    {ev, relay_result} = relayed_evidence(c)

    # A's partition is started, then hangs: the probe can't finish within its attempt.
    assert [_] = ingest!(evidence(c, frames(0, 9, 21), 0, "another-stream")).relayed_results
    {:ok, a_owner} = PartitionOwner.lookup(c.mission.mission_id, key(c))
    :ok = :sys.suspend(a_owner)
    watch_attempts()

    assert {:ok, opened} = RelayHandoff.run(namespace, ev, relay_result)
    assert [_] = unavailable(opened)
    _ = attempts_seen()

    Process.sleep(750)

    # Two evidences at once after the cooldown.
    outcomes =
      [1, 2]
      |> Enum.map(fn _ -> Task.async(fn -> RelayHandoff.run(namespace, ev, relay_result) end) end)
      |> Enum.map(&Task.await(&1, 10_000))
      |> Enum.map(fn {:ok, result} -> hd(unavailable(result)).metadata end)

    assert outcomes |> Enum.map(& &1.attempts) |> Enum.sort() == [0, 1]
    assert attempts_seen() == 1

    :ok = :sys.resume(a_owner)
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

    # The breaker is half-open, so this hand-off is one attempt, and the 150 ms attempt timeout
    # the suite sets to make hung partitions fail fast is too tight for a healthy partition's
    # first pass on a loaded machine: a late answer reads as a refusal (BUG-ORCH-1).
    settings = Application.fetch_env!(:cadence_mission_runtime, :relay_handoff)

    Application.put_env(
      :cadence_mission_runtime,
      :relay_handoff,
      Keyword.put(settings, :attempt_timeout_ms, 5_000)
    )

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

  defp relayed_evidence(c) do
    ev = evidence(c, frames(50, 1, 21), 0)

    {:ok, relay_result} =
      MissionCoordinator.process_telemetry_ingress(
        ProcessNamespace.default(),
        c.mission.mission_id,
        ev
      )

    {ev, relay_result}
  end

  # Every call to an origin partition is a telemetry event: the number of attempts a hung origin
  # costs.
  defp watch_attempts do
    parent = self()
    handler = {__MODULE__, make_ref()}

    :telemetry.attach(
      handler,
      [:cadence, :protocol, :relay, :attempt],
      fn _event, _measurements, metadata, _ -> send(parent, {:attempt, metadata}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
  end

  defp attempts_seen(count \\ 0) do
    receive do
      {:attempt, _metadata} -> attempts_seen(count + 1)
    after
      50 -> count
    end
  end

  defp unavailable(result),
    do: Enum.filter(result.protocol_anomalies, &(&1.anomaly_kind == :relay_origin_unavailable))

  defp anomalies(c) do
    Repo.one(
      from(a in "protocol_anomalies",
        prefix: "mission_runtime",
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
    {:ok, result} = Cadence.IngressTestSupport.process_telemetry_ingress(evidence)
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
