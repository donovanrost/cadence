defmodule Cadence.DataConnections.AuditSources.DataSourceEvents do
  @moduledoc """
  Data source definition changes for the organization audit (`kind: "data"`). Owned by Data
  connections (`Cadence.DataConnections.DataSourceViews.Inventory`). Pages newest first until a
  page reaches back past `since`.
  """

  @behaviour Cadence.Contribution.Audit.Source

  alias Cadence.Contribution.Audit.Event
  alias Cadence.DataConnections.DataSourceViews.Inventory

  @impl true
  def entries_since(organization_id, {:mission, mission_id}, since) do
    organization_id
    |> pages(mission_id, since, 1)
    |> Enum.filter(&(&1.mission_id == mission_id and is_binary(&1.actor_id)))
    |> Enum.map(&event/1)
  end

  def entries_since(_organization_id, :organization, _since), do: []

  defp pages(organization_id, mission_id, since, page) do
    %{entries: entries, has_next: more?} =
      Inventory.source_events(organization_id, mission_id, page, nil)

    if more? and not reaches_back?(List.last(entries), since),
      do: entries ++ pages(organization_id, mission_id, since, page + 1),
      else: entries
  end

  defp reaches_back?(_last, nil), do: false
  defp reaches_back?(nil, _since), do: true

  defp reaches_back?(last, since),
    do: DateTime.compare(Event.to_utc(last.occurred_at), since) == :lt

  defp event(source_event) do
    Event.new(
      "data",
      source_event.occurred_at,
      Event.user(source_event.actor_id),
      "#{humanize(source_event.event_type)} data source #{source_event.data_source_id}",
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
