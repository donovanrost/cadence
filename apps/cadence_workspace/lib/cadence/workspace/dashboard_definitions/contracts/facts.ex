defmodule Cadence.Workspace.DashboardDefinitions.Contracts.Facts do
  @moduledoc """
  Public fact publisher for committed dashboard version transitions.

  Management publishes `{:dashboard_version_changed, filters}` after a dashboard version is
  created, saved, published, reverted, archived, restored or deleted. `filters` is a map with
  `:organization_id`, `:mission_id`, `:dashboard_id`, `:document_version`, `:lifecycle_action` and,
  for a revert, `:source_version`. Readers that cache derived dashboard data subscribe and decide
  what to drop; Management never calls them.
  """

  alias Cadence.Platform.EventBus

  @topic {:cadence, :dashboards, :facts}

  @type filters :: %{
          required(:organization_id) => binary(),
          required(:mission_id) => binary(),
          required(:dashboard_id) => binary(),
          required(:document_version) => pos_integer() | nil,
          required(:lifecycle_action) => atom(),
          optional(:source_version) => pos_integer() | nil
        }

  @spec subscribe(GenServer.server()) :: :ok
  def subscribe(subscriber \\ self()), do: subscribe(EventBus, subscriber)

  @spec subscribe(EventBus.server(), GenServer.server()) :: :ok
  def subscribe(event_bus, subscriber), do: EventBus.subscribe(event_bus, @topic, subscriber)

  @doc "Announces that a dashboard's current version changed."
  @spec publish_version_changed(filters()) :: :ok
  def publish_version_changed(filters), do: publish_version_changed(EventBus, filters)

  @spec publish_version_changed(EventBus.server(), filters()) :: :ok
  def publish_version_changed(event_bus, filters) when is_map(filters),
    do: EventBus.publish(event_bus, @topic, {:dashboard_version_changed, filters})
end
