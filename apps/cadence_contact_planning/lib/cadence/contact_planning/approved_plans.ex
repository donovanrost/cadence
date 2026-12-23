defmodule Cadence.ContactPlanning.ApprovedPlans do
  @moduledoc """
  The approved-plan handoff: what control books exactly (the plan, the approved version, the
  decision and the snapshots it left bookable).

  Control calls `fetch/3` to read the handoff of an approved plan and `approve/7` to decide a
  plan and receive the handoff in one step.
  """

  alias Cadence.ContactPlanning.ApprovedPlans.Contracts.ApprovedContactPlan
  alias Cadence.ContactPlanning.Plans.ContactPlanApprovals
  alias Cadence.ContactPlanning.Plans.ContactPlans
  alias Cadence.Platform.Auth.Contracts.Scope

  @doc """
  The approved handoff of a plan. `opts[:records]` is a `%{plan, version}` the caller has read (the
  plan, and a version of it): they are used instead of read again, and the approved version is
  read only when it is not that one.
  """
  @spec fetch(binary(), binary(), binary(), keyword()) ::
          {:ok, ApprovedContactPlan.t()} | {:error, term()}
  def fetch(organization_id, mission_id, plan_id, opts \\ []) do
    records = Keyword.get(opts, :records)

    with {:ok, plan} <- plan(organization_id, mission_id, plan_id, records),
         version when is_integer(version) <- plan.approved_version,
         {:ok, approved_version} <-
           version(organization_id, mission_id, plan_id, version, records),
         %{} = approval <-
           approved_decision(
             ContactPlanApprovals.list(organization_id, mission_id, plan_id),
             approved_version
           ) do
      snapshot_ids =
        organization_id
        |> ContactPlans.bookable_snapshot_ids(mission_id, plan_id, version)
        |> without_skipped(approval)

      ApprovedContactPlan.new(plan, approved_version, approval, snapshot_ids)
    else
      nil -> {:error, :approved_contact_plan_not_found}
      _not_approved -> {:error, :contact_plan_not_approved}
    end
  end

  defp plan(_organization_id, _mission_id, _plan_id, %{plan: plan}), do: {:ok, plan}

  defp plan(organization_id, mission_id, plan_id, nil) do
    with {:ok, plan, _current_version} <- ContactPlans.fetch(organization_id, mission_id, plan_id),
         do: {:ok, plan}
  end

  defp version(_organization_id, _mission_id, _plan_id, number, %{version: %{version: number} = v}),
       do: {:ok, v}

  defp version(organization_id, mission_id, plan_id, number, _records),
    do: ContactPlans.fetch_version(organization_id, mission_id, plan_id, number)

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
        plan.organization_id
        |> ContactPlans.bookable_snapshot_ids(
          plan.mission_id,
          plan.contact_plan_id,
          version.version
        )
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
