defmodule CadenceWeb.Console.Telemetry.PointHistoryStatesCapTest do
  @moduledoc """
  #696: when the raw-sample cap cuts a boolean or text window, the read keeps the NEWEST samples (the
  current state is what a status step must show), never the oldest: the last change ends at the newest
  sample, and `truncated` says the cap cut the read.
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

  @point "HK.heater_on"
  @base ~U[2026-11-20 12:00:00Z]

  setup do
    org = TestFixtures.persist_org!()
    mission = TestFixtures.persist_mission!(org)
    craft = TestFixtures.persist_spacecraft!(mission)

    Repo.insert!(
      RawEvidenceRow.changeset(
        RawEvidence.new(%{
          evidence_id: "cap-evidence",
          mission_id: mission.mission_id,
          protocol_family: :tm,
          raw: <<1, 2>>,
          receipt_time: @base
        })
      )
    )

    Repo.insert!(
      PacketRecordRow.changeset(%PacketRecord{
        packet_id: "cap-packet",
        evidence_id: "cap-evidence",
        mission_id: mission.mission_id,
        protocol_family: :tm,
        packet_kind: :space_packet,
        source_endpoint_ref: "cap-endpoint",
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
           sample_id: "cap-#{n}",
           mission_id: c.mission.mission_id,
           spacecraft_id: c.craft.spacecraft_id,
           point_id: @point,
           packet_id: "cap-packet",
           evidence_id: "cap-evidence",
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
               "source_endpoint_id" => "cap-endpoint",
               "validity_state" => "canonical",
               "observation_identity_id" => "identity-cap-#{n}"
             }
           }
         })
       ])}
  end

  defp load(c, extra) do
    {:ok, history} =
      PointHistory.load(
        c.org.organization_id,
        c.mission.mission_id,
        @point,
        Map.merge(
          %{
            from: ~U[2026-11-20 00:00:00Z],
            to: ~U[2026-11-21 00:00:00Z],
            max_points: 500,
            kind: :boolean,
            spacecraft_id: c.craft.spacecraft_id
          },
          extra
        )
      )

    history
  end

  test "the cap keeps the newest samples: the last change ends at the newest sample", c do
    # Twelve samples 10 s apart: false for the first six, true for the last six.
    for n <- 0..11, do: sample!(c, n, n >= 6)
    newest = DateTime.add(@base, 11 * 10, :second)

    history = load(c, %{raw_sample_limit: 5})

    assert history.truncated == true
    assert history.samples == 5
    # Only the newest five (all true) survive; the current state is there, not the old false run.
    assert [%{value: true, samples: 5, t: first, t_end: last}] = history.changes
    assert DateTime.compare(first, DateTime.add(@base, 7 * 10, :second)) == :eq
    assert DateTime.compare(last, newest) == :eq
  end

  test "without the cap cutting, every change is there, oldest first, and it is not truncated",
       c do
    for n <- 0..5, do: sample!(c, n, n >= 3)

    history = load(c, %{raw_sample_limit: 100})

    assert history.truncated == false
    assert Enum.map(history.changes, &{&1.value, &1.samples}) == [{false, 3}, {true, 3}]
  end

  test "a cap that cuts through the middle keeps the newest runs in order", c do
    for {n, value} <-
          Enum.with_index([false, false, true, true, false, false, true, true])
          |> Enum.map(fn {v, i} -> {i, v} end),
        do: sample!(c, n, value)

    history = load(c, %{raw_sample_limit: 5})

    assert history.truncated == true
    # Newest five: true, false, false, true, true (the oldest samples are the ones dropped).
    assert Enum.map(history.changes, &{&1.value, &1.samples}) == [
             {true, 1},
             {false, 2},
             {true, 2}
           ]

    assert DateTime.compare(List.last(history.changes).t_end, DateTime.add(@base, 70, :second)) ==
             :eq
  end
end
