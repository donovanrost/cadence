defmodule Cadence.Contribution.MapsTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Contribution.Maps

  test "maybe_put skips nil and puts everything else" do
    assert Maps.maybe_put(%{a: 1}, :b, nil) == %{a: 1}
    assert Maps.maybe_put(%{a: 1}, :b, false) == %{a: 1, b: false}
    assert Maps.maybe_put(%{a: 1}, :a, 2) == %{a: 2}
  end
end
