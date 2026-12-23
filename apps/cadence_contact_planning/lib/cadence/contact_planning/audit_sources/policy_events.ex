defmodule Cadence.ContactPlanning.AuditSources.PolicyEvents do
  @moduledoc """
  A mission's fleet planning policy changes for the organization audit (`kind: "contacts"`):
  each saved version ("Proposed planning policy v4", the saver's `reason`, lead 11-14) and each
  decision on one ("Approved planning policy v4", the decision's reason). Target `{kind:
  "planning_policy", id, label: "Planning policy"}`; actors are users (names filled later).
  """

  @behaviour Cadence.Contribution.Audit.Source

  import Ecto.Query

  alias Cadence.ContactPlanning.PlanningPolicies
  alias Cadence.ContactPlanning.PlanningPolicies.Store.FleetPlanningPolicyVersionRow
  alias Cadence.Platform.Repo

  @impl true
  def entries_since(organization_id, {:missions, mission_ids}, since) do
    versions = list_versions(organization_id, mission_ids, since)
    approvals = PlanningPolicies.list_policy_approvals_many(organization_id, mission_ids, since)

    Enum.map(versions, &proposed/1) ++ Enum.map(approvals, &decided/1)
  end

  def entries_since(_organization_id, :organization, _since), do: []

  defp proposed(version) do
    event(
      version.mission_id,
      version.fleet_planning_policy_id,
      "proposed:#{version.version}",
      version.created_at,
      version.created_by,
      "Proposed planning policy v#{version.version}",
      version.reason
    )
  end

  defp decided(approval) do
    verb = if approval.decision in [:approved, "approved"], do: "Approved", else: "Rejected"

    event(
      approval.mission_id,
      approval.fleet_planning_policy_id,
      "#{approval.decision}:#{approval.fleet_planning_policy_version}",
      approval.decided_at,
      approval.actor_user_id,
      "#{verb} planning policy v#{approval.fleet_planning_policy_version}",
      approval.reason
    )
  end

  defp event(mission_id, policy_id, key, at, actor_id, action, reason) do
    %{
      id: "contacts:planning_policy:#{policy_id}:#{key}",
      at: at,
      actor: if(is_binary(actor_id), do: %{kind: "user", id: actor_id, name: nil}),
      kind: "contacts",
      action: action,
      target: %{kind: "planning_policy", id: policy_id, label: "Planning policy"},
      mission: nil,
      mission_id: mission_id,
      reason: reason
    }
  end

  # Moved here from the policy store (Z1-S5c): only this audit asks, and Reads may read its rows.
  # One statement for every mission, newest version first within a mission.
  defp list_versions(_organization_id, [], _since), do: []

  defp list_versions(organization_id, mission_ids, since) do
    FleetPlanningPolicyVersionRow
    |> where(
      [version],
      version.organization_id == ^organization_id and version.mission_id in ^mission_ids
    )
    |> then(fn query ->
      if since, do: where(query, [version], version.created_at >= ^since), else: query
    end)
    |> order_by([version], asc: version.mission_id, desc: version.version)
    |> Repo.all()
    |> Enum.map(&FleetPlanningPolicyVersionRow.to_domain/1)
  end
end
