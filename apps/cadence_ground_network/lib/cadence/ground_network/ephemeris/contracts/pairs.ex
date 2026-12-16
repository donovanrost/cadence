defmodule Cadence.GroundNetwork.Ephemeris.Contracts.Pairs do
  @moduledoc """
  The provider ephemeris pairs Control acts on. The statement joins routing, provider, source
  endpoint, element set and outcome tables of several features, so Reads implements it (Reads may
  read any table) and Control calls it through config.

  Inversion (DEC-SP-4): config :cadence_control, :ephemeris_pairs
  """

  @callback buckets(String.t(), String.t()) :: %{String.t() => %{String.t() => integer()}}
  @callback pending(pos_integer()) :: [{String.t(), String.t(), String.t(), String.t()}]
  @callback bound_pairs(String.t(), String.t(), [String.t()]) :: %{
              {String.t(), String.t()} => map()
            }
end
