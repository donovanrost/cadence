defmodule Cadence.MissionRuntime.ProviderAdapters.Contracts.ListenerAuthorizationApplied do
  @moduledoc """
  Observation: what a listener adapter did with an `UpdateListenerAuthorization`.

  `effect` is `:installed` (a new basis), `:renewed` (the same basis, lease restarted),
  `:ignored_older` (an older `issued_at` than the held one; the adapter keeps what it holds) or
  `:rejected_mismatch` (an authorization for another binding or credential; nothing changed).
  `listener` is `:open`, or `:closed_replaced` when a `:mode_mismatch` verdict closed the
  adapter's listener.
  """

  @type effect :: :installed | :renewed | :ignored_older | :rejected_mismatch

  @type t :: %__MODULE__{
          request_id: binary(),
          content_sha256: binary(),
          issued_at: DateTime.t(),
          applied_at: DateTime.t(),
          effect: effect(),
          listener: :open | :closed_replaced
        }

  @enforce_keys [:request_id, :content_sha256, :issued_at, :applied_at, :effect, :listener]
  defstruct @enforce_keys
end
