defmodule Cadence.Management.ContactPlanning do
  @moduledoc """
  Contact plans: what operators authored a plan from, its versions, its approvals and the approved
  handoff control executes, and the planning results a plan is built from. Management's authored
  intent and the record of who approved it.

  The requirements, templates and policies a plan rests on are the sibling features
  `Cadence.Management.ContactRequirements` and `Cadence.Management.PlanningPolicies`.

  This module is the feature's surface for other layers. It grows as the planner's callers move off
  the feature's internals; today it carries the console's plan reads and the plan rejection.
  Who may approve or reject a plan is decided inside the feature and is not changed here.
  """

  alias Cadence.Management.ContactPlanning.{ContactPlanApprovals, ContactPlans, SkippedPasses}

  def fetch_plan(organization_id, mission_id, plan_id),
    do: ContactPlans.fetch(organization_id, mission_id, plan_id)

  def fetch_plan_version(organization_id, mission_id, plan_id, version),
    do: ContactPlans.fetch_version(organization_id, mission_id, plan_id, version)

  def requirement_uptake(organization_id, mission_id, requirement_ids),
    do: ContactPlans.requirement_uptake(organization_id, mission_id, requirement_ids)

  def reject_plan(scope, mission_id, plan_id, expected_version, expected_hash, reason),
    do:
      ContactPlanApprovals.reject(
        scope,
        mission_id,
        plan_id,
        expected_version,
        expected_hash,
        reason
      )

  def reject_plan(scope, mission_id, plan_id, expected_version, expected_hash, reason, opts),
    do:
      ContactPlanApprovals.reject(
        scope,
        mission_id,
        plan_id,
        expected_version,
        expected_hash,
        reason,
        opts
      )

  def skipped_passes_for_read(organization_id, mission_id, plan_id, version, now),
    do: SkippedPasses.for_read(organization_id, mission_id, plan_id, version, now)
end
