defmodule Cadence.ContactPlanning.ContactPlanOverview.DayFacts do
  @moduledoc """
  What the days strip needs of its plans beyond the plan list, each in one statement for every
  plan of the strip, however many days it asks for:

    * `execution_counts/3`: each approved plan's bookings by how far they got (confirmed,
      uncertain, requested), from its approved version's execution items;
    * `rejected/3`: which of the plans' current versions were last sent back.
  """

  import Ecto.Query

  alias Cadence.ContactPlanning.Planner.Store.ContactPlanExecutionItemRow
  alias Cadence.ContactPlanning.Plans.Store.{ContactPlanApprovalRow, ContactPlanRow}
  alias Cadence.Platform.Repo

  @doc """
  `%{plan_id => %{requested, confirmed, uncertain}}` for the plans that have execution items on
  their approved version (the counts `PlanConfirmation` summarizes: `requested` excludes skipped
  items). A plan with no items is absent.
  """
  @spec execution_counts(binary(), binary(), [binary()]) :: %{binary() => map()}
  def execution_counts(_organization_id, _mission_id, []), do: %{}

  def execution_counts(organization_id, mission_id, plan_ids) do
    from(plan in ContactPlanRow,
      join: item in ContactPlanExecutionItemRow,
      on:
        item.organization_id == plan.organization_id and item.mission_id == plan.mission_id and
          item.contact_plan_id == plan.contact_plan_id and
          item.contact_plan_version == plan.approved_version,
      where:
        plan.organization_id == ^organization_id and plan.mission_id == ^mission_id and
          plan.contact_plan_id in ^plan_ids,
      group_by: plan.contact_plan_id,
      select:
        {plan.contact_plan_id,
         %{
           requested: filter(count(), item.lifecycle_state != "skipped"),
           confirmed: filter(count(), item.lifecycle_state == "reserved"),
           uncertain: filter(count(), item.lifecycle_state == "uncertain")
         }}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  The ids among `plan_ids` whose latest decision on the plan's current version is a rejection
  (the plan was sent back).
  """
  @spec rejected(binary(), binary(), [binary()]) :: MapSet.t()
  def rejected(_organization_id, _mission_id, []), do: MapSet.new()

  def rejected(organization_id, mission_id, plan_ids) do
    from(approval in ContactPlanApprovalRow,
      join: plan in ContactPlanRow,
      on:
        plan.organization_id == approval.organization_id and
          plan.mission_id == approval.mission_id and
          plan.contact_plan_id == approval.contact_plan_id and
          plan.current_version == approval.contact_plan_version,
      where:
        approval.organization_id == ^organization_id and approval.mission_id == ^mission_id and
          approval.contact_plan_id in ^plan_ids,
      distinct: approval.contact_plan_id,
      order_by: [asc: approval.contact_plan_id, desc: approval.decided_at],
      select: {approval.contact_plan_id, approval.decision}
    )
    |> Repo.all()
    |> Enum.filter(fn {_id, decision} -> decision == "rejected" end)
    |> MapSet.new(fn {id, _decision} -> id end)
  end
end
