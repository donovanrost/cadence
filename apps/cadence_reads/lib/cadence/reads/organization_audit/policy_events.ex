defmodule Cadence.Reads.OrganizationAudit.PolicyEvents do
  @moduledoc """
  A mission's fleet planning policy changes for the organization audit (`kind: "contacts"`):
  each saved version ("Proposed planning policy v4", the saver's `reason`, lead 11-14) and each
  decision on one ("Approved planning policy v4", the decision's reason). Target `{kind:
  "planning_policy", id, label: "Planning policy"}`; actors are users (names filled later).
  """

  @behaviour Cadence.Reads.OrganizationAudit.Contracts.Source

  import Ecto.Query

  alias Cadence.Management.PlanningPolicies
  alias Cadence.Management.PlanningPolicies.Store.FleetPlanningPolicyVersionRow
  alias Cadence.Platform.Repo

  @impl true
  def entries_since(organization_id, {:mission, mission_id}, _since),
    do: list(organization_id, mission_id)

  def entries_since(_organization_id, :organization, _since), do: []

  defp list(organization_id, mission_id) do
    case PlanningPolicies.fetch_policy(organization_id, mission_id) do
      {:ok, policy, _current} ->
        id = policy.fleet_planning_policy_id

        Enum.map(
          list_versions(organization_id, mission_id, id),
          &proposed(&1, id)
        ) ++
          Enum.map(
            PlanningPolicies.list_policy_approvals(organization_id, mission_id, id),
            &decided(&1, id)
          )

      {:error, _none} ->
        []
    end
  end

  defp proposed(version, id) do
    event(
      id,
      "proposed:#{version.version}",
      version.created_at,
      version.created_by,
      "Proposed planning policy v#{version.version}",
      version.reason
    )
  end

  defp decided(approval, id) do
    verb = if approval.decision in [:approved, "approved"], do: "Approved", else: "Rejected"

    event(
      id,
      "#{approval.decision}:#{approval.fleet_planning_policy_version}",
      approval.decided_at,
      approval.actor_user_id,
      "#{verb} planning policy v#{approval.fleet_planning_policy_version}",
      approval.reason
    )
  end

  defp event(policy_id, key, at, actor_id, action, reason) do
    %{
      id: "contacts:planning_policy:#{policy_id}:#{key}",
      at: at,
      actor: if(is_binary(actor_id), do: %{kind: "user", id: actor_id, name: nil}),
      kind: "contacts",
      action: action,
      target: %{kind: "planning_policy", id: policy_id, label: "Planning policy"},
      mission: nil,
      reason: reason
    }
  end

  # Moved here from the policy store (Z1-S5c): only this audit asks, and Reads may read its rows.
  defp list_versions(organization_id, mission_id, policy_id) do
    FleetPlanningPolicyVersionRow
    |> where(
      [version],
      version.organization_id == ^organization_id and version.mission_id == ^mission_id and
        version.fleet_planning_policy_id == ^policy_id
    )
    |> order_by([version], desc: version.version)
    |> Repo.all()
    |> Enum.map(&FleetPlanningPolicyVersionRow.to_domain/1)
  end
end
