defmodule Cadence.Data.SourceState.Contracts.Facts do
  @moduledoc """
  Public fact publisher for committed source-watermark transitions.

  Data owns the watermark journal, so it publishes its facts on its own topic; the dashboards'
  runtime-fact consumer subscribes to it beside `Cadence.Management.DataSources.Contracts.Facts`.
  """

  alias Cadence.Platform.EventBus

  @topic {:cadence, :source_watermarks, :facts}

  @spec subscribe(GenServer.server()) :: :ok
  def subscribe(subscriber \\ self()), do: subscribe(EventBus, subscriber)

  @spec subscribe(EventBus.server(), GenServer.server()) :: :ok
  def subscribe(event_bus, subscriber), do: EventBus.subscribe(event_bus, @topic, subscriber)

  @spec publish(term()) :: :ok
  def publish(fact), do: publish(EventBus, fact)

  @spec publish(EventBus.server(), term()) :: :ok
  def publish(event_bus, fact), do: EventBus.publish(event_bus, @topic, fact)
end
