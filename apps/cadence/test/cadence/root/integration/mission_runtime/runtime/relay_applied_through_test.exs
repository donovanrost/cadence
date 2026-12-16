# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.MissionRuntime.Engine.AppliedThroughTest do
  @moduledoc """
  A partition's semantic state includes every packet COMPLETED before the end of what it processed,
  not only what precedes the stream's resume offset (the start of the earliest incomplete frame or
  packet, where the decoder starts again). A replay that skipped only below the resume offset would
  apply the rest twice. Two shapes, each for a live rewind (the stream read again into a running
  partition) and for a recovery from a snapshot:

    * **a split packet**: a frame holds a whole packet and the start of another (one virtual
      channel), so the frame is both applied and the resume offset;
    * **multi-VC**: one virtual channel's packet is still partial while another's frames completed
      three packets, which lie after the resume offset.

  And the relayed case: the origin's partition takes the relay's `applied_through` in the hand-off.
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  import ExUnit.CaptureLog

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Engine.Contracts.PartitionKey
  alias Cadence.MissionRuntime.Engine.{PartitionOwner, Persistence}
  alias Cadence.RelayMissionFixture, as: Mission

  @frame_size 30
  @stream "applied-through-stream"
  @r_scid 11
  @a_scid 21

  setup do
    Mission.setup!(frame_size: @frame_size)
  end

  # --- single VC: a frame holding a whole packet and the start of another -----------------------

  test "split packet, live rewind: the whole packet in the frame is not applied again", c do
    f1 = f1(@r_scid)
    first = ingest!(evidence(c, f1, 0))
    assert transition?(first, :critical)
    assert first.incomplete.packet_octets > 0
    before = semantic_state(c, :relay)

    # Read again, re-cut: [0, 14) then [14, 30).
    assert_rewind_applies_nothing(c, f1, 0, before, [14])
  end

  test "split packet, recovery: the recovered partition does not apply it again", c do
    f1 = f1(@r_scid)
    assert transition?(ingest!(evidence(c, f1, 0)), :critical)
    snapshot_now!(c, :relay)
    before = semantic_state(c, :relay)

    kill_partition!(c, :relay)
    assert semantic_state(c, :relay) == before

    assert_rewind_applies_nothing(c, f1, 0, before, [14])
  end

  # --- several virtual channels: one partial while another completed three packets -------------

  test "multi-VC, live rewind: the other channel's completed packets are not applied again", c do
    stream = multi_vc(@r_scid)
    first = ingest!(evidence(c, stream, 0))
    assert transition?(first, :critical)
    assert first.incomplete.packet_octets > 0
    before = semantic_state(c, :relay)

    # Read again from the start, one frame at a time.
    assert_rewind_applies_nothing(c, stream, 0, before, [@frame_size])
  end

  test "multi-VC, recovery: the recovered partition does not apply them again", c do
    stream = multi_vc(@r_scid)
    assert transition?(ingest!(evidence(c, stream, 0)), :critical)
    snapshot_now!(c, :relay)
    before = semantic_state(c, :relay)

    kill_partition!(c, :relay)
    assert semantic_state(c, :relay) == before

    assert_rewind_applies_nothing(c, stream, 0, before, [@frame_size])
  end

  # --- the relayed case ------------------------------------------------------------------------

  test "split packet through a relay: the origin's partition takes the relay's applied_through",
       c do
    f1 = f1(@a_scid)
    assert [first] = ingest!(evidence(c, f1, 0)).relayed_results
    assert transition?(first, :critical)
    before = semantic_state(c, :origin)

    capture_log(fn ->
      # The relay re-decodes A's frame and hands it over again; A includes it already.
      relayed =
        c
        |> re_cut(f1, 0, [14])
        |> Enum.flat_map(fn evidence -> Map.get(ingest!(evidence), :relayed_results, []) end)

      assert [_one] = relayed

      for result <- relayed do
        assert result.semantic_result.parameter_updates == []
        assert result.semantic_result.monitoring_results == []
      end
    end)

    assert semantic_state(c, :origin) == before
  end

  # --- helpers ---------------------------------------------------------------------------------

  # Re-feeds `bytes` (which started at `offset`) cut at `cuts`: another range than the first time,
  # so a rewind, not a retry. Nothing may be applied: the state and every result's updates are what
  # they were.
  defp assert_rewind_applies_nothing(c, bytes, offset, before, cuts) do
    capture_log(fn ->
      for evidence <- re_cut(c, bytes, offset, cuts) do
        result = ingest!(evidence)
        assert result.semantic_result.parameter_updates == []
        assert result.semantic_result.monitoring_results == []
      end
    end)

    assert semantic_state(c, :relay) == before
  end

  defp re_cut(c, bytes, offset, cuts) do
    points = [0 | cuts] ++ [byte_size(bytes)]

    points
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [from, to] ->
      evidence(c, binary_part(bytes, from, to - from), offset + from)
    end)
  end

  # F1: a whole HEALTH packet (mode 50) and the first 16 bytes of an unbound 30-byte packet.
  defp f1(scid) do
    frame(scid, 2, 0, 0, health(1, 50) <> binary_part(unbound(1), 0, 16))
  end

  # VC2 holds the first 24 bytes of an unbound packet (partial); VC1 holds three whole packets
  # (mode 50, 0, 50), completed after the resume offset.
  defp multi_vc(scid) do
    frame(scid, 2, 0, 0, binary_part(unbound(1), 0, 24)) <>
      frame(scid, 1, 0, 1, health(2, 50) <> health(3, 0) <> health(4, 50))
  end

  defp frame(scid, vcid, vcfc, mcfc, data) when byte_size(data) == @frame_size - 6 do
    <<0::2, scid::10, vcid::3, 0::1, mcfc::8, vcfc::8, 0::1, 0::1, 0::1, 3::2, 0::11,
      data::binary>>
  end

  defp health(seq, mode), do: packet(42, seq, <<mode::8, 0::8>>)
  defp unbound(seq), do: packet(43, seq, :binary.copy(<<7>>, 24))

  defp packet(apid, seq, data),
    do: <<0::3, 0::1, 0::1, apid::11, 3::2, seq::14, byte_size(data) - 1::16, data::binary>>

  defp ingest!(evidence) do
    {:ok, result} = Cadence.IngressTestSupport.process_telemetry_ingress(evidence)
    :ok = Persistence.persist_semantic_processing_results([result])
    result
  end

  defp transition?(%{semantic_result: %{monitoring_results: results}}, to),
    do: Enum.any?(results, &match?(%{transition: %{to: ^to}}, &1))

  defp transition?(_result, _to), do: false

  defp evidence(c, bytes, offset) do
    RawEvidence.new(%{
      mission_id: c.mission.mission_id,
      source_endpoint_ref: c.endpoint.source_endpoint_id,
      spacecraft_id: c.relay.spacecraft_id,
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

  defp records(offset, size) do
    for start <- offset..(offset + size - 1)//2,
        do: {start, DateTime.add(~U[2026-11-17 01:00:00.000000Z], start, :millisecond)}
  end

  defp key(c, :relay),
    do: %PartitionKey{affinity: :source_endpoint, value: c.endpoint.source_endpoint_id}

  defp key(c, :origin),
    do: %PartitionKey{affinity: :source_endpoint, value: c.origin_endpoint.source_endpoint_id}

  defp snapshot_now!(c, which) do
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key(c, which))

    :sys.replace_state(owner, fn state ->
      %{
        state
        | semantic_snapshot_config: Keyword.put(state.semantic_snapshot_config, :idle_ms, 0)
      }
    end)

    send(owner, :semantic_snapshot_tick)
    _ = :sys.get_state(owner)
  end

  defp kill_partition!(c, which) do
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key(c, which))
    Process.exit(owner, :kill)

    Mission.assert_eventually(fn ->
      match?(
        {:ok, pid} when pid != owner,
        PartitionOwner.lookup(c.mission.mission_id, key(c, which))
      )
    end)
  end

  # Each partition's own craft's state: rule states and counters, latest values and update ids.
  defp semantic_state(c, which) do
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key(c, which))
    state = :sys.get_state(owner).semantic_state
    craft = if which == :origin, do: c.origin.spacecraft_id, else: c.relay.spacecraft_id
    own? = fn {{_mission, spacecraft}, _id} -> spacecraft == craft end

    %{
      monitoring: state.monitoring_state |> Enum.filter(fn {k, _} -> own?.(k) end) |> Map.new(),
      latest:
        state.latest
        |> Enum.filter(fn {k, _} -> own?.(k) end)
        |> Map.new(fn {k, update} -> {k, {update.update_id, update.value}} end)
    }
  end
end
