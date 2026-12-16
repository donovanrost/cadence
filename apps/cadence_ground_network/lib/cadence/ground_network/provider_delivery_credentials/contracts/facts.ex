defmodule Cadence.GroundNetwork.ProviderDeliveryCredentials.Contracts.Facts do
  @moduledoc """
  Public fact publisher for committed delivery-credential changes.

  Management publishes `{:delivery_credentials_changed, filters}` after a credential is issued,
  rotated or revoked and the write has committed. `filters` carries `:organization_id`,
  `:mission_id`, `:provider_id`, `:delivery_binding_id`, `:credential_ref`, `:change`
  (`:issued`, `:rotated` or `:revoked`) and `:occurred_at`. Subscribers decide what to do (control
  re-derives the binding's listener authorization); management never calls them. The fact is only
  a trigger: a lost delivery is repaired by the subscriber's periodic reconcile.
  """

  alias Cadence.Platform.EventBus

  @topic {:cadence, :delivery_credentials, :facts}

  @type filters :: %{
          required(:organization_id) => binary(),
          required(:mission_id) => binary(),
          required(:provider_id) => binary(),
          required(:delivery_binding_id) => binary(),
          required(:credential_ref) => binary(),
          required(:change) => :issued | :rotated | :revoked,
          required(:occurred_at) => DateTime.t()
        }

  @spec subscribe(GenServer.server()) :: :ok
  def subscribe(subscriber \\ self()), do: subscribe(EventBus, subscriber)

  @spec subscribe(EventBus.server(), GenServer.server()) :: :ok
  def subscribe(event_bus, subscriber), do: EventBus.subscribe(event_bus, @topic, subscriber)

  @doc "Announces that a binding's delivery credential changed."
  @spec publish_changed(filters()) :: :ok
  def publish_changed(filters), do: publish_changed(EventBus, filters)

  @spec publish_changed(EventBus.server(), filters()) :: :ok
  def publish_changed(event_bus, filters) when is_map(filters),
    do: EventBus.publish(event_bus, @topic, {:delivery_credentials_changed, filters})
end
