defmodule Cadence.MissionRuntime.Protocol.RecordArchive.AnomalyRetentionTest do
  @moduledoc """
  #1224: `protocol_anomalies` has a retention rule under the shared sweeper. An anomaly lives
  `protocol_anomaly_days` (the protocol archive's retention unless set) from `recorded_at`, every kind
  and every mission alike, deleted a chunk at a time.
  """
  use Cadence.DataCase, async: false

  alias Cadence.MissionRuntime.Protocol.RecordArchive.AnomalyRetention
  alias Cadence.MissionRuntime.Retention, as: DataRetention
  alias Cadence.Platform.Retention
  alias Cadence.Platform.Retention.Sweeper

  @now ~U[2026-11-28 12:00:00Z]

  setup do
    org = "org-anomaly-#{Ecto.UUID.generate()}"
    first = "mission-anomaly-a-#{Ecto.UUID.generate()}"
    second = "mission-anomaly-b-#{Ecto.UUID.generate()}"
    persist_mission_scope(org, first)
    persist_mission_scope(org, second, mission_slug: second <> "-slug")
    %{org: org, first: first, second: second}
  end

  defp anomaly!(c, mission, kind, days_old) do
    id = "anomaly-#{Ecto.UUID.generate()}"
    at = @now |> DateTime.add(-days_old * 86_400 + 60, :second) |> DateTime.to_naive()

    Repo.insert_all(
      "protocol_anomalies",
      [
        %{
          anomaly_id: id,
          organization_id: c.org,
          mission_id: mission,
          evidence_id: "evidence-#{id}",
          protocol_family: "tm",
          direction: "downlink",
          anomaly_kind: kind,
          recorded_at: at,
          metadata: %{},
          inserted_at: at
        }
      ],
      prefix: "mission_runtime"
    )

    id
  end

  defp present(ids) do
    Repo.all(
      from(a in "protocol_anomalies",
        prefix: "mission_runtime",
        where: a.anomaly_id in ^ids,
        select: a.anomaly_id
      )
    )
    |> Enum.sort()
  end

  test "sweeps expired anomalies of every kind and mission, oldest first, a chunk at a time", c do
    old = [
      anomaly!(c, c.first, "frame_decode_dropped", 40),
      anomaly!(c, c.first, "relay_origin_unavailable", 35),
      anomaly!(c, c.second, "scid_mismatch", 31),
      anomaly!(c, c.second, "relay_origin_unavailable", 31)
    ]

    kept = [
      anomaly!(c, c.first, "relay_origin_unavailable", 29),
      anomaly!(c, c.second, "frame_decode_dropped", 1),
      anomaly!(c, c.first, "invalid_space_packet", 0)
    ]

    assert %{rows: 4, stopped: :done} =
             Sweeper.sweep(AnomalyRetention, nil, now: @now, chunk_rows: 1, pause_ms: 0)

    assert present(old) == []
    assert present(kept) == Enum.sort(kept)

    # Nothing is left to do.
    assert %{rows: 0, stopped: :done} =
             Sweeper.sweep(AnomalyRetention, nil, now: @now, chunk_rows: 1, pause_ms: 0)
  end

  test "a chunk smaller than what expired says there is more", c do
    for _n <- 1..5, do: anomaly!(c, c.first, "frame_decode_dropped", 45)

    assert {:more, 2, nil, _after} = chunk(2)
    assert {:more, 2, nil, _after} = chunk(2)
    assert {:done, 1, nil, _after} = chunk(2)
  end

  defp chunk(rows) do
    Repo.transaction(fn ->
      AnomalyRetention.sweep_chunk(
        nil,
        @now,
        Keyword.put(Retention.settings(), :chunk_rows, rows)
      )
    end)
    |> then(fn {:ok, result} -> result end)
  end

  test "the age follows the protocol archive's retention unless set", c do
    assert DataRetention.protocol_anomaly_days(protocol_archive_days: 20) == 20

    assert DataRetention.protocol_anomaly_days(
             protocol_anomaly_days: 5,
             protocol_archive_days: 20
           ) ==
             5

    young = anomaly!(c, c.first, "frame_decode_dropped", 10)

    assert %{rows: 0} =
             Sweeper.sweep(AnomalyRetention, nil, now: @now, chunk_rows: 10, pause_ms: 0)

    assert present([young]) == [young]

    assert %{rows: 1} =
             Sweeper.sweep(AnomalyRetention, nil,
               now: @now,
               chunk_rows: 10,
               pause_ms: 0,
               protocol_anomaly_days: 5
             )

    assert present([young]) == []
  end

  test "the sweep scans from the old end by the retention index" do
    %{rows: [[definition]]} =
      Repo.query!(
        "SELECT pg_get_indexdef('mission_runtime.protocol_anomalies_recorded_at_idx'::regclass)",
        []
      )

    assert definition =~ "(recorded_at, anomaly_id)"
  end
end
