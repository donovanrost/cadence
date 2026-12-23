defmodule Cadence.Fleet.ChangeSets.Effects do
  @moduledoc """
  Bounds a preview effect (QA-12701). A kind's effect names the craft that keep their value and
  why; that list grows with the fleet, not with the ops, and informs rather than gates. The effect
  keeps a sample of `Limits.keep_sample/0`, the full count and the counts by code, so the console
  says "312 craft stay on their version (first 50 shown)" without reading 312 rows.
  """

  alias Cadence.Fleet.ChangeSets.Limits

  @spec bound(map()) :: map()
  def bound(%{keeps: keeps} = effect) when is_list(keeps) do
    effect
    |> Map.put_new(:keeps_total, length(keeps))
    |> Map.put_new(:keeps_by_code, Enum.frequencies_by(keeps, &code/1))
    |> Map.put(:keeps, Enum.take(keeps, Limits.keep_sample()))
  end

  def bound(effect), do: effect

  defp code(%{code: code}) when is_binary(code), do: code
  defp code(_keep), do: "other"
end
