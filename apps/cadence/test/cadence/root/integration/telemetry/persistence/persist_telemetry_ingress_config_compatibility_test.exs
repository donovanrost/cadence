# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.Platform.Persistence.PersistTelemetryIngressConfigCompatibilityTest do
  use Cadence.ConfigCase, async: false, support: Cadence.RunningMissionsTestSupport

  alias Cadence.Capability.Dispatch.{BindingRule, BindingSet}
  alias Cadence.Fleet.Governance
  alias Cadence.Fleet.Governance.BindingSetRow
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.Telemetry.PacketDefinition
  alias Cadence.Telemetry.Storage.SampleRecords.TelemetrySampleRow

  test "processes and persists evidence under an activated persisted binding set version" do
    packet_definition =
      PacketDefinition.new(%{
        mission_id: "mission-alpha",
        packet_name: "HK",
        apid: 42,
        fields: [%{name: "counter", offset_bits: 0, size_bits: 16, data_type: :uint}]
      })

    binding_set =
      BindingSet.new(%{
        mission_id: "mission-alpha",
        binding_set_id: "mission-alpha-default",
        version: 3,
        rules: [
          BindingRule.new(%{
            handler_key: :definition_bound_telemetry,
            packet_kind: :space_packet,
            apid: 42,
            handler_configuration: packet_definition
          })
        ]
      })

    assert {:ok, _binding_set} = Governance.persist_binding_set(binding_set)
    assert count_for_mission(BindingSetRow, :id, "mission-alpha") == 1

    assert {:ok, _activation} =
             Cadence.ActivationFixtures.activate_binding_set(
               binding_set.mission_id,
               binding_set.binding_set_id,
               binding_set.version
             )

    raw_evidence =
      RawEvidence.new(%{
        mission_id: "mission-alpha",
        raw: build_space_packet(42, 9, <<0, 7>>)
      })

    assert {:ok, result} =
             Cadence.IngressTestSupport.process_and_persist_telemetry_ingress(raw_evidence)

    [dispatch_decision] = result.dispatch_decisions
    assert dispatch_decision.status == :matched
    assert Enum.map(result.outputs, & &1.raw_value) == [7]
    assert count_for_mission(TelemetrySampleRow, :sample_id, "mission-alpha") == 1
  end

  defp count_for_mission(schema, field, mission_id) do
    schema
    |> where([row], row.mission_id == ^mission_id)
    |> Repo.aggregate(:count, field)
  end

  defp build_space_packet(apid, sequence_count, packet_data) do
    packet_length = byte_size(packet_data) - 1

    <<
      0::3,
      0::1,
      0::1,
      apid::11,
      3::2,
      sequence_count::14,
      packet_length::16,
      packet_data::binary
    >>
  end
end
