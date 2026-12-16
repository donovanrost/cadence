defmodule Cadence.MissionRuntime.ProviderAdapters.Contracts.UpdateListenerAuthorization do
  @moduledoc """
  Command: replace or renew the authorization a running listener adapter holds.

  Addressed like the other adapter calls (mission, realized contact, path, provider binding).
  `request_id` is the idempotency key; `causation_id` names the fact that triggered the push, nil
  for a periodic renewal.
  """

  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.ListenerAuthorization

  @type t :: %__MODULE__{
          request_id: binary(),
          causation_id: binary() | nil,
          organization_id: binary(),
          mission_id: binary(),
          realized_contact_id: binary(),
          path_id: binary(),
          provider_binding_id: binary(),
          authorization: ListenerAuthorization.t()
        }

  @enforce_keys [
    :request_id,
    :organization_id,
    :mission_id,
    :realized_contact_id,
    :path_id,
    :provider_binding_id,
    :authorization
  ]
  defstruct @enforce_keys ++ [causation_id: nil]

  @doc "The request id for pushing `authorization` to one binding."
  @spec request_id(ListenerAuthorization.t()) :: binary()
  def request_id(%ListenerAuthorization{} = authorization),
    do:
      "#{authorization.delivery_binding_id}:#{authorization.content_sha256}:" <>
        DateTime.to_iso8601(authorization.issued_at)
end
