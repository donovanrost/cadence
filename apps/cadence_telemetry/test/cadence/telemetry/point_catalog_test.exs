defmodule Cadence.Telemetry.PointCatalogTest do
  use Cadence.DataCase, async: false

  @moduletag :runtime

  alias Cadence.Capability.Dispatch.{BindingRule, BindingSet}
  alias Cadence.Fleet.Governance
  alias Cadence.Telemetry.PacketDefinition
  alias Cadence.Telemetry.PointCatalog

  setup do
    organization_id = "org-point-catalog"
    mission_id = "mission-point-catalog"

    persist_mission_scope(organization_id, mission_id)

    %{organization_id: organization_id, mission_id: mission_id}
  end

  test "returns no points without an active binding set", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    assert [] = PointCatalog.list_points(organization_id, mission_id)
  end

  test "lists points from the active Mission Model binding set", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    activate_binding_set_fixture(organization_id, mission_id)

    assert [bus_voltage, counter] =
             PointCatalog.list_points(organization_id, mission_id)

    assert %{
             point_id: "HK.bus_voltage",
             packet_name: "HK",
             field_name: "bus_voltage",
             unit: "V",
             stale_timeout_ms: nil,
             description: nil
           } = bus_voltage

    assert %{
             point_id: "HK.counter",
             packet_name: "HK",
             field_name: "counter",
             stale_timeout_ms: nil,
             description: nil
           } = counter
  end

  test "lists the same points as the full binding set gives, without hashing it (QA-1901)" do
    # Its own mission: an activation generation is not rolled back with the sandbox.
    organization_id = "org-point-catalog-hash"
    mission_id = "mission-point-catalog-hash"
    persist_mission_scope(organization_id, mission_id)

    persisted = activate_binding_set_fixture(organization_id, mission_id)

    {:ok, full} =
      Governance.fetch_binding_set(
        organization_id,
        mission_id,
        persisted.binding_set_id,
        persisted.version
      )

    {points, hashes} =
      count_calls({BindingSet, :content_sha256, 1}, fn ->
        PointCatalog.list_points(organization_id, mission_id)
      end)

    assert points == PointCatalog.points(full)
    assert hashes == 0
  end

  test "the packet points of a generation are built once per node (QA-2301)" do
    organization_id = "org-point-catalog-cache"
    mission_id = "mission-point-catalog-cache"
    persist_mission_scope(organization_id, mission_id)
    activate_binding_set_fixture(organization_id, mission_id)
    assert Process.whereis(Cadence.Telemetry.PacketPoints)

    list = fn -> PointCatalog.list_points(organization_id, mission_id) end
    packets_read = {Governance, :fetch_binding_set_packets, 4}

    {first, reads_first} = count_calls(packets_read, list)
    # The put is a cast; wait for the cache process to have taken it.
    :sys.get_state(Cadence.Telemetry.PacketPoints)
    {second, reads_second} = count_calls(packets_read, list)

    assert reads_first == 1
    assert reads_second == 0
    assert second == first
    assert [_, _] = second
  end

  # How many times `{module, function, arity}` ran in this process. A process cannot be its own
  # tracer, so a collector process counts the trace messages.
  defp count_calls({module, function, arity}, fun) do
    test = self()

    collector =
      spawn_link(fn ->
        count = fn count, loop ->
          receive do
            {:trace, _pid, :call, _mfa} -> loop.(count + 1, loop)
            :done -> send(test, {:hashes, count})
          end
        end

        count.(0, count)
      end)

    :erlang.trace_pattern({module, function, arity}, true, [:local])
    :erlang.trace(self(), true, [:call, {:tracer, collector}])
    result = fun.()
    :erlang.trace(self(), false, [:call])
    :erlang.trace_pattern({module, function, arity}, false, [:local])
    send(collector, :done)

    receive do
      {:hashes, count} -> {result, count}
    end
  end

  defp activate_binding_set_fixture(organization_id, mission_id) do
    packet_definition =
      PacketDefinition.new(%{
        mission_id: mission_id,
        packet_definition_id: "hk-packet",
        packet_name: "HK",
        apid: 42,
        fields: [
          %{
            field_id: "field-counter",
            name: "counter",
            offset_bits: 0,
            size_bits: 16,
            data_type: :uint
          },
          %{
            name: "bus_voltage",
            offset_bits: 16,
            size_bits: 16,
            data_type: :uint,
            engineering_unit: "V"
          }
        ]
      })

    binding_set =
      BindingSet.new(%{
        mission_id: mission_id,
        binding_set_id: mission_id <> "-binding-set",
        version: 1,
        rules: [
          BindingRule.new(%{
            handler_key: :definition_bound_telemetry,
            packet_kind: :space_packet,
            apid: 42,
            handler_configuration: packet_definition
          })
        ]
      })

    {:ok, persisted} = Governance.persist_binding_set(organization_id, binding_set)

    {:ok, _activation} =
      Cadence.ActivationFixtures.activate_binding_set(
        organization_id,
        mission_id,
        persisted.binding_set_id,
        persisted.version,
        []
      )

    persisted
  end
end
