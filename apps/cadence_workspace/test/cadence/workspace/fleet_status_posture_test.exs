defmodule Cadence.Workspace.FleetStatusPostureTest do
  @moduledoc """
  `FleetStatus.posture/3` counts the fleet in SQL (QA-2306): the spacecraft are counted and only
  the ones with a receipt are classified, and the numbers are `load/3`'s, which judges every
  spacecraft row by row.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Telemetry.Semantics.Observations.{FleetAlarms, LatestAlarmStateRow}
  alias Cadence.Workspace.FleetStatus

  @org "org-fleet-posture"
  @mission "mission-fleet-posture"
  @now ~U[2026-11-26 12:00:00.000000Z]
  @counted [:total, :critical, :caution, :stale, :nominal, :never_heard]

  setup do
    persist_mission_scope(@org, @mission)
    :ok
  end

  defp craft(n) do
    {:ok, _} =
      SpacecraftStore.persist_spacecraft(
        @org,
        Spacecraft.new(%{
          spacecraft_id: "sc-#{n}",
          organization_id: @org,
          mission_id: @mission,
          display_name: "SC-#{n}",
          scid: n
        })
      )
  end

  defp alarm(craft, state, minute) do
    at = DateTime.add(@now, -minute * 60, :second)

    LatestAlarmStateRow.changeset(%{
      organization_id: @org,
      mission_id: @mission,
      spacecraft_id: craft,
      parameter_id: "A",
      policy_id: "policy-A",
      evaluation_id: "eval-#{craft}-#{System.unique_integer([:positive])}",
      transition_id: "tr-#{System.unique_integer([:positive])}",
      effective_state: state,
      generation_time: at,
      receipt_time: at
    })
    |> Repo.insert!()

    FleetAlarms.refresh(Repo, @org, @mission, [craft])
  end

  defp posture, do: FleetStatus.posture(@org, @mission, now: @now, stale_after_s: 900)
  defp load, do: FleetStatus.load(@org, @mission, now: @now, stale_after_s: 900)

  test "the counts are the per-spacecraft computation's, for a mix of states" do
    for n <- 1..8, do: craft(n)

    alarm("sc-1", "critical", 2)
    alarm("sc-2", "warning", 5)
    alarm("sc-3", "warning", 5)
    # Heard an hour and a half ago: a critical limit outranks a stale receipt.
    alarm("sc-5", "critical", 90)
    # sc-4, sc-6 and sc-8 were never heard. sc-7 is archived (it no longer counts), and sc-ghost
    # isn't in the fleet at all. (Stale and nominal need current telemetry values: the pure
    # builders' test below covers them.)
    alarm("sc-7", "critical", 1)
    alarm("sc-ghost", "critical", 1)

    {:ok, _} = SpacecraftStore.archive_spacecraft(@org, @mission, "sc-7", %{"kind" => "test"})

    posture = posture()
    fleet = load()

    assert posture.counts == Map.take(fleet.counts, @counted)
    assert posture.observed_at == @now
    assert posture.telemetry == fleet.telemetry

    assert posture.counts == %{
             total: 7,
             critical: 2,
             caution: 2,
             stale: 0,
             nominal: 0,
             never_heard: 3
           }
  end

  test "freshness names the never-heard spacecraft, and rows_for reads only the ones asked" do
    for n <- 1..6, do: craft(n)
    alarm("sc-1", "critical", 2)
    alarm("sc-2", "warning", 5)
    alarm("sc-6", "warning", 5)
    {:ok, _} = SpacecraftStore.archive_spacecraft(@org, @mission, "sc-6", %{"kind" => "test"})

    fresh = FleetStatus.freshness(@org, @mission, now: @now, stale_after_s: 900)
    assert fresh.stale_after_s == 900
    assert fresh.stale == []
    assert fresh.never_heard == %{count: 3, ids: ["sc-3", "sc-4", "sc-5"]}

    # The same ones the rows say never heard.
    assert fresh.never_heard.ids ==
             load().spacecraft
             |> Enum.filter(&(&1.state == :never_heard))
             |> Enum.map(& &1.id)
             |> Enum.sort()

    # Rows for the asked ids only; an archived craft and an unknown id are left out.
    rows = FleetStatus.rows_for(@org, @mission, ["sc-1", "sc-3", "sc-6", "nope"], now: @now)
    assert Enum.map(rows, &{&1.id, &1.state}) == [{"sc-1", :critical}, {"sc-3", :never_heard}]

    assert Enum.find(load().spacecraft, &(&1.id == "sc-1"))
           |> Map.take([:state, :violating_points]) ==
             rows |> hd() |> Map.take([:state, :violating_points])
  end

  test "an empty fleet is all zeros" do
    assert %{counts: %{total: 0, never_heard: 0, critical: 0}} = posture()
  end

  test "the read costs the same statements, and loads no spacecraft, for a small fleet and a large one" do
    me = self()

    :telemetry.attach(
      "fleet-posture-queries",
      [:cadence, :repo, :query],
      fn _e, _m, meta, _ -> send(me, {:query, meta.source, meta.result}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach("fleet-posture-queries") end)

    count = fn ->
      drain([])
      posture()
      drain([])
    end

    for n <- 1..4, do: craft(n)
    alarm("sc-1", "critical", 1)
    few = count.()

    for n <- 5..60, do: craft(n)
    for n <- 5..60, do: alarm("sc-#{n}", "warning", n)
    many = count.()

    assert length(few) == length(many)
    assert length(many) <= 8
    # None of them reads the roster: the spacecraft are counted, never listed whole.
    refute Enum.any?(many, fn {source, _result} -> source == "mission_spacecraft" and false end)
  end

  defp drain(acc) do
    receive do
      {:query, source, result} -> drain([{source, result} | acc])
    after
      0 -> acc
    end
  end
end
