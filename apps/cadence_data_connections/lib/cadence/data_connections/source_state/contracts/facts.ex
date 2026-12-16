defmodule Cadence.DataConnections.SourceState.Contracts.Facts do
  @moduledoc """
  Public fact publisher for committed source-state transitions: source health changes
  (`Cadence.DataConnections.SourceHealth`) and source watermark advances (`Cadence.DataConnections.SourceWatermarks`).

  Data owns both journals, so it publishes their facts on one topic of its own; the dashboards'
  runtime-fact consumer subscribes to it beside `Cadence.DataConnections.DataSources.Contracts.Facts`,
  which carries definition and binding changes.
  """

  alias Cadence.Platform.EventBus

  @topic {:cadence, :source_state, :facts}

  @spec subscribe(GenServer.server()) :: :ok
  def subscribe(subscriber \\ self()), do: subscribe(EventBus, subscriber)

  @spec subscribe(EventBus.server(), GenServer.server()) :: :ok
  def subscribe(event_bus, subscriber), do: EventBus.subscribe(event_bus, @topic, subscriber)

  @spec publish(term()) :: :ok
  def publish(fact), do: publish(EventBus, fact)

  @spec publish(EventBus.server(), term()) :: :ok
  def publish(event_bus, fact), do: EventBus.publish(event_bus, @topic, fact)
end
