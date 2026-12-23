defmodule Cadence.ContactPlanning.PlanningPolicies do
  @moduledoc """
  The standing authority and limits a planner works under: fleet planning policies and the
  automation grants that let a service identity act on a plan. Management's authored intent.

  This is the feature's surface for other layers. The console's policy and grant workflows are the
  functions below, each the existing workflow function under a use-case name. Who may approve a
  grant, what a grant permits and the two-person rules are decided inside the feature and are not
  changed by this module. Everything else in the feature is internal.
  """

  alias Cadence.ContactPlanning.PlanningPolicies.{
    AutomationGrants,
    FleetPlanningPolicies,
    PlanningGrantDecisions,
    PlanningGrants,
    PlanningPolicy
  }

  def get_policy(organization_id, mission_id), do: PlanningPolicy.get(organization_id, mission_id)

  def policy_permissions(scope, mission_id), do: PlanningPolicy.permissions(scope, mission_id)

  def save_policy(scope, mission_id, document, expected_version),
    do: PlanningPolicy.save(scope, mission_id, document, expected_version)

  def save_policy(scope, mission_id, document, expected_version, reason),
    do: PlanningPolicy.save(scope, mission_id, document, expected_version, reason)

  def decide_policy(scope, mission_id, number, decision, comment),
    do: PlanningPolicy.decide(scope, mission_id, number, decision, comment)

  def load_grants(scope, mission_id), do: PlanningGrants.load(scope, mission_id)

  def issue_grant(scope, mission_id, params), do: PlanningGrants.issue(scope, mission_id, params)

  def revoke_grant(scope, mission_id, grant_id, params),
    do: PlanningGrants.revoke(scope, mission_id, grant_id, params)

  def approve_grant(scope, mission_id, grant_id, params),
    do: PlanningGrantDecisions.approve(scope, mission_id, grant_id, params)

  def narrow_grant(scope, mission_id, grant_id, params),
    do: PlanningGrantDecisions.narrow(scope, mission_id, grant_id, params)

  def reject_grant(scope, mission_id, grant_id, params),
    do: PlanningGrantDecisions.reject(scope, mission_id, grant_id, params)

  def resume_grant(scope, mission_id, grant_id, params),
    do: PlanningGrantDecisions.resume(scope, mission_id, grant_id, params)

  @doc "Whether an automation grant allows `action` on the evidence given (`AutomationGrants.authorize/6`)."
  def authorize_automation(scope, mission_id, grant_id, action, evidence),
    do: AutomationGrants.authorize(scope, mission_id, grant_id, action, evidence)

  def authorize_automation(scope, mission_id, grant_id, action, evidence, opts),
    do: AutomationGrants.authorize(scope, mission_id, grant_id, action, evidence, opts)

  def fetch_policy(organization_id, mission_id),
    do: FleetPlanningPolicies.fetch(organization_id, mission_id)

  def list_policy_approvals_many(organization_id, mission_ids, since),
    do: FleetPlanningPolicies.list_approvals_many(organization_id, mission_ids, since)

  def list_policy_approvals(organization_id, mission_id, policy_id),
    do: FleetPlanningPolicies.list_approvals(organization_id, mission_id, policy_id)
end
