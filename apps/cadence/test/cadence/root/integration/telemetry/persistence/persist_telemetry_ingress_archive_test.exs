# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.Platform.Persistence.PersistTelemetryIngressArchiveTest do
  use Cadence.ProcessDataCase, async: false, support: Cadence.RunningMissionsTestSupport

  alias Cadence.MissionRuntime.Engine.Persistence, as: RuntimePersistence
  alias Cadence.TestSupport.TelemetryPersistencePolicies

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.IngressArchive
  alias Cadence.MissionRuntime.IngressArchive.FileSystem, as: IngressArchiveFileSystem
  alias Cadence.MissionRuntime.IngressArchive.Postgres.RawEvidenceRow
  alias Cadence.MissionRuntime.Protocol.RecordArchive
  alias Cadence.Telemetry.Storage.{CurrentValueStore, Storage}

  alias Cadence.MissionRuntime.Protocol.RecordArchive.FileSystem,
    as: ProtocolRecordArchiveFileSystem

  alias Cadence.MissionRuntime.Protocol.RecordArchive.Postgres.PacketRecordRow
  alias Cadence.Platform.EventBus

  @tag :tmp_dir
  test "does not persist dispatch decisions when packet and raw evidence rows are archived outside Postgres",
       %{tmp_dir: tmp_dir} do
    ingress_base_path = Path.join(tmp_dir, "ingress")
    protocol_base_path = Path.join(tmp_dir, "protocol")

    persistence_policy =
      filesystem_persistence_policy(ingress_base_path, protocol_base_path)

    persist_mission_scope("org-dispatch-archive", "mission-dispatch-archive")

    raw_evidence =
      RawEvidence.new(%{
        mission_id: "mission-dispatch-archive",
        raw: build_space_packet(42, 11, <<0, 7>>)
      })

    binding_set =
      BindingSet.new(%{
        mission_id: "mission-dispatch-archive",
        binding_set_id: "mission-dispatch-archive-default",
        version: 1,
        rules: []
      })

    assert {:ok, result} =
             Cadence.IngressTestSupport.process_telemetry_ingress_under(raw_evidence, binding_set)

    assert {:ok, ^result} =
             RuntimePersistence.persist_processing_result(persistence_policy, result, [])

    assert result.outputs == []
    # Completion is the journal processing acknowledgement boundary. Files and
    # index rows must already exist before the periodic writer timer fires.
    [entry] = Repo.all(Cadence.MissionRuntime.Protocol.RecordArchive.FileSystem.SegmentRow)
    assert File.regular?(Path.join(protocol_base_path, entry.object_key))

    assert RecordArchive.stats(persistence_policy.record_archive, raw_evidence.mission_id).queue_depth ==
             0

    assert count_for_mission(RawEvidenceRow, :evidence_id, "mission-dispatch-archive") == 0
    assert count_for_mission(PacketRecordRow, :packet_id, "mission-dispatch-archive") == 0

    [dispatch_decision] = result.dispatch_decisions
    assert dispatch_decision.packet_id
    assert dispatch_decision.evidence_id == raw_evidence.evidence_id
    assert dispatch_decision.status == :unmatched
    assert dispatch_decision.work_items == []
  end

  @tag :tmp_dir
  test "archive write failure prevents processing completion", %{tmp_dir: tmp_dir} do
    protocol_path = Path.join(tmp_dir, "blocked")
    File.write!(protocol_path, "not a directory")
    policy = filesystem_persistence_policy(Path.join(tmp_dir, "raw"), protocol_path)
    persist_mission_scope("org-archive-failure", "mission-archive-failure")

    evidence =
      RawEvidence.new(%{
        mission_id: "mission-archive-failure",
        raw: build_space_packet(42, 1, <<0, 7>>)
      })

    bindings =
      BindingSet.new(%{
        mission_id: evidence.mission_id,
        binding_set_id: "empty",
        version: 1,
        rules: []
      })

    assert {:ok, result} =
             Cadence.IngressTestSupport.process_telemetry_ingress_under(evidence, bindings)

    assert {:error, {:archive_segment_write_failed, _, _}} =
             RuntimePersistence.persist_semantic_processing_results(policy, [result], [])

    assert Repo.aggregate(
             Cadence.MissionRuntime.Protocol.RecordArchive.FileSystem.SegmentRow,
             :count
           ) == 0

    assert RecordArchive.stats(policy.record_archive, evidence.mission_id).queue_depth > 0
  end

  defp count_for_mission(schema, field, mission_id) do
    schema
    |> where([row], row.mission_id == ^mission_id)
    |> Repo.aggregate(:count, field)
  end

  defp filesystem_persistence_policy(ingress_base_path, protocol_base_path) do
    ingress_archive_policy =
      IngressArchive.policy(
        module: IngressArchiveFileSystem,
        base_path: ingress_base_path,
        flush_interval_ms: 5_000,
        flush_count: 10
      )

    record_archive_policy =
      RecordArchive.policy(
        module: ProtocolRecordArchiveFileSystem,
        base_path: protocol_base_path,
        flush_interval_ms: 5_000,
        flush_count: 10
      )

    current_value_store_policy =
      CurrentValueStore.policy(module: Cadence.Telemetry.Storage.CurrentValueStore.Postgres)

    storage_policy =
      Storage.policy(
        [
          writer: Cadence.Telemetry.Storage.Storage.Writers.PostgresReadModel,
          organization_id: "org-test",
          realm: :flight,
          data_source_id: "managed_questdb_primary",
          binding_id: "default_flight_telemetry"
        ],
        current_value_store_policy: current_value_store_policy
      )

    event_bus =
      start_supervised!({EventBus, name: nil, delivery: :sync, before_notify: nil})

    start_supervised!(IngressArchive.child_spec(ingress_archive_policy))
    start_supervised!(RecordArchive.child_spec(record_archive_policy))

    on_exit(fn ->
      File.rm_rf!(ingress_base_path)
      File.rm_rf!(protocol_base_path)
    end)

    TelemetryPersistencePolicies.persistence(
      ingress_archive_policy,
      record_archive_policy,
      storage_policy,
      event_bus: event_bus
    )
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
