defmodule Cadence.Management.ContactPlanning do
  @moduledoc """
  Contact plans: what operators authored a plan from, its versions, its approvals and the approved
  handoff control executes, and the planning results a plan is built from. Management's authored
  intent and the record of who approved it.

  The requirements, templates and policies a plan rests on are the sibling features
  `Cadence.Management.ContactRequirements` and `Cadence.Management.PlanningPolicies`.

  This module is the feature's surface for other layers: the plan store, plan approvals and the
  planning results a plan is built from. The requirements and policies a planner reads come
  through `planning_basis/3`. Five helpers that own no rows are features of their own:
  `Management.ApprovedPlans` (the handoff), `Management.PlanUpdates` (read invalidation),
  `Management.PlanSupersession`, `Management.SkippedPasses` and `Management.StationConflicts`.
  Who may approve or reject a plan is decided inside the feature and is not changed here.
  """

  alias Cadence.Management.ContactPlanning.{
    ContactPlanApprovals,
    ContactPlans,
    Contracts.OpportunityCapability,
    PlanningBasisBuilder,
    PlanningResults
  }

  def list_plans(organization_id, mission_id),
    do: ContactPlans.list(organization_id, mission_id)

  def list_plans(organization_id, mission_id, opts),
    do: ContactPlans.list(organization_id, mission_id, opts)

  def fetch_plan(organization_id, mission_id, plan_id),
    do: ContactPlans.fetch(organization_id, mission_id, plan_id)

  def list_plan_versions(organization_id, mission_id, plan_id),
    do: ContactPlans.list_versions(organization_id, mission_id, plan_id)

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

  @doc """
  How long a placed booking may wait for its provider's answer (DECISIONS #52), in milliseconds:
  `config :cadence_management, :provider_confirmation_window_ms` (default 10 minutes).
  """
  @spec confirmation_window_ms() :: pos_integer()
  def confirmation_window_ms,
    do:
      Application.get_env(
        :cadence_management,
        :provider_confirmation_window_ms,
        :timer.minutes(10)
      )

  @doc """
  Whether an execution item has waited past the confirmation window (only `uncertain` items can).
  The window is counted from placement (`started_at`, set when the item is claimed just before
  the provider call), so later provider errors don't restart it. Past it, an `uncertain` item
  reads `unconfirmed` and can be resolved by an operator (#53).

  Options: `:now`, `:confirmation_window_ms` (default `confirmation_window_ms/0`).
  """
  @spec confirmation_overdue?(map(), keyword()) :: boolean()
  def confirmation_overdue?(%{lifecycle_state: :uncertain, started_at: %DateTime{} = at}, opts) do
    cutoff =
      DateTime.add(
        Keyword.get_lazy(opts, :now, &DateTime.utc_now/0),
        -Keyword.get_lazy(opts, :confirmation_window_ms, &confirmation_window_ms/0),
        :millisecond
      )

    DateTime.compare(at, cutoff) == :lt
  end

  def confirmation_overdue?(_item, _opts), do: false

  @doc "Signs an opportunity reservation `payload` with the configured secret; see `Contracts.OpportunityCapability`."
  @spec sign_opportunity(map(), keyword()) :: binary()
  def sign_opportunity(payload, opts \\ []),
    do: OpportunityCapability.sign(payload, opportunity_secret!(), opts)

  @doc "Verifies an opportunity capability `token` against the configured secret."
  @spec verify_opportunity(binary(), keyword()) :: {:ok, map()} | {:error, term()}
  def verify_opportunity(token, opts \\ []),
    do: OpportunityCapability.verify(token, opportunity_secret!(), opts)

  defp opportunity_secret! do
    case Application.get_env(:cadence_management, :opportunity_capability_secret) do
      secret when is_binary(secret) and byte_size(secret) >= 32 -> secret
      _missing_or_short -> raise "Cadence opportunity capability secret is not configured"
    end
  end
end
