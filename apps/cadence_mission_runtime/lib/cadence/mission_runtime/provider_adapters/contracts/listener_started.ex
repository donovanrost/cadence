defmodule Cadence.MissionRuntime.ProviderAdapters.Contracts.ListenerStarted do
  @moduledoc """
  Observation: a managed listener adapter has started (first start or a supervisor restart) and
  holds the authorization in `status.held`, or none when its spec carried none or a lapsed one.

  Data publishes it on the platform event bus, one topic per mission, and never waits for an
  answer. Control's per-mission reconciler subscribes and pushes the current authorization for
  that listener at once, so a restarted adapter refuses peers for a round trip rather than until
  the next 30 s tick. Control decides what to push; the observation only says what data holds. A
  lost delivery is repaired by that tick.
  """

  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.ListenerAuthorizationStatus
  alias Cadence.Platform.EventBus

  @enforce_keys [:mission_id, :status]
  defstruct @enforce_keys

  @type t :: %__MODULE__{mission_id: binary(), status: ListenerAuthorizationStatus.t()}

  @doc "Subscribes `subscriber` to the listener starts of one mission."
  @spec subscribe(binary(), GenServer.server()) :: :ok
  def subscribe(mission_id, subscriber \\ self()),
    do: subscribe(EventBus, mission_id, subscriber)

  @spec subscribe(EventBus.server(), binary(), GenServer.server()) :: :ok
  def subscribe(event_bus, mission_id, subscriber),
    do: EventBus.subscribe(event_bus, topic(mission_id), subscriber)

  @doc "Announces a started listener."
  @spec publish(t()) :: :ok
  def publish(%__MODULE__{} = started), do: publish(EventBus, started)

  @spec publish(EventBus.server(), t()) :: :ok
  def publish(event_bus, %__MODULE__{} = started),
    do: EventBus.publish(event_bus, topic(started.mission_id), started)

  defp topic(mission_id), do: {:cadence, :provider_adapters, :listener_started, mission_id}
end
