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
    assert [message] = AreaMap.invalid_entries(%{"Fleet.X" => {:nowhere, :runtime}})
    assert message =~ "Fleet.X"
    assert AreaMap.invalid_entries(%{"Fleet.X" => {:fleet, :runtime}}) == []
    assert [_] = AreaMap.invalid_entries(:nope)
  end

  test "a key in an area namespace must be mapped to that area" do
    assert [message] = AreaMap.invalid_entries(%{"Fleet.A" => {:contacts, :authoring}})
    assert message =~ "Fleet namespace but mapped to contacts"
    assert AreaMap.invalid_entries(%{"Fleet.A" => {:fleet, :authoring}}) == []
    # Platform is also a layer: its namespace may hold the Attention contract until E2
    assert AreaMap.invalid_entries(%{"Platform.Attention" => {:attention, :platform}}) == []
  end

  test "an entry is {area, role}; a third element is not valid" do
    assert AreaMap.area_role({:fleet, :authoring}) == {:fleet, :authoring}
    assert [_] = AreaMap.invalid_entries(%{"Fleet.A" => {:fleet, :authoring, "Fleet.A"}})
    assert [_] = AreaMap.invalid_entries(%{"Fleet.A" => {:wiring, :orchestration}})
  end

  test "ADR-026 section 2 as amended by X0" do
    assert :telemetry in AreaMap.allowed(:commanding)
    refute :commanding in AreaMap.allowed(:telemetry)
    assert :data_connections in AreaMap.allowed(:contacts)
    refute :contacts in AreaMap.allowed(:data_connections)
  end
end
