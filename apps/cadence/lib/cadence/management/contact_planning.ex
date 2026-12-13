defmodule Cadence.Management.ContactPlanning do
  @moduledoc """
  Contact plans: what operators authored a plan from, its versions, its approvals and the approved
  handoff control executes, and the planning results a plan is built from. Management's authored
  intent and the record of who approved it.

  The requirements, templates and policies a plan rests on are the sibling features
  `Cadence.Management.ContactRequirements` and `Cadence.Management.PlanningPolicies`.

  This module is the feature's surface for other layers. It is the surface planners in control and the console use: the plan store, plan approvals and the
  approved-plan handoff, the planning results a plan is built from, and the read-invalidation
  publisher. The requirements and policies a planner reads come through `planning_basis/3`.
  Who may approve or reject a plan is decided inside the feature and is not changed here.
  """

  alias Cadence.Management.{ApprovedPlans, PlanUpdates, SkippedPasses, StationConflicts}

  alias Cadence.Management.ContactPlanning.{
    ContactPlanApprovals,
    ContactPlans,
    PlanningBasisBuilder,
    PlanningResults
  }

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

  @doc """
  The authored inputs a planner works from: a policy version and requirements, with what has
  drifted from the pins. See `Contracts.PlanningBasis`.
  """
  def planning_basis(organization_id, mission_id, query),
    do: PlanningBasisBuilder.build(organization_id, mission_id, query)

  # Plans.

  def fetch_plan_locked(organization_id, mission_id, plan_id),
    do: ContactPlans.fetch_locked(organization_id, mission_id, plan_id)

  def create_plan(scope, mission_id, attrs), do: ContactPlans.create(scope, mission_id, attrs)

  def create_plan(scope, mission_id, attrs, opts),
    do: ContactPlans.create(scope, mission_id, attrs, opts)

  def new_plan_version(scope, mission_id, plan_id, expected_version, attrs),
    do: ContactPlans.version(scope, mission_id, plan_id, expected_version, attrs)

  def new_plan_version(scope, mission_id, plan_id, expected_version, attrs, opts),
    do: ContactPlans.version(scope, mission_id, plan_id, expected_version, attrs, opts)

  def submit_plan(scope, mission_id, plan_id, expected_version, reason),
    do: ContactPlans.submit(scope, mission_id, plan_id, expected_version, reason)

  def submit_plan(scope, mission_id, plan_id, expected_version, reason, opts),
    do: ContactPlans.submit(scope, mission_id, plan_id, expected_version, reason, opts)

  def selected_snapshots(organization_id, mission_id, plan_id, version),
    do: ContactPlans.selected_snapshots(organization_id, mission_id, plan_id, version)

  def fetch_opportunity_snapshot(organization_id, mission_id, snapshot_id),
    do: ContactPlans.fetch_opportunity_snapshot(organization_id, mission_id, snapshot_id)

  def start_execution_projection(organization_id, mission_id, plan_id, version, attrs),
    do:
      ContactPlans.start_execution_projection(
        organization_id,
        mission_id,
        plan_id,
        version,
        attrs
      )

  def update_execution_projection(
        organization_id,
        mission_id,
        plan_id,
        version,
        from_state,
        to_state,
        attrs
      ),
      do:
        ContactPlans.update_execution_projection(
          organization_id,
          mission_id,
          plan_id,
          version,
          from_state,
          to_state,
          attrs
        )

  # Approvals and the approved-plan handoff.

  def list_plan_approvals(organization_id, mission_id, plan_id),
    do: ContactPlanApprovals.list(organization_id, mission_id, plan_id)

  def plan_separation_required?(mission), do: ContactPlanApprovals.separation_required?(mission)

  def fetch_approved_plan(organization_id, mission_id, plan_id),
    do: ApprovedPlans.fetch(organization_id, mission_id, plan_id)

  def approve_plan(scope, mission_id, plan_id, expected_version, expected_hash, reason),
    do: ApprovedPlans.approve(scope, mission_id, plan_id, expected_version, expected_hash, reason)

  def approve_plan(scope, mission_id, plan_id, expected_version, expected_hash, reason, opts),
    do:
      ApprovedPlans.approve(
        scope,
        mission_id,
        plan_id,
        expected_version,
        expected_hash,
        reason,
        opts
      )

  def describe_skipped_passes(organization_id, mission_id, plan_id, version, now),
    do: SkippedPasses.describe(organization_id, mission_id, plan_id, version, now)

  def station_conflicts(organization_id, mission_id, passes),
    do: StationConflicts.check(organization_id, mission_id, passes)

  # Planning results (the planner's runs, searches and snapshots; plans are built from them).

  def start_planning_run(run), do: PlanningResults.start_run(run)

  def complete_planning_run(run, searches, snapshots, lifecycle_state, completed_at, summary),
    do:
      PlanningResults.complete_run(
        run,
        searches,
        snapshots,
        lifecycle_state,
        completed_at,
        summary
      )

  def fail_planning_run(run, completed_at, summary),
    do: PlanningResults.fail_run(run, completed_at, summary)

  def fetch_planning_run(organization_id, mission_id, run_id),
    do: PlanningResults.fetch_run(organization_id, mission_id, run_id)

  def fetch_planning_runs(organization_id, mission_id, run_ids),
    do: PlanningResults.fetch_runs(organization_id, mission_id, run_ids)

  def list_planning_runs(organization_id, mission_id, requirement_id),
    do: PlanningResults.list_runs(organization_id, mission_id, requirement_id)

  def list_planning_searches(organization_id, mission_id, run_id),
    do: PlanningResults.list_searches(organization_id, mission_id, run_id)

  def list_planning_snapshots(organization_id, mission_id, run_id),
    do: PlanningResults.list_snapshots(organization_id, mission_id, run_id)

  def list_planning_runs_page(organization_id, mission_id, requirement_id, page),
    do: PlanningResults.list_runs_page(organization_id, mission_id, requirement_id, page)

  def list_planning_searches_page(organization_id, mission_id, run_id, page),
    do: PlanningResults.list_searches_page(organization_id, mission_id, run_id, page)

  def list_planning_snapshots_page(organization_id, mission_id, run_id, page),
    do: PlanningResults.list_snapshots_page(organization_id, mission_id, run_id, page)

  def stream_fleet_snapshots(organization_id, mission_id, run_ids),
    do: PlanningResults.stream_fleet_snapshots(organization_id, mission_id, run_ids)

  def planning_run_ids_for_fleet_snapshots(organization_id, mission_id, snapshot_ids),
    do:
      PlanningResults.planning_run_ids_for_fleet_snapshots(
        organization_id,
        mission_id,
        snapshot_ids
      )

  def insert_fleet_entries(entries), do: PlanningResults.insert_fleet_entries(entries)

  # Read invalidation for the console's plan screens.

  def publish_plan_update(result, organization_id, mission_id),
    do: PlanUpdates.published(result, organization_id, mission_id)

  def plan_changed(organization_id, mission_id),
    do: PlanUpdates.changed(organization_id, mission_id)

  def plan_unconfirmed_at(organization_id, mission_id, started_at),
    do: PlanUpdates.when_unconfirmed(organization_id, mission_id, started_at)
end
