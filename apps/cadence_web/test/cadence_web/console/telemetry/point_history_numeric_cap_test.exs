defmodule CadenceWeb.Console.Telemetry.PointHistoryNumericCapTest do
  @moduledoc """
  #1269: when the raw-sample cap cuts a numeric window, the read keeps the NEWEST samples (a chart
  must show its current value at the right edge), on the receipt axis and on the generation axis of a
  backend without native decimation; `truncated` says the cap cut the read.
  """
  use CadenceWeb.ConnCase, async: false

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.IngressArchive.Postgres.RawEvidenceRow
  alias Cadence.MissionRuntime.Protocol.Contracts.PacketRecord
  alias Cadence.MissionRuntime.Protocol.RecordArchive.Postgres.PacketRecordRow
  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.PointHistory
  alias Cadence.Telemetry.Storage.SampleRecords
  alias Cadence.TestSupport.PhysicalSampleFixtures
  alias CadenceWeb.TestFixtures

  @point "EPS.bus_voltage"
  @base ~U[2026-11-20 12:00:00Z]

  setup do
    org = TestFixtures.persist_org!()
    mission = TestFixtures.persist_mission!(org)
    craft = TestFixtures.persist_spacecraft!(mission)

    Repo.insert!(
      RawEvidenceRow.changeset(
        RawEvidence.new(%{
          evidence_id: "num-evidence",
          mission_id: mission.mission_id,
          protocol_family: :tm,
          raw: <<1, 2>>,
          receipt_time: @base
        })
      )
    )

    Repo.insert!(
      PacketRecordRow.changeset(%PacketRecord{
        packet_id: "num-packet",
        evidence_id: "num-evidence",
        mission_id: mission.mission_id,
        protocol_family: :tm,
        packet_kind: :space_packet,
        source_endpoint_ref: "num-endpoint",
        apid: 42,
        sequence_flags: 3,
        sequence_count: 1,
        secondary_header?: false,
        packet_data: <<1, 2>>,
        receipt_time: @base
      })
    )

    %{org: org, mission: mission, craft: craft}
  end

  defp sample!(c, n, value) do
    at = DateTime.add(@base, n * 10, :second)

    {:ok, _} =
      {:ok,
       SampleRecords.persist_samples([
         PhysicalSampleFixtures.sample(%{
           sample_id: "num-#{n}",
           mission_id: c.mission.mission_id,
           spacecraft_id: c.craft.spacecraft_id,
           point_id: @point,
           packet_id: "num-packet",
           evidence_id: "num-evidence",
           raw_value: value,
           engineering_value: value,
           receipt_time: at,
           generation_time: at,
           provenance: %{
             "storage" => %{
               "organization_id" => c.org.organization_id,
               "realm" => "flight",
               "data_source_id" => "managed_questdb_primary",
               "binding_id" => "default_flight_telemetry",
               "source_endpoint_id" => "num-endpoint",
               "validity_state" => "canonical",
               "observation_identity_id" => "identity-num-#{n}"
             }
           }
         })
       ])}
  end

  defp load(c, axis, cap) do
    {:ok, history} =
      PointHistory.load(c.org.organization_id, c.mission.mission_id, @point, %{
        from: ~U[2026-11-20 00:00:00Z],
        to: ~U[2026-11-21 00:00:00Z],
        max_points: 500,
        time_axis: axis,
        spacecraft_id: c.craft.spacecraft_id,
        raw_sample_limit: cap
      })

    history
  end

  for axis <- [:receipt_time, :generation_time] do
    test "#{axis}: a cap that cuts the window keeps the newest samples", c do
      # Twelve samples 10 s apart, value n: the newest is 11.0.
      for n <- 0..11, do: sample!(c, n, n * 1.0)

      history = load(c, unquote(axis), 5)

      assert history.truncated == true
      counts = history.buckets |> Enum.map(& &1.count) |> Enum.sum()
      assert counts == 5
      # The newest five (7..11): the right edge is the current value, the oldest are dropped.
      assert history.buckets |> Enum.map(& &1.max) |> Enum.max() == 11.0
      assert history.buckets |> Enum.map(& &1.min) |> Enum.min() == 7.0
      assert List.last(history.buckets).max == 11.0
    end

    test "#{axis}: a window the cap does not cut is whole and not truncated", c do
      for n <- 0..5, do: sample!(c, n, n * 1.0)

      history = load(c, unquote(axis), 100)

      assert history.truncated == false
      assert history.buckets |> Enum.map(& &1.count) |> Enum.sum() == 6
      assert history.buckets |> Enum.map(& &1.min) |> Enum.min() == 0.0
    end
  end
end
