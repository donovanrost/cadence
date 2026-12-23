defmodule Cadence.Platform.OperationalEvents.EventPlanTest do
  @moduledoc """
  R87 (QA-4502): the operational store finds one spacecraft's events by an index probe, not by
  walking the window and evaluating JSON on each row. A world is a mission whose window holds `n`
  newer events of other craft and three older events of the craft asked for. The plan's rows
  examined (rows returned plus rows removed by a filter, over every scan node) must not grow with
  `n`. A unit test cannot say what a planner picks in production; it says the statement offers
  the planner a probe, with the table analysed.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.EventRow
  alias Cadence.Platform.Repo

  @window_from ~U[2026-09-01 00:00:00.000000Z]
  @window_to ~U[2026-09-02 00:00:00.000000Z]

  defp world(name, others) do
    org = "org-plan-#{name}"
    mission = "mission-plan-#{name}"
    persist_mission_scope(org, mission)

    rows =
      for i <- 1..(others + 3) do
        target? = i > others

        at =
          if(target?,
            do: DateTime.add(@window_from, i, :second),
            else: DateTime.add(@window_from, 3_600 + i, :second)
          )

        craft = if(target?, do: "craft-target", else: "craft-#{rem(i, 7)}")

        %{
          event_id: "plan-#{name}-#{i}",
          organization_id: org,
          mission_id: mission,
          occurred_at: at,
          recorded_at: at,
          category: "contact",
          kind: "scheduled_contact_canceled",
          severity: "info",
          scope_document: %{"value" => %{"spacecraft_id" => craft}},
          inserted_at: @window_to
        }
      end

    for chunk <- Enum.chunk_every(rows, 1_000), do: Repo.insert_all(EventRow, chunk)
    {org, mission}
  end

  # Rows the plan's scan nodes looked at: those they returned and those a filter removed.
  defp examined(nodes) when is_list(nodes), do: nodes |> Enum.map(&examined/1) |> Enum.sum()

  defp examined(%{"Plan" => plan}), do: examined(plan)

  defp examined(%{} = node) do
    own =
      if String.contains?(node["Node Type"], "Scan") do
        loops = node["Actual Loops"] || 1

        (node["Actual Rows"] || 0) * loops + (node["Rows Removed by Filter"] || 0) +
          (node["Rows Removed by Index Recheck"] || 0)
      else
        0
      end

    own + examined(node["Plans"] || [])
  end

  defp plan(org, mission, ids) do
    # `explain_events/3` returns the JSON plan; the table is analysed first so the planner knows it.
    Repo.query!("ANALYZE platform.operational_events")

    org
    |> OperationalEvents.explain_events(mission,
      spacecraft_probe: {ids, []},
      time_axis: :effective,
      from_occurred_at: @window_from,
      to_occurred_at: @window_to,
      order: :desc,
      limit: 4
    )
    |> then(&{examined(&1), inspect(&1, limit: :infinity)})
  end

  test "a spacecraft's events are read by probe: rows examined do not grow with the window" do
    {org_s, mission_s} = world("small", 300)
    {org_l, mission_l} = world("large", 3_000)

    {small, _plan} = plan(org_s, mission_s, ["craft-target"])
    {large, large_plan} = plan(org_l, mission_l, ["craft-target"])

    assert large_plan =~ "operational_events_spacecraft_timeline_idx"
    refute large_plan =~ "Seq Scan"

    assert large - small <= 8,
           "rows examined grew from #{small} to #{large} while the craft's events stayed at 3"
  end
end
