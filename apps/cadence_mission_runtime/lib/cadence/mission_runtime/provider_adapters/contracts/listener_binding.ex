defmodule Cadence.MissionRuntime.ProviderAdapters.Contracts.ListenerBinding do
  @moduledoc """
  The identity of one listening delivery binding, as the adapter holds it from its start spec.

  Data states it (`Cadence.MissionRuntime.ProviderAdapters.listener_binding/4` for a spec,
  `ListenerAuthorizationStatus` for a running adapter) so that control asks management the right
  question about the right binding, and data accepts an authorization only for this binding.
  """

  @type mode :: :plaintext | :mtls

  @type t :: %__MODULE__{
          organization_id: binary(),
          mission_id: binary(),
          provider_id: binary(),
          delivery_binding_id: binary(),
          credential_ref: binary() | nil,
          host: term(),
          port: term(),
          mode: mode()
        }

  @enforce_keys [
    :organization_id,
    :mission_id,
    :provider_id,
    :delivery_binding_id,
    :credential_ref,
    :host,
    :port,
    :mode
  ]
  defstruct @enforce_keys
end
