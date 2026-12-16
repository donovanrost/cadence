defmodule Cadence.GroundNetwork.Ephemeris.Contracts.Pairs do
  @moduledoc """
  The provider ephemeris pairs the upload run acts on. The statement joins routing, provider,
  source endpoint, element set and outcome tables of several features, so a feature with the `read`
  role implements it (`EphemerisViews.Pairs`; only a read feature may read another feature's tables,
  and a read feature is not referenced by a non-read one) and `Cadence.GroundNetwork.Ephemeris` calls
  it through config.

  Inversion (DEC-SP-4): config :cadence_ground_network, :ephemeris_pairs
  """

  @callback buckets(String.t(), String.t()) :: %{String.t() => %{String.t() => integer()}}
  @callback pending(pos_integer()) :: [{String.t(), String.t(), String.t(), String.t()}]
  @callback bound_pairs(String.t(), String.t(), [String.t()]) :: %{
              {String.t(), String.t()} => map()
            }
end
