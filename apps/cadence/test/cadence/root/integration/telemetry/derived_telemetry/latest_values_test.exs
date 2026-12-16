# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.Telemetry.DerivedTelemetry.LatestValuesTest do
  alias Cadence.Fleet.Governance
  alias Cadence.Platform.Jobs.Runner, as: JobRunner
  alias Cadence.TestSupport.LayerJobRunner

  alias Cadence.Platform.Jobs
  alias Cadence.Telemetry.DerivedTelemetry.LatestValues
  alias Cadence.Telemetry.DerivedTelemetry.Store, as: DerivedTelemetryStore
  alias Cadence.Telemetry.DerivedTelemetryHandoff, as: DerivedTelemetryService
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  alias Cadence.Capability.Dispatch.{BindingRule, BindingSet}
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.Semantics.Derived.Definition

  alias Cadence.Telemetry.DerivedTelemetry.Store.LatestValueRow,
    as: DerivedTelemetryLatestValueRow

  alias Cadence.Telemetry.PacketDefinition

  test "rebuilds the latest derived telemetry value projection in an async job" do
    persist_binding_set_fixture()

    definition =
      Definition.new(%{
        mission_id: "mission-alpha",
        derived_definition_id: "counter-double",
        point_id: "DERIVED.counter_double",
        point_name: "DERIVED.counter_double",
        expression: "HK.counter * 2"
      })

    assert {:ok, ^definition} = Governance.persist_derived_definition(definition)

    assert {:ok, _result} =
             Cadence.IngressTestSupport.process_and_persist_telemetry_ingress(
               raw_evidence_fixture(1, 10, 1_700_000_400)
             )

    assert {:ok, _result} =
             Cadence.IngressTestSupport.process_and_persist_telemetry_ingress(
               raw_evidence_fixture(2, 25, 1_700_000_410)
             )

    assert {:ok, derived_run} = DerivedTelemetryService.evaluate("mission-alpha")
    assert derived_run.status == :completed

    assert DerivedTelemetryStore.latest_value(nil, "mission-alpha", "DERIVED.counter_double", []).value ==
             50

    Repo.delete_all(DerivedTelemetryLatestValueRow)

    assert DerivedTelemetryStore.latest_value(nil, "mission-alpha", "DERIVED.counter_double", []) ==
             nil

    assert DerivedTelemetryStore.list_latest_values("mission-alpha") == []

    assert {:ok, rebuild_run} =
             LatestValues.start_rebuild("mission-alpha")

    assert rebuild_run.status == :running

    assert {:ok, queued_job} =
             Jobs.fetch_job_for_run(
               :derived_telemetry_latest_value_rebuild,
               rebuild_run.rebuild_run_id
             )

    assert queued_job.status == :queued

    assert [claimed_job] = Jobs.claim_jobs(1)
    assert claimed_job.job_id == queued_job.job_id
    assert claimed_job.run_id == rebuild_run.rebuild_run_id

    assert {:ok, completed_job} =
             JobRunner.run_job(LayerJobRunner.for_layer(:telemetry), claimed_job.job_id)

    assert completed_job.status == :completed
    assert completed_job.job_type == :derived_telemetry_latest_value_rebuild
    assert completed_job.attempt_count == 1

    assert {:ok, completed_run} =
             LatestValues.fetch_run(rebuild_run.rebuild_run_id)

    assert completed_run.status == :completed
    assert completed_run.rebuilt_value_count == 1

    assert DerivedTelemetryStore.latest_value(nil, "mission-alpha", "DERIVED.counter_double", []).value ==
             50

    assert DerivedTelemetryStore.list_latest_values("mission-alpha")
           |> Enum.map(fn sample -> {sample.point_id, sample.value} end) == [
             {"DERIVED.counter_double", 50}
           ]
  end

  defp persist_binding_set_fixture do
    packet_definition =
      PacketDefinition.new(%{
        mission_id: "mission-alpha",
        packet_definition_id: "hk-derived-latest-rebuild",
        packet_name: "HK",
        apid: 42,
        fields: [%{name: "counter", offset_bits: 0, size_bits: 16, data_type: :uint}]
      })

    binding_set =
      BindingSet.new(%{
        mission_id: "mission-alpha",
        binding_set_id: "mission-alpha-derived-latest-rebuild",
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

    assert {:ok, ^binding_set} = Governance.persist_binding_set(binding_set)

    assert {:ok, _activation} =
             Cadence.ActivationFixtures.activate_binding_set(
               binding_set.mission_id,
               binding_set.binding_set_id,
               binding_set.version
             )

    binding_set
  end

  defp raw_evidence_fixture(sequence_count, counter_value, receipt_unix) do
    RawEvidence.new(%{
      mission_id: "mission-alpha",
      receipt_time: DateTime.from_unix!(receipt_unix, :second),
      raw: build_space_packet(42, sequence_count, <<counter_value::16>>)
    })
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
