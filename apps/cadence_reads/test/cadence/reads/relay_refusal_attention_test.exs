defmodule Cadence.Reads.RelayRefusalAttentionTest do
  @moduledoc """
  #1211 (b): open relay refusals as a source of the mission attention queue, grouped by relay and
  cause (40 craft refused for one reason through one relay are one item), derived from the stored
  refusals, closing when the craft is heard again, and counted with the other sources.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Data.Telemetry.SampleRecords
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.IngressArchive.Postgres.RawEvidenceRow
  alias Cadence.MissionRuntime.Protocol.Contracts.PacketRecord
  alias Cadence.MissionRuntime.Protocol.RecordArchive.Postgres.PacketRecordRow
  alias Cadence.Platform.Attention
  alias Cadence.Platform.ReadMemo
  alias Cadence.Reads.AttentionIssue
  alias Cadence.Reads.FleetStatus.Members
  alias Cadence.Reads.RelayRefusalAttention
  alias Cadence.TestSupport.PhysicalSampleFixtures

  setup do
    org = "org-refusal-#{System.unique_integer([:positive])}"
    mission = "mission-refusal-#{System.unique_integer([:positive])}"
    persist_mission_scope(org, mission)
    %{org: org, mission: mission}
  end

  defp refusal!(c, craft, attrs \\ %{}) do
    at = Map.get(attrs, :at, DateTime.add(DateTime.utc_now(), -60, :second))
    id = "refusal-#{System.unique_integer([:positive])}"

    Repo.insert_all(
      "protocol_anomalies",
      [
        %{
          anomaly_id: id,
          organization_id: c.org,
          mission_id: c.mission,
          evidence_id: "evidence-#{id}",
          source_endpoint_ref: Map.get(attrs, :relay, "relay-1"),
          spacecraft_id: craft,
          protocol_family: "tm",
          direction: "downlink",
          anomaly_kind: Map.get(attrs, :kind, "relay_origin_unavailable"),
          recorded_at: DateTime.to_naive(at),
          metadata: %{"cause" => Map.get(attrs, :cause, "partition_not_running")},
          inserted_at: DateTime.to_naive(at)
        }
      ],
      prefix: "data"
    )
  end

  test "40 craft refused for one cause through one relay are one item", c do
    for n <- 1..40, do: refusal!(c, "craft-#{n}")

    assert [item] = RelayRefusalAttention.items(c.org, c.mission)
    assert item.id == "relay-1:partition_not_running"
    assert item.source == "relay_refusal"
    assert item.conflict == "partition_not_running"
    assert item.state == "open"
    assert item.spacecraft_count == 40
    assert length(item.spacecraft_ids) == 10
    assert item.refusals == 40
    assert item.relay == %{id: "relay-1", label: nil}
    assert item.receipts in [:ok, :degraded]
    assert item.truncated == false

    assert %{open: 1, acknowledged: 0} = RelayRefusalAttention.counts(c.org, c.mission)
  end

  test "a second cause and a second relay are their own items; other kinds are not refusals", c do
    refusal!(c, "a", %{cause: "circuit_open"})
    refusal!(c, "b", %{cause: "partition_not_running"})
    refusal!(c, "c", %{relay: "relay-2", cause: "partition_not_running"})
    refusal!(c, "d", %{kind: "relay_origin_unroutable"})

    ids = c.org |> RelayRefusalAttention.items(c.mission) |> Enum.map(& &1.id) |> Enum.sort()

    assert ids == [
             "relay-1:circuit_open",
             "relay-1:partition_not_running",
             "relay-2:partition_not_running"
           ]
  end

  test "a refusal older than the open window is not an item", c do
    refusal!(c, "old", %{at: DateTime.add(DateTime.utc_now(), -3 * 3600, :second)})
    assert RelayRefusalAttention.items(c.org, c.mission) == []
    assert %{open: 0} = RelayRefusalAttention.counts(c.org, c.mission)
  end

  test "an item closes when its craft is heard again", c do
    refusal!(c, "craft-1", %{at: DateTime.add(DateTime.utc_now(), -120, :second)})
    refusal!(c, "craft-2", %{at: DateTime.add(DateTime.utc_now(), -120, :second)})
    assert [%{spacecraft_count: 2}] = RelayRefusalAttention.items(c.org, c.mission)

    heard!(c, "craft-1", DateTime.add(DateTime.utc_now(), -30, :second))

    assert [%{spacecraft_count: 1, spacecraft_ids: ["craft-2"]}] =
             RelayRefusalAttention.items(c.org, c.mission)

    heard!(c, "craft-2", DateTime.add(DateTime.utc_now(), -20, :second))
    assert RelayRefusalAttention.items(c.org, c.mission) == []
  end

  test "it is one of the attention sources: counted, and one P2 queue row", c do
    refusal!(c, "craft-1")
    refusal!(c, "craft-2")

    assert %{open: open} = Attention.counts(c.org, c.mission)
    assert open >= 1

    [item] = RelayRefusalAttention.items(c.org, c.mission)

    member = fn id, name, scid ->
      Members.member(%{
        id: id,
        name: name,
        scid: scid,
        plane: 1,
        stale: false,
        last_received_at: nil,
        violating_points: 0
      })
    end

    names = %{
      spacecraft: %{
        "craft-1" => member.("craft-1", "EARENDIL-001", 1),
        "craft-2" => member.("craft-2", "EARENDIL-002", 2)
      },
      station: &%{ref: &1, id: nil, code: nil, name: nil},
      providers: %{}
    }

    row = AttentionIssue.issue(RelayRefusalAttention, item, names, DateTime.utc_now())

    assert %{
             id: "attention:relay_refusal:relay-1:partition_not_running",
             priority: 2,
             spacecraft_ids: ["craft-1", "craft-2"],
             fields: %{
               attention: %{
                 conflict: "partition_not_running",
                 relay: %{id: "relay-1"},
                 spacecraft_count: 2,
                 reason: "partition_not_running",
                 refusals: 2
               }
             }
           } = row
  end

  test "the statements it adds don't grow with the craft", c do
    for n <- 1..5, do: refusal!(c, "few-#{n}")

    load = fn ->
      ReadMemo.with_memo(fn ->
        {RelayRefusalAttention.items(c.org, c.mission),
         RelayRefusalAttention.counts(c.org, c.mission)}
      end)
    end

    _warm = load.()
    few = statements(load)

    for n <- 1..200, do: refusal!(c, "many-#{n}")
    _warm = load.()
    many = statements(load)

    assert few == many
    # The items and the counts share one read of the open refusals.
    assert few <= 8
  end

  defp statements(fun) do
    parent = self()
    ref = make_ref()

    :telemetry.attach(
      {__MODULE__, ref},
      [:cadence, :repo, :query],
      fn _event, _measurements, _metadata, _config -> send(parent, {ref, :query}) end,
      nil
    )

    fun.()
    :telemetry.detach({__MODULE__, ref})
    count(ref, 0)
  end

  defp count(ref, n) do
    receive do
      {^ref, :query} -> count(ref, n + 1)
    after
      0 -> n
    end
  end

  defp heard!(c, craft, at) do
    n = System.unique_integer([:positive])
    evidence_id = "heard-evidence-#{n}"
    packet_id = "heard-packet-#{n}"

    Repo.insert!(
      RawEvidenceRow.changeset(
        RawEvidence.new(%{
          evidence_id: evidence_id,
          mission_id: c.mission,
          protocol_family: :tm,
          raw: <<1, 2>>,
          receipt_time: at
        })
      )
    )

    Repo.insert!(
      PacketRecordRow.changeset(%PacketRecord{
        packet_id: packet_id,
        evidence_id: evidence_id,
        mission_id: c.mission,
        protocol_family: :tm,
        packet_kind: :space_packet,
        source_endpoint_ref: "relay-1",
        apid: 42,
        sequence_flags: 3,
        sequence_count: 1,
        secondary_header?: false,
        packet_data: <<1, 2>>,
        receipt_time: at
      })
    )

    sample =
      PhysicalSampleFixtures.sample(%{
        sample_id: "heard-#{n}",
        mission_id: c.mission,
        spacecraft_id: craft,
        packet_id: packet_id,
        evidence_id: evidence_id,
        receipt_time: at,
        generation_time: at,
        provenance: %{
          "storage" => %{
            "organization_id" => c.org,
            "realm" => "flight",
            "data_source_id" => "source-physical",
            "binding_id" => "binding-physical",
            "source_endpoint_id" => "relay-1"
          }
        }
      })

    SampleRecords.persist_samples([sample])
  end
end
