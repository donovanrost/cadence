defmodule Cadence.Telemetry.AuditSources.AlarmEvents do
  @moduledoc """
  People acknowledging, assigning, handing off and annotating alarm episodes, for the organization
  audit (`kind: "alarms"`). Owned by Telemetry (`Data.Alarms`); every action since `since`.
  """

  @behaviour Cadence.Contribution.Audit.Source

  alias Cadence.Contribution.Audit.Event
  alias Cadence.Telemetry.Alarms

  @epoch ~U[2000-01-01 00:00:00Z]

  @impl true
  def entries_since(organization_id, {:missions, mission_ids}, since) do
    organization_id
    |> Alarms.list_actions_many(mission_ids, since || @epoch, DateTime.utc_now())
    |> Enum.map(&event/1)
  end

  def entries_since(_organization_id, :organization, _since), do: []

  defp event(action) do
    point = action.point_name || "an alarm"

    Event.new("alarms", action.at, Event.actor(action.actor), "#{verb(action.kind)} #{point}",
      mission_id: action.mission_id,
      target: %{kind: "alarm", id: action.episode_id, label: point},
      reason: (action.payload || %{})["note"]
    )
  end

  defp verb("acknowledged"), do: "Acknowledged"
  defp verb("assigned"), do: "Assigned"
  defp verb("unassigned"), do: "Unassigned"
  defp verb("handed_off"), do: "Handed off"
  defp verb("note"), do: "Added a note to"
end
