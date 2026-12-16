# planes:home commanding
# Needs the telemetry plug-in's capability family and the uplink gateway's, which this app's test config registers.
defmodule Cadence.Commanding.Capability.DefinitionRegistryTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Capability.{DefinitionRegistry, ValidationContext}
  alias Cadence.Capability.Definitions.DefinitionBoundTelemetry
  alias Cadence.Capability.Dispatch.CapabilityInstance
  alias Cadence.MissionRuntime.Capabilities.Registry

  test "resolves exact capability family versions" do
    definitions = DefinitionRegistry.default()

    assert {:ok, descriptor} =
             DefinitionRegistry.fetch_descriptor(definitions, :cfdp_receive, 1)

    assert descriptor.version == 1

    assert {:error, {:unsupported_capability_family_version, :cfdp_receive, 2}} =
             DefinitionRegistry.fetch_descriptor(definitions, :cfdp_receive, 2)
  end

  test "registers definitions without exposing executable runtime handlers" do
    definitions = DefinitionRegistry.default()

    assert {:ok, DefinitionBoundTelemetry} =
             DefinitionRegistry.fetch(definitions, :definition_bound_telemetry)

    runtime_registry = Registry.default()

    for family_key <- Map.keys(definitions) do
      assert {:ok, definition_descriptor} =
               DefinitionRegistry.fetch_descriptor(definitions, family_key)

      assert {:ok, runtime_descriptor} =
               Registry.fetch_descriptor(runtime_registry, family_key)

      assert definition_descriptor == runtime_descriptor
    end
  end

  test "validates governed configuration without loading the runtime registry" do
    capability_instance =
      CapabilityInstance.new(%{
        capability_instance_id: "packet-counter",
        family_key: :packet_counter,
        target_scope: :mission,
        runtime_configuration: %{
          "metric_name" => "packet_window",
          "flush_interval_ms" => 25
        }
      })

    validation_context =
      ValidationContext.new(%{
        mission_id: "mission-alpha",
        target_scope: :mission
      })

    assert :ok =
             DefinitionRegistry.validate_capability_instance(
               DefinitionRegistry.default(),
               capability_instance,
               validation_context
             )
  end
end
