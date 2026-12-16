defmodule Cadence.MissionRuntime.ProviderAdapters.Contracts.ListenerLeaf do
  @moduledoc """
  One client certificate generation, reduced to what a handshake needs.

  `state` is `:live` or `:revoked`. For a live leaf `valid_until` is the instant the leaf stops
  being accepted (control computes it from the certificate's expiry and any overlap window); a
  live leaf with no `valid_until` is refused as expired. Data compares the instant with its own
  clock and knows nothing of overlap rules.
  """

  @type t :: %__MODULE__{
          fingerprint: binary(),
          generation: pos_integer(),
          state: :live | :revoked,
          valid_until: DateTime.t() | nil
        }

  @enforce_keys [:fingerprint, :generation, :state]
  defstruct [:fingerprint, :generation, :state, valid_until: nil]
end
