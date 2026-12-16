# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.MissionRuntime.Engine.ReplaySessionRelayTest do
  @moduledoc """
  #1188: a replay of a relay's stream hands the origin craft's packets to that craft's partition,
  as live does. The session hosts the origin partition like any other (the replay clock, no
  persistence), and its result is a result of its own after the relay's, so a replay of the relay's
  evidence produces the origin craft's results, with the ids the live run wrote. An origin whose
  managed endpoint is not a source of the replayed runtime is refused (`relay_origin_unroutable`).
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutes
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutesBasis
  alias Cadence.RelayMissionFixture, as: Mission

  alias Cadence.MissionRuntime.Engine.Contracts.{MissionRuntimeSpec, SourceRuntimeBases}
  alias Cadence.MissionRuntime.Engine.{MissionCoordinator, ReplaySession}

  alias CCSDS.Core.SDUOctets
  alias CCSDS.SDLP.TM.Segmentation

  @frame_size 10
  @stream "replay-relay-stream"

  setup do
    c = Mission.setup!()
    {:ok, spec} = MissionCoordinator.active_spec(c.mission.mission_id)
    Map.put(c, :spec, MissionRuntimeSpec.expand(spec))
  end

  test "a replay of a relay's evidence processes the origin craft's packets with the live ids",
       c do
    # R's own frame and A's, in one stream; processed live first.
    r = evidence(c, frames(50, 1, 11), 0)
    a = evidence(c, frames(50, 2, 21), 20)

    {:ok, live_r} = Cadence.IngressTestSupport.process_telemetry_ingress(r)
    {:ok, live_a} = Cadence.IngressTestSupport.process_telemetry_ingress(a)
    assert [live_origin] = live_a.relayed_results
    assert Map.get(live_r, :relayed_results, []) == []

    watch_events()

    assert {:ok, %{processing_results: results}} =
             ReplaySession.process([r, a], c.spec, scid_routes: routes(c))

    # R's result, A's result (the relay's own packets are not A's), in the evidences' order.
    assert [replayed_r, replayed_a, replayed_origin] = results
    assert replayed_r.raw_evidence == r
    assert replayed_a.raw_evidence == a
    assert replayed_a.packet_records == []

    # The origin craft's result is what live produced for it: its packet, its samples, its
    # updates, its alarm transition and every id.
    assert replayed_origin.raw_evidence == a

    assert Enum.map(replayed_origin.packet_records, & &1.packet_id) ==
             Enum.map(live_origin.packet_records, & &1.packet_id)

    assert update_ids(replayed_origin) == update_ids(live_origin)
    assert update_ids(replayed_origin) != []

    assert Enum.map(replayed_origin.outputs, & &1.sample_id) |> Enum.sort() ==
             Enum.map(live_origin.outputs, & &1.sample_id) |> Enum.sort()

    assert transitions(replayed_origin) == transitions(live_origin)
    assert Enum.any?(transitions(replayed_origin), &(&1 == :critical))

    # Handed over, not dropped: the event says so and nothing is counted as not routed.
    assert_received {:event, [:cadence, :protocol, :relay, :handed_off], %{packets: 1}}
    refute_received {:event, [:cadence, :protocol, :relay, :not_routed], _}
  end

  test "an origin that isn't a source of the replayed runtime is refused, not dropped silently",
       c do
    a = evidence(c, frames(50, 1, 21), 0)
    bases = SourceRuntimeBases.take(c.spec.source_runtime_bases, [c.endpoint.source_endpoint_id])
    spec = %{c.spec | source_runtime_bases: bases}

    assert {:ok, %{processing_results: [result]}} =
             ReplaySession.process([a], spec, scid_routes: routes(c))

    assert [%{anomaly_kind: :relay_origin_unroutable, spacecraft_id: origin, metadata: meta}] =
             Enum.filter(
               result.protocol_anomalies,
               &(&1.anomaly_kind == :relay_origin_unroutable)
             )

    assert origin == c.origin.spacecraft_id
    assert meta.origin_endpoint_id == c.origin_endpoint.source_endpoint_id
  end

  test "a replay with no relayed packets is as it was", c do
    r = evidence(c, frames(50, 1, 11), 0)

    assert {:ok, %{processing_results: [result]}} =
             ReplaySession.process([r], c.spec, scid_routes: routes(c))

    assert length(result.packet_records) == 1
    assert Map.get(result, :relayed_packet_records, []) == []
  end

  # What control hands a replay: R's endpoint checks its own SCID and routes A's to A's managed
  # endpoint.
  defp routes(c) do
    {:ok, basis} =
      ScidRoutesBasis.new(c.org, c.mission.mission_id, DateTime.utc_now(), %{
        c.endpoint.source_endpoint_id =>
          ScidRoutes.new(c.endpoint.source_endpoint_id, c.relay.spacecraft_id, 11, [
            {c.origin.spacecraft_id, 21, :active, c.origin_endpoint.source_endpoint_id}
          ])
      })

    basis
  end

  # --- helpers ---------------------------------------------------------------------------------

  defp update_ids(result),
    do: result.semantic_result.parameter_updates |> Enum.map(& &1.update_id) |> Enum.sort()

  defp transitions(result) do
    for %{transition: %{to: to}} <- result.semantic_result.monitoring_results, do: to
  end

  defp watch_events do
    parent = self()
    handler = {__MODULE__, make_ref()}

    :telemetry.attach_many(
      handler,
      [[:cadence, :protocol, :relay, :handed_off], [:cadence, :protocol, :relay, :not_routed]],
      fn event, measurements, _metadata, _ -> send(parent, {:event, event, measurements}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
  end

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
