defmodule Cadence.ContactPlanning.AuditSources.PlanEvents do
  @moduledoc """
  Contact plan approval decisions for the organization audit (`kind: "contacts"`): "Approved
  contact plan v3". Owned by Contact planning (`ContactPlanning.Plans`). One grouped
  read over every plan of all the missions, from `since` on.
  """

  @behaviour Cadence.Contribution.Audit.Source

  alias Cadence.ContactPlanning.Plans, as: PlanRecords
  alias Cadence.Contribution.Audit.Event

  @impl true
  def entries_since(organization_id, {:missions, mission_ids}, since) do
    organization_id
    |> PlanRecords.list_plan_approvals_many(mission_ids, since)
    |> Enum.map(&event/1)
  end

  def entries_since(_organization_id, :organization, _since), do: []

  defp event(approval) do
    Event.new(
      "contacts",
      approval.decided_at,
      Event.actor(approval.actor_document) ||
        %{kind: to_string(approval.actor_kind), id: approval.actor_id, name: nil},
      "#{verb(approval.decision)} contact plan v#{approval.contact_plan_version}",
      mission_id: approval.mission_id,
      target: %{kind: "contact_plan", id: approval.contact_plan_id, label: "Contact plan"},
      reason: approval.reason
    )
  end

  defp verb(:approved), do: "Approved"
  defp verb(:rejected), do: "Rejected"
  defp verb(decision), do: decision |> to_string() |> String.capitalize()
end
