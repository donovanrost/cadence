defmodule Cadence.MissionRuntime.ProviderAdapters.Contracts.ListenerAuthorizationStatus do
  @moduledoc """
  Observation: what one running listener adapter holds, the "applied" half of control's
  reconcile.

  `held` is nil until an authorization was installed, else the identity of the held basis and the
  lease time left (0 once it lapsed).
  """

  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.ListenerBinding

  @type held :: %{
          content_sha256: binary(),
          issued_at: DateTime.t(),
          lease_remaining_ms: non_neg_integer()
        }

  @type t :: %__MODULE__{
          realized_contact_id: binary(),
          path_id: binary(),
          provider_binding_id: binary(),
          adapter_key: atom(),
          binding: ListenerBinding.t(),
          held: held() | nil
        }

  @enforce_keys [:realized_contact_id, :path_id, :provider_binding_id, :adapter_key, :binding]
  defstruct @enforce_keys ++ [held: nil]
end
