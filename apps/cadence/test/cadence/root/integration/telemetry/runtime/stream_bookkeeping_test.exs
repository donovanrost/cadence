# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.MissionRuntime.Engine.StreamBookkeepingTest do
  @moduledoc """
  #1078 P5 slice E1b-2: what a partition keeps per journal stream. A partition serves every stream
  of its endpoint, so (1) one stream's evidence must not make another's retry look like a rewind,
  and (2) a stream's entries (marks, retained results, resume and applied offsets, replay floor)
  are forgotten when its consumer settles, so a long-lived partition does not grow one entry per
  contact for good, and its snapshot does not carry them.
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  import Ecto.Query

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Engine.Contracts.PartitionKey
  alias Cadence.MissionRuntime.Engine.{PartitionOwner, Persistence, SemanticSnapshotNotifier}
  alias Cadence.RelayMissionFixture, as: Mission
  alias Cadence.Telemetry.Alarms.EpisodeRow
  alias CCSDS.Core.SDUOctets
  alias CCSDS.SDLP.TM.Segmentation

  @frame_size 10

  setup do
    if Process.whereis(:cadence_semantic_snapshots) == nil,
      do: start_supervised!(SemanticSnapshotNotifier)

    Mission.setup!()
  end

  test "a stream's retry is not lost when another stream's evidence came in between", c do
    s1 = evidence(c, frames(50, 1, 11), 0, "stream-1")

    # S1's result was produced but its persistence failed: nothing was written.
    assert {:ok, first} = Cadence.IngressTestSupport.process_telemetry_ingress(s1)
    assert transition?(first, :critical)

    # S2's evidence (another stream of the same partition) is processed and persisted.
    ingest!(evidence(c, frames(1, 2, 11), 0, "stream-2"))

    # S1's retry (the same evidence) is answered with what it produced, not taken for a rewind.
    assert {:ok, retry} = Cadence.IngressTestSupport.process_telemetry_ingress(s1)
    assert transition?(retry, :critical)
    assert retry.semantic_result.parameter_updates != []

    :ok = Persistence.persist_semantic_processing_results([retry])
    assert [%{state: "active"}] = episodes(c)
  end

  test "a settled stream drops its retained results but keeps its marks: it can be read again",
       c do
    ingest!(evidence(c, frames(50, 1, 11), 0, "stream-1"))
    ingest!(evidence(c, frames(50, 2, 21), 20, "stream-1"))
    assert %{journal_results: 1, marks: 1} = bookkeeping(c, :relay)
    assert %{relayed_results: 1, marks: 1} = bookkeeping(c, :origin)

    # A drain, a mission stop or a contact end settles the consumer: nothing is in flight.
    SemanticSnapshotNotifier.settled("stream-1")

    assert %{journal_results: 0, marks: 1, resume: 1, applied: 1} = bookkeeping(c, :relay)
    assert %{relayed_results: 0, marks: 1} = bookkeeping(c, :origin)

    # The consumer comes back to the same stream (a restart, or another node) and reads it from the
    # start while these partitions are alive: still a rewind, nothing applied again.
    before = {semantic(c, :relay), semantic(c, :origin)}

    for {bytes, offset} <- [{frames(50, 1, 11), 0}, {frames(50, 2, 21), 20}] do
      result = ingest!(evidence(c, bytes, offset, "stream-1", :recut))
      assert result.semantic_result.parameter_updates == []

      for relayed <- Map.get(result, :relayed_results, []),
          do: assert(relayed.semantic_result.parameter_updates == [])
    end

    assert {semantic(c, :relay), semantic(c, :origin)} == before
  end

  test "a released stream's entries are forgotten, in memory and in the snapshot", c do
    streams = for n <- 1..12, do: "stream-#{n}"

    for {stream, n} <- Enum.with_index(streams, 1) do
      # R's own frame (R's partition) and A's frame through R (A's partition).
      ingest!(evidence(c, frames(rem(n, 2) * 50, n, 11), 0, stream))
      ingest!(evidence(c, frames(rem(n, 2) * 50, n, 21), 20, stream))
    end

    r = bookkeeping(c, :relay)
    a = bookkeeping(c, :origin)
    assert r.marks == 12 and r.journal_results == 12 and r.resume == 12 and r.applied == 12
    assert a.relayed_results == 12 and a.marks == 12

    snapshot_now!(c, :relay)
    assert snapshot_streams(c, :relay) |> Enum.sort() == Enum.sort(streams)

    # Their journals are reclaimed: gone for good.
    for stream <- streams, do: SemanticSnapshotNotifier.released(stream)

    for which <- [:relay, :origin] do
      assert bookkeeping(c, which) == %{
               marks: 0,
               journal_results: 0,
               relayed_results: 0,
               resume: 0,
               applied: 0,
               floor: 0
             }
    end

    # The next snapshot carries none of them.
    snapshot_now!(c, :relay)
    assert snapshot_streams(c, :relay) == []

    # And it doesn't grow with more of them: a second round releases back to nothing.
    for n <- 13..24 do
      stream = "stream-#{n}"
      ingest!(evidence(c, frames(50, n, 11), 0, stream))
      SemanticSnapshotNotifier.released(stream)
    end

    assert bookkeeping(c, :relay).marks == 0
  end

  test "a stream that is still being consumed is kept", c do
    ingest!(evidence(c, frames(50, 1, 11), 0, "live"))
    SemanticSnapshotNotifier.released("another-stream")
    SemanticSnapshotNotifier.settled("another-stream")

    assert bookkeeping(c, :relay).marks == 1
  end

  # --- helpers ---------------------------------------------------------------------------------

  defp bookkeeping(c, which) do
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key(c, which))
    state = :sys.get_state(owner)
    size = fn k -> state |> Map.get(k, %{}) |> map_size() end

    %{
      marks: size.(:stream_marks),
      journal_results: size.(:last_journal_results),
      relayed_results: size.(:last_relayed_results),
      resume: size.(:semantic_resume),
      applied: size.(:semantic_applied),
      floor: size.(:semantic_replay_floor)
    }
  end

  defp semantic(c, which) do
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key(c, which))
    craft = if which == :origin, do: c.origin.spacecraft_id, else: c.relay.spacecraft_id
    state = :sys.get_state(owner).semantic_state

    {state.monitoring_state
     |> Enum.filter(fn {{{_m, sc}, _id}, _} -> sc == craft end)
     |> Map.new(),
     state.latest
     |> Enum.filter(fn {{{_m, sc}, _id}, _} -> sc == craft end)
     |> Map.new(fn {k, u} -> {k, {u.update_id, u.value}} end)}
  end

  defp snapshot_streams(c, which) do
    {:ok, owner} = PartitionOwner.lookup(c.mission.mission_id, key(c, which))
    partition = PartitionKey.identifier(key(c, which))
    _ = :sys.get_state(owner)

    rows =
      Repo.all(
        from(s in "semantic_runtime_snapshots",
          prefix: "mission_runtime",
          where: s.mission_id == ^c.mission.mission_id and s.partition_id == ^partition,
          select: s.resume
        )
      )

    rows |> Enum.flat_map(&Map.keys/1)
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

  # `:recut` reads the same bytes as other ranges (half, then half): not an identical retry.
  defp evidence(c, bytes, offset, stream, shape \\ :whole) do
    {bytes, offset} =
      case shape do
        :whole -> {bytes, offset}
        :recut -> {binary_part(bytes, 0, div(byte_size(bytes), 2)), offset}
      end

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
