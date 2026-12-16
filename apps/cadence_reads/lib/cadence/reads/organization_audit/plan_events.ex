defmodule Cadence.Reads.OrganizationAudit.PlanEvents do
  @moduledoc """
  Contact plan approval decisions for the organization audit (`kind: "contacts"`): "Approved
  contact plan v3". Owned by Contact planning (`Management.ContactPlanning`). Every plan, every
  decision; `ContactPlanning` has no "since", so the projection drops the older ones.
  """

  @behaviour Cadence.Reads.OrganizationAudit.Contracts.Source

  alias Cadence.Management.ContactPlanning, as: PlanRecords
  alias Cadence.Reads.OrganizationAudit.Event

  @impl true
  def entries_since(organization_id, {:mission, mission_id}, _since) do
    organization_id
    |> PlanRecords.list_plans(mission_id)
    |> Enum.flat_map(fn {plan, _version} ->
      organization_id
      |> PlanRecords.list_plan_approvals(mission_id, plan.contact_plan_id)
      |> Enum.map(&event(plan, &1))
    end)
  end

  def entries_since(_organization_id, :organization, _since), do: []

  defp event(plan, approval) do
    Event.new(
      "contacts",
      approval.decided_at,
      Event.actor(approval.actor_document) ||
        %{kind: to_string(approval.actor_kind), id: approval.actor_id, name: nil},
      "#{verb(approval.decision)} contact plan v#{approval.contact_plan_version}",
      target: %{kind: "contact_plan", id: plan.contact_plan_id, label: "Contact plan"},
      reason: approval.reason
    )
  end

  defp verb(:approved), do: "Approved"
  defp verb(:rejected), do: "Rejected"
  defp verb(decision), do: decision |> to_string() |> String.capitalize()
end
