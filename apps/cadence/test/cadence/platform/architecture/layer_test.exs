defmodule Cadence.Platform.Architecture.LayerTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.{Layer, PlaneMap}

  test "the prefix gives the layer and the feature segment" do
    assert Layer.classify("Cadence.Control.Commanding.Queue", %{}) == :control
    assert Layer.classify("Cadence.Reads.Dashboards", %{}) == :reads
    assert Layer.prefix_feature("Cadence.Management.Contacts.Profile") == "Contacts"
    assert Layer.feature_key("Cadence.Data.Telemetry.Samples") == "Data.Telemetry"
    assert Layer.classify("Cadence.Commanding.Queue", %{}) == nil
  end

  test "composition and web are fixed lists" do
    for module <-
          ~w(Cadence.Application Cadence.ExtensionCatalog Cadence.Smoke.DataSources.X Mix.Tasks.Cadence.Profile) do
      assert Layer.classify(module, %{}) == :composition
    end

    assert Layer.classify("CadenceWeb.ConsoleController", %{}) == :web
    assert Layer.classify("Cadence.Commanding.Runner", %{}) == nil
  end

  test "a MAP row wins over the prefix until the module moves" do
    map =
      PlaneMap.parse("""
      # path\tmodule\tclass_today\ttarget_layer\tnode
      a.ex\tCadence.Management.Settings\tmanagement\tcontrol\tC5
      b.ex\tCadence.Dashboards.Share\tprojections\tdashboards:management\tB0
      c.ex\tCadence.Pure.Thing\tshared\tlibrary\tL2
      """)

    assert Layer.classify("Cadence.Management.Settings", map) == :control
    refute Layer.namespaced?("Cadence.Management.Settings", map)
    # planes:keep-name (synthetic MAP row above names a module that does not exist)
    assert Layer.classify("Cadence.Dashboards.Share", map) == :management
    assert Layer.classify("Cadence.Pure.Thing", map) == :library
    assert Layer.namespaced?("Cadence.Management.NewFeature.Thing", map)
  end

  test "direction table follows ADR-025 section 2" do
    assert Layer.allowed?(:control, :management)
    assert Layer.allowed?(:reads, :data)
    assert Layer.allowed?(:web, :reads)
    refute Layer.allowed?(:management, :data)
    refute Layer.allowed?(:data, :management)
    refute Layer.allowed?(:platform, :control)
    refute Layer.allowed?(:management, :reads)
    refute Layer.allowed?(:library, :platform)
  end

  test "public surface is the top module or Contracts" do
    assert Layer.public_surface?("Cadence.Control.Commanding")
    assert Layer.public_surface?("Cadence.Management.Commanding.Contracts.ApprovedCommand")
    refute Layer.public_surface?("Cadence.Control.Commanding.Queue")
    refute Layer.public_surface?("Cadence.Control")
  end
end
