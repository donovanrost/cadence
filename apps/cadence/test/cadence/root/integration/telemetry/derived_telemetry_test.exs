# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.Telemetry.DerivedTelemetryTest do
  alias Cadence.Fleet.Governance
  alias Cadence.Platform.Jobs.Runner, as: JobRunner
  alias Cadence.TestSupport.LayerJobRunner

  alias Cadence.Platform.Jobs
  alias Cadence.Telemetry.DerivedTelemetry, as: DataDerivedTelemetry
  alias Cadence.Telemetry.DerivedTelemetry.Store, as: DerivedTelemetryStore
  alias Cadence.Telemetry.DerivedTelemetryHandoff, as: DerivedTelemetryService
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  alias Cadence.Capability.Dispatch.{BindingRule, BindingSet}
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.Semantics.Derived.Definition
  alias Cadence.Telemetry.PacketDefinition

  test "evaluates chained governed derived telemetry definitions in topological order" do
    persist_binding_set_fixture()

    base_definition =
      Definition.new(%{
        mission_id: "mission-alpha",
        derived_definition_id: "counter-double",
        point_id: "DERIVED.counter_double",
        point_name: "DERIVED.counter_double",
        expression: "HK.counter * 2"
      })

    chained_definition =
      Definition.new(%{
        mission_id: "mission-alpha",
        derived_definition_id: "counter-double-plus-one",
        point_id: "DERIVED.counter_double_plus_one",
        point_name: "DERIVED.counter_double_plus_one",
        expression: "DERIVED.counter_double + 1"
      })

    assert {:ok, ^base_definition} =
             Governance.persist_derived_definition(base_definition)

    assert {:ok, ^chained_definition} =
             Governance.persist_derived_definition(chained_definition)

    assert ["DERIVED.counter_double + 1", "HK.counter * 2"] =
             Governance.list_derived_definitions("mission-alpha")
             |> Enum.map(& &1.expression)
             |> Enum.sort()

    assert {:ok, _result} =
             Cadence.IngressTestSupport.process_and_persist_telemetry_ingress(
               raw_evidence_fixture(1, 10, 1_700_000_100)
             )

    assert {:ok, _result} =
             Cadence.IngressTestSupport.process_and_persist_telemetry_ingress(
               raw_evidence_fixture(2, 20, 1_700_000_110)
             )

    assert {:ok, run} = DerivedTelemetryService.start_evaluate("mission-alpha")
    assert run.status == :running
    assert length(run.metadata["definition_snapshot"]) == 2

    revised_base_definition = %{
      base_definition
      | version: 2,
        expression: "HK.counter * 3"
    }

    assert {:ok, ^revised_base_definition} =
             Governance.persist_derived_definition(revised_base_definition)

    assert {:ok, queued_job} =
             Jobs.fetch_job_for_run(:derived_telemetry_evaluation, run.derived_run_id)

    assert queued_job.status == :queued

    assert [claimed_job] = Jobs.claim_jobs(1)
    assert claimed_job.job_id == queued_job.job_id
    assert claimed_job.run_id == run.derived_run_id

    assert {:ok, completed_job} =
             JobRunner.run_job(LayerJobRunner.for_layer(:telemetry), claimed_job.job_id)

    assert completed_job.status == :completed
    assert completed_job.job_type == :derived_telemetry_evaluation
    assert completed_job.attempt_count == 1

    assert {:ok, completed_run} = DataDerivedTelemetry.fetch_run(run.derived_run_id)
    assert completed_run.status == :completed
    assert completed_run.evaluated_sample_count == 2
    assert completed_run.emitted_sample_count == 4
    assert completed_run.definition_count == 2

    base_history =
      DerivedTelemetryStore.list_samples("mission-alpha", point_id: "DERIVED.counter_double")

    assert Enum.map(base_history, & &1.value) == [40, 20]

    chained_history =
      DerivedTelemetryStore.list_samples("mission-alpha",
        point_id: "DERIVED.counter_double_plus_one"
      )

    assert Enum.map(chained_history, & &1.value) == [41, 21]

    latest =
      DerivedTelemetryStore.latest_value(
        nil,
        "mission-alpha",
        "DERIVED.counter_double_plus_one",
        []
      )

    assert latest.value == 41
    assert latest.trigger_sample_id == List.first(chained_history).trigger_sample_id
    assert latest.provenance["source_point_ids"] == ["DERIVED.counter_double"]

    latest_values =
      DerivedTelemetryStore.list_latest_values("mission-alpha")
      |> Enum.map(fn sample -> {sample.point_id, sample.value} end)

    assert latest_values == [
             {"DERIVED.counter_double", 40},
             {"DERIVED.counter_double_plus_one", 41}
           ]
  end

  defp persist_binding_set_fixture do
    packet_definition =
      PacketDefinition.new(%{
        mission_id: "mission-alpha",
        packet_definition_id: "hk-derived",
        packet_name: "HK",
        apid: 42,
        fields: [%{name: "counter", offset_bits: 0, size_bits: 16, data_type: :uint}]
      })

    binding_set =
      BindingSet.new(%{
        mission_id: "mission-alpha",
        binding_set_id: "mission-alpha-derived",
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
