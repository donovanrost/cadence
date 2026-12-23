defmodule Cadence.Contacts.PassResultsQueriesTest do
  @moduledoc """
  R40 (QA-2217): the review's aggregates are one grouped read of the span, folded, and its
  freshness is read by provider, not over every result of the mission. The expected values are
  worked out by hand from the rows below.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Contacts.ContactViews.PassResultsQueries
  alias Cadence.Platform.Repo

  @from ~U[2026-07-20 00:00:00Z]
  @to ~U[2026-07-22 00:00:00Z]

  setup do
    %{organization: org, mission: mission} =
      Cadence.DataCase.persist_mission_scope(
        "org-results-#{System.unique_integer([:positive])}",
        "mission-results-#{System.unique_integer([:positive])}"
      )

    org = org.organization_id
    mission = mission.mission_id
    %{org: org, mission: mission}
  end

  defp row!(c, n, attrs) do
    base = %{
      provider_reservation_id: "pr-#{c.mission}-#{n}",
      organization_id: c.org,
      mission_id: c.mission,
      provider_id: "provider-a",
      spacecraft_id: "sc-1",
      ground_station_ref: "gs-1",
      planned_aos: ~N[2026-07-20 10:00:00],
      planned_los: ~N[2026-07-20 10:10:00],
      planned_seconds: 600,
      outcome: "realized",
      owner: "unknown",
      disputable: false,
      observations: %{},
      result_document: %{},
      inserted_at: ~N[2026-07-20 12:00:00],
      updated_at: ~N[2026-07-20 12:00:00]
    }

    {1, _} =
      Repo.insert_all("contact_pass_results", [Map.merge(base, Map.new(attrs))],
        prefix: "contacts"
      )
  end

  test "aggregate folds one grouped read into the old shapes", c do
    row!(c, 1,
      flown_seconds: 580,
      provider_bytes: 1_000,
      received_bytes: 900,
      provider_reported_at: ~N[2026-07-20 11:00:00]
    )

    row!(c, 2,
      ground_station_ref: "gs-2",
      planned_aos: ~N[2026-07-21 10:00:00],
      planned_los: ~N[2026-07-21 10:05:00],
      planned_seconds: 300,
      outcome: "missed",
      owner: "weather",
      cause: "rain",
      cause_source: "provider",
      contact_plan_id: "plan-1",
      contact_plan_version: 2,
      provider_bytes: 500
    )

    row!(c, 3,
      provider_id: "provider-b",
      planned_aos: ~N[2026-07-21 12:00:00],
      planned_los: ~N[2026-07-21 12:10:00],
      outcome: "realized",
      flown_seconds: 600
    )

    row!(c, 4, planned_aos: ~N[2026-07-30 12:00:00], planned_los: ~N[2026-07-30 12:10:00])

    agg = PassResultsQueries.aggregate(c.org, c.mission, @from, @to, nil)

    assert Map.new(agg.outcomes, fn {key, n} -> {key.outcome, n} end) == %{
             "realized" => 2,
             "missed" => 1
           }

    assert Map.new(agg.owners, fn {key, n} -> {{key.outcome, key.owner}, n} end) ==
             %{{"realized", "unknown"} => 2, {"missed", "weather"} => 1}

    assert [{%{cause: "rain", cause_source: "provider", owner: "weather", outcome: "missed"}, 1}] =
             Enum.filter(agg.causes, fn {key, _n} -> key.cause end)

    assert agg.stations
           |> Enum.map(
             &{&1.ground_station_ref, &1.provider_id, &1.outcome, &1.count, &1.planned_seconds,
              &1.flown_seconds}
           )
           |> Enum.sort() == [
             {"gs-1", "provider-a", "realized", 1, 600, 580},
             {"gs-1", "provider-b", "realized", 1, 600, 600},
             {"gs-2", "provider-a", "missed", 1, 300, nil}
           ]

    assert agg.days
           |> Enum.map(&{&1.day, &1.outcome, &1.station, &1.count})
           |> Enum.sort() == [
             {~D[2026-07-20], "realized", "gs-1", 1},
             {~D[2026-07-21], "missed", "gs-2", 1},
             {~D[2026-07-21], "realized", "gs-1", 1}
           ]

    assert agg.plans == [%{id: "plan-1", version: 2}]
    assert Enum.sort(agg.provider_ids) == ["provider-a", "provider-b"]

    assert agg.volume == %{
             provider_bytes: 1_500,
             provider_frames: nil,
             received_bytes: 900,
             received_frames: nil,
             provider_reported_passes: 2,
             received_known_passes: 1
           }

    assert %{id: "plan-1"} =
             hd(PassResultsQueries.aggregate(c.org, c.mission, @from, @to, "plan-1").plans)

    assert [{%{outcome: "missed"}, 1}] =
             PassResultsQueries.aggregate(c.org, c.mission, @from, @to, "plan-1").outcomes
  end

  test "an empty span aggregates to nothing, with the volume's null totals", c do
    agg = PassResultsQueries.aggregate(c.org, c.mission, @from, @to, nil)

    assert agg.outcomes == [] and agg.days == [] and agg.stations == [] and agg.plans == []
    assert agg.provider_ids == []

    assert agg.volume == %{
             provider_bytes: nil,
             provider_frames: nil,
             received_bytes: nil,
             received_frames: nil,
             provider_reported_passes: 0,
             received_known_passes: 0
           }
  end

  test "freshness names the span's providers and those owing reports, from their own rows", c do
    # provider-a: reported twice (the later one is outside the span); provider-b: only a pending
    # report outside the span; provider-c: reported, not in the span, nothing pending.
    row!(c, 1, provider_reported_at: ~N[2026-07-20 11:00:00])

    row!(c, 2,
      planned_aos: ~N[2026-07-30 10:00:00],
      planned_los: ~N[2026-07-30 10:10:00],
      provider_reported_at: ~N[2026-07-30 11:00:00]
    )

    row!(c, 3,
      provider_id: "provider-b",
      planned_aos: ~N[2026-07-31 10:00:00],
      planned_los: ~N[2026-07-31 10:10:00],
      outcome: "pending_report",
      planned_seconds: 600
    )

    row!(c, 4, provider_id: "provider-c", provider_reported_at: ~N[2026-07-10 11:00:00])

    entries = PassResultsQueries.freshness(c.org, c.mission, ["provider-a"])
    by_provider = Map.new(entries, &{&1.provider_id, &1})

    assert Map.keys(by_provider) |> Enum.sort() == ["provider-a", "provider-b"]
    assert by_provider["provider-a"].last_report_at == ~U[2026-07-30 11:00:00.000000Z]
    assert by_provider["provider-a"].pending_reports == 0
    assert by_provider["provider-b"].pending_reports == 1
    assert by_provider["provider-b"].last_report_at == nil
    assert by_provider["provider-b"].oldest_pending_los == ~U[2026-07-31 10:10:00.000000Z]

    assert PassResultsQueries.freshness(c.org, c.mission, []) |> Enum.map(& &1.provider_id) == [
             "provider-b"
           ]
  end
end
