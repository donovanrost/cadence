defmodule Cadence.GroundNetwork.ProviderDeliveryCredentials.Contracts.CredentialGeneration do
  @moduledoc """
  One certificate generation of a delivery credential, as the inbound listener reads it.

  `state` is the stored lifecycle word (`"current"`, `"previous"` or `"revoked"`). A revoked
  generation is listed while its certificate has not yet expired, so a listener can name it as
  revoked rather than unknown.
  """

  @type t :: %__MODULE__{
          fingerprint: binary(),
          generation: pos_integer(),
          state: binary(),
          expires_at: DateTime.t() | nil,
          overlap_ends_at: DateTime.t() | nil
        }

  @enforce_keys [:fingerprint, :generation, :state, :expires_at, :overlap_ends_at]
  defstruct @enforce_keys

  @doc """
  The instant a generation stops being accepted, or nil when it is not live: a current generation
  until its certificate expires, a previous one until its certificate expires or its overlap
  window ends, whichever is first. A generation with no known end is not live.
  """
  @spec valid_until(t()) :: DateTime.t() | nil
  def valid_until(%__MODULE__{state: "current", expires_at: %DateTime{} = expires}), do: expires

  def valid_until(%__MODULE__{
        state: "previous",
        expires_at: %DateTime{} = expires,
        overlap_ends_at: %DateTime{} = cutoff
      }),
      do: Enum.min([expires, cutoff], DateTime)

  def valid_until(%__MODULE__{}), do: nil

  @doc "Whether the generation is accepted at `now`."
  @spec live?(t(), DateTime.t()) :: boolean()
  def live?(%__MODULE__{} = generation, %DateTime{} = now) do
    case valid_until(generation) do
      %DateTime{} = until -> DateTime.after?(until, now)
      nil -> false
    end
  end
end
