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

  test "targets are validated against the area's namespace" do
    ok = %{
      "Management.A" => {:fleet, :authoring, "Fleet.A"},
      "Control.Supervisor" => {:wiring, :orchestration, :dissolve},
      "Fleet.B" => {:fleet, :authoring}
    }

    assert AreaMap.invalid_entries(ok) == []

    assert [_] = AreaMap.invalid_entries(%{"Management.A" => {:fleet, :authoring, "Contacts.A"}})
    assert [_] = AreaMap.invalid_entries(%{"Management.A" => {:fleet, :authoring, "Fleet.A.B"}})
    assert [_] = AreaMap.invalid_entries(%{"Management.A" => {:fleet, :authoring, :dissolve}})
    assert [_] = AreaMap.invalid_entries(%{"Management.A" => {:wiring, :authoring, "Fleet.A"}})
    assert [_] = AreaMap.invalid_entries(%{"Management.A" => {:fleet, :authoring, :nope}})
  end

  test "targets are unique" do
    map = %{
      "Management.A" => {:fleet, :authoring, "Fleet.Same"},
      "Control.B" => {:fleet, :orchestration, "Fleet.Same"}
    }

    assert [message] = AreaMap.invalid_entries(map)
    assert message =~ "targets must be unique" and message =~ "Control.B, Management.A"
  end

  test "a key in an area namespace must be mapped to that area" do
    assert [message] = AreaMap.invalid_entries(%{"Fleet.A" => {:contacts, :authoring}})
    assert message =~ "Fleet namespace but mapped to contacts"
    assert AreaMap.invalid_entries(%{"Fleet.A" => {:fleet, :authoring}}) == []
    # Platform is also a layer: its namespace may hold the Attention contract until E2
    assert AreaMap.invalid_entries(%{"Platform.Attention" => {:attention, :platform}}) == []
  end

  test "pending entries and wiring features are listed" do
    map = %{
      "Management.A" => {:fleet, :authoring, "Fleet.A"},
      "Fleet.B" => {:fleet, :authoring},
      "Control.Supervisor" => {:wiring, :orchestration, :dissolve}
    }

    assert AreaMap.pending(map) == ["Control.Supervisor", "Management.A"]
    assert AreaMap.wiring_features(map) == ["Control.Supervisor"]
    assert AreaMap.target(Map.fetch!(map, "Fleet.B")) == nil
    assert AreaMap.area_role(Map.fetch!(map, "Management.A")) == {:fleet, :authoring}
  end

  test "ADR-026 section 2 as amended by X0" do
    assert :telemetry in AreaMap.allowed(:commanding)
    refute :commanding in AreaMap.allowed(:telemetry)
    assert :data_connections in AreaMap.allowed(:contacts)
    refute :contacts in AreaMap.allowed(:data_connections)
  end

  test "every real feature has a target of its area's namespace until its node moves it" do
    map = AreaMap.load!(@repo_root)

    for {key, entry} <- map, target = AreaMap.target(entry), is_binary(target) do
      {area, _role} = AreaMap.area_role(entry)
      assert String.starts_with?(target, AreaMap.namespace(area) <> "."), key
    end

    assert Enum.sort(AreaMap.wiring_features(map)) == ~w(Control.Application Control.Supervisor)
  end

  test "the strict ratchet is read from the policy file" do
    assert AreaMap.strict_areas(@repo_root) == [
             :mission_runtime,
             :attention,
             :models,
             :fleet,
             :data_connections,
             :ground_network,
             :contacts,
             :contact_planning,
             :telemetry,
             :commanding,
             :workspace
           ]

    assert AreaMap.strict_areas("/nonexistent") == []
  end
end
