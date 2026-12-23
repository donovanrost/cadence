defmodule Cadence.DataConnections.AuditSources.DataSourceEvents do
  @moduledoc """
  Data source definition changes for the organization audit (`kind: "data"`). Owned by Data
  connections (`Cadence.DataConnections.DataSourceViews.Inventory`). One grouped read over all the
  missions, newest first, from `since` on (`Inventory.source_events_many/3`).
  """

  @behaviour Cadence.Contribution.Audit.Source

  alias Cadence.Contribution.Audit.Event
  alias Cadence.DataConnections.DataSourceViews.Inventory

  @impl true
  def entries_since(organization_id, {:missions, mission_ids}, since) do
    organization_id
    |> Inventory.source_events_many(mission_ids, since)
    |> Enum.map(&event/1)
  end

  def entries_since(_organization_id, :organization, _since), do: []

  defp event(source_event) do
    Event.new(
      "data",
      source_event.occurred_at,
      Event.user(source_event.actor_id),
      "#{humanize(source_event.event_type)} data source #{source_event.data_source_id}",
      mission_id: source_event.mission_id,
      target: %{
        kind: "data_source",
        id: source_event.data_source_id,
        label: source_event.data_source_id
      }
    )
  end

  defp humanize(value),
    do: value |> to_string() |> String.replace("_", " ") |> String.capitalize()
end
