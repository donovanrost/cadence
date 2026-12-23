defmodule Cadence.ContactPlanning.PlanOfDayTest do
  use ExUnit.Case, async: true

  alias Cadence.ContactPlanning.ContactPlanOverview

  @why %{reason: :template_changed}

  defp row(id, state, opts \\ []),
    do: %{
      id: id,
      state: state,
      superseded: Keyword.get(opts, :superseded),
      repair_of: Keyword.get(opts, :repair_of)
    }

  test "the first plan that is not superseded or canceled" do
    rows = [row("gone", :canceled), row("new", :draft), row("old", :superseded, superseded: @why)]
    assert ContactPlanOverview.plan_of_day(rows).id == "new"
  end

  test "the newest plan when it is a superseded draft that says why" do
    assert ContactPlanOverview.plan_of_day([row("old", :superseded, superseded: @why)]).id ==
             "old"

    assert ContactPlanOverview.plan_of_day([row("old", :superseded)]) == nil
  end

  test "nothing when only canceled plans remain, or none" do
    assert ContactPlanOverview.plan_of_day([row("gone", :canceled)]) == nil
    assert ContactPlanOverview.plan_of_day([]) == nil
  end

  test "never a repair proposal" do
    proposal = row("repair", :draft, repair_of: %{plan: %{id: "booked"}})
    assert ContactPlanOverview.plan_of_day([proposal, row("booked", :reserved)]).id == "booked"
    assert ContactPlanOverview.plan_of_day([proposal]) == nil
  end
end
