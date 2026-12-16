defmodule Cadence.Contribution.Maps do
  @moduledoc """
  Map helpers the contribution types share.

  `maybe_put/3` is the same two-clause helper as `Cadence.Platform.Params.maybe_put/3`; a library
  cannot depend on Platform, so the contribution contracts carry their own copy.
  """

  @doc "Puts `value` under `key`, unless it is `nil`."
  @spec maybe_put(map(), term(), term()) :: map()
  def maybe_put(map, _key, nil), do: map
  def maybe_put(map, key, value), do: Map.put(map, key, value)
end
