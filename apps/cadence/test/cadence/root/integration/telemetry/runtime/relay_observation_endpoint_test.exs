# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.MissionRuntime.Engine.RelayObservationEndpointTest do
  @moduledoc """
  #1189, decided A (telemetry, console and ground, written on the issue; #1078): a relayed
  sample's observation row keeps the endpoint its evidence **arrived on**, and its spacecraft is
  the **origin** craft. The endpoint stays what it is everywhere else (the link the bytes came in
  on: contacts, passes, per-link reads), a craft's data is found by its spacecraft, and where a
  sample's origin matters the origin descriptor says it (`origin.kind: :relayed`,
  `relay.via_source_endpoint_id`).

  This pins the three reads that depend on it: the stored row, the source-endpoint reads, and the
  durable last-received per spacecraft (ground: the origin craft's last-received moves when its
  packets arrive through a relay, and the relay's does not).
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  import Ecto.Query

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Engine.Persistence
  alias Cadence.MissionRuntime.Protocol.Contracts.Origin
  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Storage.{HistoryStore, SpacecraftReceipts}
  alias CCSDS.Core.SDUOctets
  alias CCSDS.SDLP.TM.Segmentation

  @frame_size 10
  @stream "relay-endpoint-stream"

  setup do
    Cadence.RelayMissionFixture.setup!()
  end

  test "a relayed sample's row is the origin craft's, on the endpoint it arrived on", c do
    relay_endpoint = c.endpoint.source_endpoint_id
    own_endpoint = c.origin_endpoint.source_endpoint_id

    result = ingest!(evidence(c, frames(50, 1, 21), 0))
    assert [%{packet_records: [packet]}] = result.relayed_results

    rows = rows(c)
    assert rows != []

    # The craft is the origin; the endpoint is the arrival endpoint, never the craft's own.
    assert rows |> Enum.map(& &1.spacecraft_id) |> Enum.uniq() == [c.origin.spacecraft_id]
    assert rows |> Enum.map(& &1.source_endpoint_id) |> Enum.uniq() == [relay_endpoint]
    refute own_endpoint in Enum.map(rows, & &1.source_endpoint_id)

    # Where it came in is the origin's business, read back from the packet.
    assert %{kind: :relayed, relay: %{via_source_endpoint_id: ^relay_endpoint}} =
             Origin.from_packet(packet)
  end

  test "the source-endpoint reads follow the arrival endpoint, the spacecraft reads the craft",
       c do
    relay_endpoint = c.endpoint.source_endpoint_id
    own_endpoint = c.origin_endpoint.source_endpoint_id
    craft = c.origin.spacecraft_id
    point = hd(rows_after(c)).point_id
    mission = c.mission.mission_id

    # By the arrival endpoint: found, and it is the origin craft's sample.
    assert [%{spacecraft_id: ^craft} | _] =
             history(mission, point, source_endpoint_ids: [relay_endpoint])

    # By the craft's own managed endpoint: nothing (the documented cost of A).
    assert history(mission, point, source_endpoint_ids: [own_endpoint]) == []

    # By the craft: found, whichever way it came.
    assert [_ | _] = history(mission, point, spacecraft_id: craft)
  end

  test "the origin craft's last-received moves, and the relay's does not", c do
    organization = c.org
    mission = c.mission.mission_id
    ingest!(evidence(c, frames(50, 1, 21), 0))

    assert {:ok, receipts} = SpacecraftReceipts.latest_by_spacecraft(organization, mission)
    assert %DateTime{} = receipts[c.origin.spacecraft_id]
    refute Map.has_key?(receipts, c.relay.spacecraft_id)

    # The relay's own frame moves the relay's.
    ingest!(evidence(c, frames(50, 2, 11), 20))
    assert {:ok, receipts} = SpacecraftReceipts.latest_by_spacecraft(organization, mission)
    assert %DateTime{} = receipts[c.relay.spacecraft_id]
    assert %DateTime{} = receipts[c.origin.spacecraft_id]
  end

  # --- helpers ---------------------------------------------------------------------------------

  defp rows_after(c) do
    ingest!(evidence(c, frames(50, 1, 21), 0))
    rows(c)
  end

  defp rows(c) do
    Repo.all(
      from(s in Cadence.Telemetry.Storage.SampleRecords.TelemetrySampleRow,
        where: s.mission_id == ^c.mission.mission_id,
        select: %{
          spacecraft_id: s.spacecraft_id,
          point_id: s.point_id,
          source_endpoint_id: fragment("?->'storage'->>'source_endpoint_id'", s.provenance)
        }
      )
    )
  end

  defp history(mission, point, opts) do
    HistoryStore.sample_history(HistoryStore.configured_policy(), mission, point, opts)
  end

  defp ingest!(evidence) do
    {:ok, result} = Cadence.IngressTestSupport.process_telemetry_ingress(evidence)
    :ok = Persistence.persist_semantic_processing_results([result])
    result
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
