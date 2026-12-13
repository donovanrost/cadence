defmodule Cadence.Data.Runtime.ReplaySessionTest do
  use ExUnit.Case, async: true

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Data.Runtime.Contracts.MissionRuntimeSpec
  alias Cadence.Data.Runtime.ReplaySession
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionModelFixtures

  test "processes a bounded replay without management, control, projections, or Repo" do
    assert Process.whereis(Cadence.Management.Supervisor) == nil
    assert Process.whereis(Cadence.Control.Supervisor) == nil
    assert Process.whereis(Cadence.Reads.Supervisor) == nil
    assert Process.whereis(Cadence.Platform.Repo) == nil

    mission_id = "isolated-replay-#{System.unique_integer([:positive])}"

    binding_set =
      BindingSet.new(%{
        mission_id: mission_id,
        binding_set_id: "empty-replay-basis",
        version: 1
      })

    assert {:ok, compilation} = MissionModelFixtures.compile_empty_model(mission_id)

    assert {:ok, runtime_spec} =
             MissionRuntimeSpec.new(%{
               activation_id: "isolated-replay-activation",
               mission_id: mission_id,
               generation: 1,
               binding_set_id: binding_set.binding_set_id,
               binding_set_version: binding_set.version,
               binding_set_content_sha256: MissionRuntimeSpec.content_sha256(binding_set),
               binding_set: binding_set,
               mission_model_revision_id: compilation.revision.revision_id,
               mission_model_content_sha256: compilation.revision.content_sha256,
               runtime_plans: compilation.plans,
               activated_at: ~U[2026-07-23 12:00:00Z],
               metadata: %{"replay" => true}
             })

    raw_evidence =
      RawEvidence.new(%{
        mission_id: mission_id,
        source_ref: "isolated/replay",
        receipt_time: ~U[2026-07-23 12:00:01Z],
        raw: build_space_packet(42, 1, <<0, 7>>)
      })

    assert {:ok, result} = ReplaySession.process([raw_evidence], runtime_spec)
    assert [%{raw_evidence: ^raw_evidence, packet_records: [_packet]}] = result.processing_results

    assert result.runtime_records == %{
             capability_records: [],
             action_requests: [],
             timer_events: []
           }

    assert Process.whereis(Cadence.Management.Supervisor) == nil
    assert Process.whereis(Cadence.Control.Supervisor) == nil
    assert Process.whereis(Cadence.Reads.Supervisor) == nil
    assert Process.whereis(Cadence.Platform.Repo) == nil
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
