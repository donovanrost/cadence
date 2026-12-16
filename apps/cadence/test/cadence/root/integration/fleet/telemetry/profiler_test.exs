# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.MissionRuntime.Ingress.ProfilerTest do
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  alias Cadence.Capability.Dispatch.{BindingRule, BindingSet}
  alias Cadence.Fleet.Governance
  alias Cadence.Fleet.Ingress, as: ControlIngress
  alias Cadence.Fleet.SourceEndpoints.Contracts.SourceEndpoint
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Ingress.Profiler
  alias Cadence.Telemetry.PacketDefinition

  test "captures resolve, runtime, persistence, and query stats for active ingress" do
    mission_id = "mission-profile"
    Profiler.reset(mission_id)

    handler_id = "profiler-raw-byte-test-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler_id,
        Profiler.ingress_result_event(),
        fn event, measurements, metadata, test_pid ->
          send(test_pid, {:ingress_result_event, event, measurements, metadata})
        end,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    spacecraft =
      Spacecraft.new(%{
        spacecraft_id: "sc-profile",
        mission_id: mission_id,
        display_name: "SC Profile"
      })

    assert {:ok, _spacecraft} = SpacecraftStore.persist_spacecraft(spacecraft)

    source_endpoint =
      SourceEndpoint.new(%{
        source_endpoint_id: "endpoint-profile",
        mission_id: mission_id,
        spacecraft_id: "sc-profile",
        source_ref: "station-profile"
      })

    assert {:ok, _source_endpoint} =
             Cadence.SourceEndpointFixtures.persist(source_endpoint)

    binding_set =
      BindingSet.new(%{
        mission_id: mission_id,
        binding_set_id: "binding-set-profile",
        version: 1,
        rules: [
          BindingRule.new(%{
            handler_key: :definition_bound_telemetry,
            packet_kind: :space_packet,
            apid: 42,
            handler_configuration:
              PacketDefinition.new(%{
                mission_id: mission_id,
                packet_definition_id: "packet-profile",
                packet_name: "HK",
                apid: 42,
                fields: [
                  %{name: "counter", offset_bits: 0, size_bits: 16, data_type: :uint},
                  %{name: "enabled", offset_bits: 16, size_bits: 1, data_type: :bool}
                ]
              })
          })
        ]
      })

    assert {:ok, persisted_binding_set} = Governance.persist_binding_set(binding_set)

    assert {:ok, _activation} =
             Cadence.ActivationFixtures.activate_binding_set(
               mission_id,
               persisted_binding_set.binding_set_id,
               persisted_binding_set.version
             )

    raw_evidence =
      RawEvidence.new(%{
        mission_id: mission_id,
        source_ref: "station-profile",
        raw: build_space_packet(42, 3, <<0, 7, 1::size(1), 0::size(7)>>)
      })

    assert {:ok, processing_result} =
             ControlIngress.process_and_persist(raw_evidence)

    assert length(processing_result.outputs) == 2

    assert_receive {:ingress_result_event, event, measurements, metadata}
    assert event == Profiler.ingress_result_event()
    assert measurements.raw_byte_count == byte_size(raw_evidence.raw)
    assert measurements.end_to_end_us > 0
    assert metadata.error? == false
    assert metadata.source_endpoint_id == "endpoint-profile"
    refute Map.has_key?(processing_result, :ingress_latency_metric)

    snapshot = Profiler.snapshot(mission_id)

    assert snapshot.ingress_count == 1
    assert snapshot.ingress_error_count == 0
    assert snapshot.raw_bytes_total == byte_size(raw_evidence.raw)
    assert snapshot.packets.packet_count == 1
    assert snapshot.dispatch.dispatch_count == 1
    assert snapshot.dispatch.work_item_count == 1
    assert snapshot.dispatch.sample_count == 2

    assert snapshot.stages.resolve.count == 1
    assert snapshot.stages.runtime.count == 1
    assert snapshot.stages.persistence.count == 1
    assert snapshot.runtime_components.runtime_boundary.count == 0
    assert snapshot.runtime_components.telemetry_sample_extraction.count == 0
    assert snapshot.runtime_components.current_value_record.count == 0
    assert snapshot.runtime_components.partition_prepare.count == 1
    assert snapshot.runtime_components.partition_decode.count == 1
    assert snapshot.runtime_components.partition_dispatch.count == 1
    assert snapshot.runtime_components.runtime_record_persistence.count == 1

    assert snapshot.db.query_count > 0
    assert snapshot.db.operations.select_count > 0
    assert snapshot.db.operations.insert_count > 0
    # The control handoff resolves the source endpoint before the profiled boundary; the
    # profiled resolve stage only validates evidence that is already resolved.
    assert snapshot.db.by_stage.resolve.query_count == 0
    assert snapshot.db.by_stage.persistence.query_count > 0
    assert snapshot.archive.combined.queue_depth == 0
    assert snapshot.archive.combined.flush_count == 0
    assert snapshot.archive.ingress.queue_depth == 0
    assert snapshot.archive.protocol.queue_depth == 0

    assert :ok = Profiler.reset(mission_id)

    reset_snapshot = Profiler.snapshot(mission_id)
    assert reset_snapshot.ingress_count == 0
    assert reset_snapshot.runtime_components.runtime_boundary.count == 0
    assert reset_snapshot.db.query_count == 0
    assert reset_snapshot.archive.combined.flush_count == 0
  end

  defp build_space_packet(apid, sequence_count, payload) when is_binary(payload) do
    data_length = byte_size(payload) - 1

    <<
      0::3,
      0::1,
      0::1,
      apid::11,
      3::2,
      sequence_count::14,
      data_length::16,
      payload::binary
    >>
  end
end
