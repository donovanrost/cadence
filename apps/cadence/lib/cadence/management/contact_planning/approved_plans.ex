defmodule Cadence.Management.ContactPlanning.ApprovedPlans do
  @moduledoc """
  The approved-plan handoff: what control books exactly (the plan, the approved version, the
  decision and the snapshots it left bookable).

  Control calls `fetch/3` to read the handoff of an approved plan and `approve/7` to decide a
  plan and receive the handoff in one step.
  """

  alias Cadence.Management.ContactPlanning.ContactPlanApprovals
  alias Cadence.Management.ContactPlanning.ContactPlans
  alias Cadence.Management.ContactPlanning.Contracts.ApprovedContactPlan
  alias Cadence.Platform.Auth.Contracts.Scope

  @spec fetch(binary(), binary(), binary()) ::
          {:ok, ApprovedContactPlan.t()} | {:error, term()}
  def fetch(organization_id, mission_id, plan_id) do
    with {:ok, plan, _current_version} <- ContactPlans.fetch(organization_id, mission_id, plan_id),
         version when is_integer(version) <- plan.approved_version,
         {:ok, approved_version} <-
           ContactPlans.fetch_version(organization_id, mission_id, plan_id, version),
         %{} = approval <-
           approved_decision(
             ContactPlanApprovals.list(organization_id, mission_id, plan_id),
             approved_version
           ) do
      snapshot_ids =
        ContactPlans.bookable_snapshots(organization_id, mission_id, plan_id, version)
        |> Enum.map(& &1.contact_opportunity_snapshot_id)
        |> without_skipped(approval)

      ApprovedContactPlan.new(plan, approved_version, approval, snapshot_ids)
    else
      nil -> {:error, :approved_contact_plan_not_found}
      _not_approved -> {:error, :contact_plan_not_approved}
    end
  end

  @spec approve(
          Scope.t(),
          binary(),
          binary(),
          pos_integer(),
          binary(),
          binary(),
          keyword()
        ) :: {:ok, ApprovedContactPlan.t()} | {:error, term()}
  def approve(
        %Scope{} = current_scope,
        mission_id,
        plan_id,
        expected_version,
        expected_hash,
        reason,
        opts \\ []
      ) do
    with {:ok, plan, version, approval} <-
           ContactPlanApprovals.approve(
             current_scope,
             mission_id,
             plan_id,
             expected_version,
             expected_hash,
             reason,
             opts
           ) do
      snapshot_ids =
        ContactPlans.bookable_snapshots(
          plan.organization_id,
          plan.mission_id,
          plan.contact_plan_id,
          version.version
        )
        |> Enum.map(& &1.contact_opportunity_snapshot_id)
        |> without_skipped(approval)

      ApprovedContactPlan.new(plan, version, approval, snapshot_ids)
    end
  end

  defp approved_decision(approvals, version) do
    Enum.find(approvals, fn approval ->
      approval.decision == :approved and approval.contact_plan_version == version.version and
        approval.content_sha256 == version.content_sha256
    end)
  end

  # #273: execution books exactly what was approved: the passes the decision left out because
  # their booking window had closed are never requested (ca-security; the director's condition 1).
  defp without_skipped(snapshot_ids, %{skipped: skipped}) when is_list(skipped) do
    left_out = MapSet.new(skipped, & &1["snapshot_id"])
    Enum.reject(snapshot_ids, &MapSet.member?(left_out, &1))
  end

  defp without_skipped(snapshot_ids, _approval), do: snapshot_ids
end
