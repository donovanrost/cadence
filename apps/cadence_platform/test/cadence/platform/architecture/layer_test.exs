defmodule Cadence.Platform.Architecture.LayerTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.Layer

  test "the namespace gives the layer and the feature segment" do
    assert Layer.classify("Cadence.Platform.Repo") == :platform
    assert Layer.classify("Cadence.Commanding.Queue") == :area
    assert Layer.prefix_feature("Cadence.ContactPlanning.PlanUpdates.Profile") == "PlanUpdates"
    assert Layer.feature_key("Cadence.Telemetry.Storage.Samples") == "Telemetry.Storage"
  end

  test "an area namespace classifies as an area and keys its feature like a layer does" do
    assert Layer.classify("Cadence.Fleet.Spacecraft.Store") == :area
    assert Layer.classify("Cadence.MissionRuntime.Engine") == :area
    assert Layer.feature_key("Cadence.Fleet.Spacecraft.Store") == "Fleet.Spacecraft"
    assert Layer.prefix_feature("Cadence.GroundNetwork.Comms") == "Comms"
    assert Layer.public_surface?("Cadence.Fleet.Spacecraft")
    assert Layer.public_surface?("Cadence.Fleet.Spacecraft.Contracts.SpacecraftRef")
    refute Layer.public_surface?("Cadence.Fleet.Spacecraft.Store")
    assert Layer.contracts?("Cadence.Contacts.Bookings.Contracts.X")
    assert Layer.area_namespace?("Telemetry")
    refute Layer.area_namespace?("Platform")
    refute Layer.area_namespace?("Control")
  end

  test "the former plane namespaces are no layer" do
    for module <-
          ~w(Cadence.Control.Queue Cadence.Management.Fleet Cadence.Data.Telemetry Cadence.Reads.Dashboards) do
      assert Layer.classify(module) == nil
      assert Layer.feature_key(module) == nil
    end
  end

  test "the contribution package is a library" do
    assert Layer.classify("Cadence.Contribution.Kind") == :library
    assert Layer.feature_key("Cadence.Contribution.Kind") == nil
  end

  test "composition and web are fixed lists" do
    for module <-
          ~w(Cadence.Application Cadence.ExtensionCatalog Cadence.Smoke.DataSources.X Mix.Tasks.Cadence.Profile) do
      assert Layer.classify(module) == :composition
    end

    assert Layer.classify("CadenceWeb.ConsoleController") == :web
    assert Layer.classify("Cadence.Commanding.Runner") == :area
  end

  test "a module with no layer prefix is unclassified" do
    assert Layer.classify("Cadence.Dashboards.Share") == nil
    assert Layer.classify("Cadence.Pure.Thing") == nil
  end

  test "surface sinks are the areas and Platform, never the console" do
    for layer <- [:platform, :area], do: assert(Layer.surface_sink?(layer))
    for layer <- [:web, :composition, :library, nil], do: refute(Layer.surface_sink?(layer))
  end

  test "direction table: the console above the areas, the areas above Platform" do
    assert Layer.allowed?(:web, :area)
    assert Layer.allowed?(:area, :platform)
    assert Layer.allowed?(:area, :area)
    refute Layer.allowed?(:platform, :area)
    refute Layer.allowed?(:area, :web)
    refute Layer.allowed?(:library, :platform)
  end

  test "public surface is the top module or Contracts" do
    assert Layer.public_surface?("Cadence.Commanding.Queue")
    assert Layer.public_surface?("Cadence.Commanding.Queue.Contracts.ApprovedCommand")
    refute Layer.public_surface?("Cadence.Commanding.Queue.Release")
    refute Layer.public_surface?("Cadence.Commanding")
  end

  test "a runtime plug-in is a Runtime segment under its feature" do
    assert Layer.plug_in?("Cadence.Telemetry.Storage.Runtime.Plugin")
    refute Layer.plug_in?("Cadence.Telemetry.Storage.Storage")
    refute Layer.plug_in?("Cadence.Control.Queue.Runtime.Plugin")
  end
end
