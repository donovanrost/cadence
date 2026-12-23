defmodule Cadence.Workspace.OrganizationAudit.DashboardEvents do
  @moduledoc """
  Dashboard changes for the organization audit (`kind: "config"`, dashboards D3): created
  (version 1 made current), archived and restored, from the dashboard lifecycle events. Named by
  the dashboard's current name; the actor is whoever made the change.
  """

  @behaviour Cadence.Contribution.Audit.Source

  alias Cadence.Workspace.DashboardDefinitions
  alias Cadence.Workspace.DashboardDefinitions.Contracts.LifecycleEvent
  @types [:published, :archived, :restored]

  @impl true
  def entries_since(organization_id, {:missions, mission_ids}, since),
    do: list(organization_id, mission_ids, since)

  def entries_since(_organization_id, :organization, _since), do: []

  defp list(organization_id, mission_ids, since) do
    events =
      organization_id
      |> DashboardDefinitions.list_mission_lifecycle_events(mission_ids, @types, since)
      |> Enum.filter(&shown?/1)

    names = names(organization_id, mission_ids, events)
    Enum.map(events, &event(&1, names))
  end

  # Every save makes a version current; only the first (creation) is an audit line here.
  defp shown?(%LifecycleEvent{event_type: :published, dashboard_version: 1}), do: true
  defp shown?(%LifecycleEvent{event_type: :published}), do: false
  defp shown?(%LifecycleEvent{}), do: true

  defp event(%LifecycleEvent{} = event, names) do
    name = Map.get(names, event.dashboard_id) || event.dashboard_id

    %{
      id: "config:dashboard:#{event.dashboard_lifecycle_event_id}",
      at: event.occurred_at,
      actor: event.actor_id && %{kind: "user", id: event.actor_id, name: nil},
      kind: "config",
      action: "#{verb(event.event_type)} dashboard #{name}",
      target: %{kind: "dashboard", id: event.dashboard_id, label: name},
      mission: nil,
      mission_id: event.mission_id,
      reason: nil
    }
  end

  defp verb(:published), do: "Created"
  defp verb(:archived), do: "Archived"
  defp verb(:restored), do: "Restored"

  defp names(_organization_id, _mission_ids, []), do: %{}

  defp names(organization_id, mission_ids, _events),
    do: DashboardDefinitions.dashboard_names(organization_id, mission_ids)
end
