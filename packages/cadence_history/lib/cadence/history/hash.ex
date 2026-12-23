defmodule Cadence.History.Hash do
  @moduledoc """
  Deterministic ids and draws for the history recipe.

  Everything the recipe decides (an id, a jitter, an outcome) is a function of the profile seed and the
  row's natural key, so the same profile and context give byte-identical rows on every run.
  """

  @doc "A 64-bit unsigned integer from the seed and a list of key parts."
  @spec int(integer(), [term()]) :: non_neg_integer()
  def int(seed, parts) do
    <<n::unsigned-64, _rest::binary>> = digest(seed, parts)
    n
  end

  @doc "A float in `[0, 1)` from the seed and a list of key parts."
  @spec unit(integer(), [term()]) :: float()
  def unit(seed, parts), do: int(seed, parts) / 18_446_744_073_709_551_616

  @doc "An integer in `[0, bound)`."
  @spec below(integer(), [term()], pos_integer()) :: non_neg_integer()
  def below(seed, parts, bound), do: rem(int(seed, parts), bound)

  @doc "An id `prefix_<24 hex>` from the key parts. The seed is part of the key."
  @spec id(binary(), integer(), [term()]) :: binary()
  def id(prefix, seed, parts) do
    <<head::binary-size(12), _rest::binary>> = digest(seed, [prefix | parts])
    prefix <> "_" <> Base.encode16(head, case: :lower)
  end

  @doc "Picks the key of `weights` (a `%{key => weight}` map) for a unit draw, in key order."
  @spec pick(%{term() => number()}, float()) :: term()
  def pick(weights, draw) do
    entries = Enum.sort(weights)
    total = entries |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    target = draw * total

    {key, _acc} =
      Enum.reduce_while(entries, {nil, 0.0}, fn {key, weight}, {_last, acc} ->
        acc = acc + weight
        if target < acc, do: {:halt, {key, acc}}, else: {:cont, {key, acc}}
      end)

    key
  end

  defp digest(seed, parts) do
    :crypto.hash(:sha256, :erlang.term_to_binary({seed, parts}, [:deterministic]))
  end
end
