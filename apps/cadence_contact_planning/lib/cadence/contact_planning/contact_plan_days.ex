defmodule Cadence.ContactPlanning.ContactPlanDays do
  @moduledoc """
  DECISIONS #100's K1 day strip (fe-setup, ux): for each UTC day in a range of at most 14, the
  day's plan and how much there is to plan, in one read.

    * `plan`: the day's plan by the console's own rule (`planOfDay`): repair proposals aside, the
      newest plan that isn't superseded or canceled, else the newest if it's a superseded draft.
      Its state is the plan list's (derived words included), and `execution` its bookings'
      counts (confirmed, uncertain, requested), nil before it has any.
    * `sent_back`: the plan is a draft whose latest decision is a rejection.
    * `requirements_count`: the day's contacts needed (`PlanningSetup.demand_days/3`, as Setup's
      demand), 0 when there's nothing to plan.
    * `first_window_at`: the earliest window start in the day among those needs (U61), nil when
      there are none.

  Plans come from one list read of the range's days (newest first, capped at 100), grouped by their
  window's day.
  """

  alias Cadence.ContactPlanning.{ContactPlanOverview, PlanningSetup}
  alias Cadence.ContactPlanning.ContactPlanOverview.DayFacts

  @max_days 14

  @spec load(binary(), binary(), Date.t(), Date.t()) ::
          {:ok, [map()]} | {:error, {:invalid_params, map()}}
  def load(org, mission, %Date{} = from, %Date{} = to) do
    span = Date.diff(to, from) + 1

    if span in 1..@max_days do
      days = Enum.map(0..(span - 1), &Date.add(from, &1))
      demand = PlanningSetup.demand_days(org, mission, days)

      by_day =
        org
        |> ContactPlanOverview.list(mission, %{from: from, until: to})
        |> Enum.filter(&(&1.repair_of == nil and &1.window.from != nil))
        |> Enum.group_by(&DateTime.to_date(&1.window.from))

      plans = Enum.map(days, &plan_of_day(Map.get(by_day, &1, [])))
      ids = for plan when plan != nil <- plans, do: plan.id
      # Each fact of the strip's plans in one statement, not one read per day.
      counts = DayFacts.execution_counts(org, mission, ids)

      rejected =
        DayFacts.rejected(org, mission, for(%{state: :draft, id: id} <- plans, do: id))

      {:ok,
       Enum.zip_with(days, plans, fn day, plan ->
         day_demand = Map.fetch!(demand, day)

         %{
           day: day,
           plan: plan,
           execution: plan && Map.get(counts, plan.id),
           sent_back: plan != nil and MapSet.member?(rejected, plan.id),
           requirements_count: day_demand.contacts_needed,
           first_window_at: day_demand.first_window_at
         }
       end)}
    else
      {:error, {:invalid_params, %{to: "Ask for 1 to #{@max_days} days, from on or before to"}}}
    end
  end

  # The console's planOfDay: the current plan, else the newest if it's a superseded draft.
  defp plan_of_day(plans) do
    case Enum.find(plans, &(&1.state not in [:superseded, :canceled])) do
      nil ->
        case plans do
          [%{state: :superseded, superseded: %{}} = newest | _] -> newest
          _none -> nil
        end

      current ->
        current
    end
  end
end
