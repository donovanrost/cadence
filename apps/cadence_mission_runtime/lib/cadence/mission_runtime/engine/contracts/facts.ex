defmodule Cadence.MissionRuntime.Engine.Contracts.Facts do
  @moduledoc "Public data-plane fact publisher."

  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRefused
  alias Cadence.Platform.EventBus

  @topic {:cadence, :runtime, :facts}

  @spec subscribe(GenServer.server()) :: :ok
  def subscribe(subscriber \\ self()), do: subscribe(EventBus, subscriber)

  @spec subscribe(EventBus.server(), GenServer.server()) :: :ok
  def subscribe(event_bus, subscriber), do: EventBus.subscribe(event_bus, @topic, subscriber)

  @spec publish(term()) :: :ok
  def publish(fact), do: publish(EventBus, fact)

  @spec publish(EventBus.server(), term()) :: :ok
  def publish(event_bus, fact), do: EventBus.publish(event_bus, @topic, fact)

  @doc """
  Subscribes to the SCID refusals of one mission (`Cadence.MissionRuntime.Protocol.Contracts.ScidRefused`), on
  a topic of their own: they are the one runtime fact a single mission's control reads, so no
  mission's owner sees the rest of the runtime's facts for them.
  """
  @spec subscribe_scid_refused(binary()) :: :ok
  def subscribe_scid_refused(mission_id), do: subscribe_scid_refused(EventBus, mission_id, self())

  @spec subscribe_scid_refused(EventBus.server(), binary(), GenServer.server()) :: :ok
  def subscribe_scid_refused(event_bus, mission_id, subscriber),
    do: EventBus.subscribe(event_bus, scid_refused_topic(mission_id), subscriber)

  @spec publish_scid_refused(ScidRefused.t()) :: :ok
  def publish_scid_refused(%ScidRefused{} = refused), do: publish_scid_refused(EventBus, refused)

  @spec publish_scid_refused(EventBus.server(), ScidRefused.t()) :: :ok
  def publish_scid_refused(event_bus, %ScidRefused{} = refused),
    do: EventBus.publish(event_bus, scid_refused_topic(refused.mission_id), refused)

  defp scid_refused_topic(mission_id), do: {:cadence, :runtime, :scid_refused, mission_id}
end
