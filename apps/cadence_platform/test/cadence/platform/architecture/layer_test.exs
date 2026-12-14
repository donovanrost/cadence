defmodule Cadence.Platform.Architecture.LayerTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.Layer

  test "the prefix gives the layer and the feature segment" do
    assert Layer.classify("Cadence.Control.Commanding.Queue") == :control
    assert Layer.classify("Cadence.Reads.Dashboards") == :reads
    assert Layer.prefix_feature("Cadence.Management.Contacts.Profile") == "Contacts"
    assert Layer.feature_key("Cadence.Data.Telemetry.Samples") == "Data.Telemetry"
    assert Layer.classify("Cadence.Commanding.Queue") == nil
  end

  test "composition and web are fixed lists" do
    for module <-
          ~w(Cadence.Application Cadence.ExtensionCatalog Cadence.Smoke.DataSources.X Mix.Tasks.Cadence.Profile) do
      assert Layer.classify(module) == :composition
    end

    assert Layer.classify("CadenceWeb.ConsoleController") == :web
    assert Layer.classify("Cadence.Commanding.Runner") == nil
  end

  test "a module with no layer prefix is unclassified" do
    assert Layer.classify("Cadence.Dashboards.Share") == nil
    assert Layer.classify("Cadence.Pure.Thing") == nil
  end

  test "surface sinks are the planes and Platform, never Reads" do
    for layer <- [:management, :control, :data, :platform], do: assert(Layer.surface_sink?(layer))
    for layer <- [:reads, :web, :composition, nil], do: refute(Layer.surface_sink?(layer))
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
