defmodule Cadence.MissionRuntime.Engine.PersistencePolicyTest do
  use ExUnit.Case, async: true

  alias Cadence.MissionRuntime.Composition
  alias Cadence.MissionRuntime.Engine.Sinks
  alias Cadence.Telemetry.Storage.Runtime.OutputSink
  alias Cadence.Telemetry.Storage.Runtime.Plugin

  test "one captured event bus governs runtime and nested telemetry publications" do
    composition = Composition.new!(event_bus: :bus_a)

    policy = composition.runtime_persistence_policy

    assert policy.event_bus == :bus_a

    assert Composition.plugin_policy(composition, Plugin).telemetry_storage_policy.event_bus ==
             :bus_a

    assert Sinks.state(policy.sinks, OutputSink).event_bus == :bus_a
  end
end
