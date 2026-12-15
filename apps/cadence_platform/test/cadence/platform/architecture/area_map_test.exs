defmodule Cadence.Platform.Architecture.AreaMapTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.AreaMap

  @repo_root Path.expand("../../../../../..", __DIR__)

  test "the checked-in map has only valid entries" do
    map = AreaMap.load!(@repo_root)
    assert map_size(map) > 300
    assert AreaMap.invalid_entries(map) == []
  end

  test "every area has a direction row, and platform depends on nothing" do
    for area <- AreaMap.areas(), do: assert(is_list(AreaMap.allowed(area)))
    assert AreaMap.allowed(:platform) == []
    assert AreaMap.allowed(:workspace) == AreaMap.areas()
  end

  test "invalid entries are named" do
    assert [message] = AreaMap.invalid_entries(%{"Control.X" => {:nowhere, :runtime}})
    assert message =~ "Control.X"
    assert AreaMap.invalid_entries(%{"Control.X" => {:fleet, :runtime}}) == []
    assert [_] = AreaMap.invalid_entries(:nope)
  end
end
