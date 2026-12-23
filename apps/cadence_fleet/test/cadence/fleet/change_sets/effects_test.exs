defmodule Cadence.Fleet.ChangeSets.EffectsTest do
  @moduledoc """
  QA-12701 (R130): a preview effect names why a few craft keep their value and counts the rest, so
  its size does not grow with the fleet.
  """
  use ExUnit.Case, async: true

  alias Cadence.Fleet.ChangeSets.{Effects, Limits}

  defp keep(i, code),
    do: %{spacecraft: %{id: "sc-#{i}", name: "Craft #{i}"}, reason: "r", code: code}

  test "a sample of at most the bound, the total and the counts by code" do
    keeps =
      for i <- 1..500,
          do: keep(i, if(rem(i, 5) == 0, do: "framing_governed", else: "catalog_override"))

    effect = Effects.bound(%{changes: 3, keeps: keeps, op_id: "o"})

    assert length(effect.keeps) == Limits.keep_sample()
    assert effect.keeps_total == 500
    assert effect.keeps_by_code == %{"framing_governed" => 100, "catalog_override" => 400}
    assert effect.changes == 3
  end

  test "a small list is kept whole and counted" do
    effect = Effects.bound(%{changes: 0, keeps: [keep(1, nil)]})
    assert effect.keeps_total == 1
    assert effect.keeps_by_code == %{"other" => 1}
    assert length(effect.keeps) == 1
  end

  test "an effect that already counted its keeps is left as it says" do
    effect = Effects.bound(%{changes: 0, keeps: [], keeps_total: 7, keeps_by_code: %{"x" => 7}})
    assert effect.keeps_total == 7
  end
end
