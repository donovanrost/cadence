defmodule Cadence.MissionRuntime.IngressArchive.FileSystemTest do
  use Cadence.ProcessDataCase, async: false
  @moduletag :tmp_dir

  alias Cadence.MissionRuntime.IngressArchive
  alias Cadence.MissionRuntime.IngressArchive.{Batch, Receipt}
  alias Cadence.MissionRuntime.IngressArchive.FileSystem

  alias Cadence.MissionRuntime.IngressArchive.FileSystem.EvidenceEntryRow,
    as: IngressArchiveEvidenceEntryRow

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Replay.Contracts.Scope
  alias Cadence.Platform.Repo

  setup %{tmp_dir: base_path} do
    archive_policy =
      IngressArchive.policy(
        module: FileSystem,
        base_path: base_path,
        flush_interval_ms: 5_000,
        flush_count: 10
      )

    start_supervised!(IngressArchive.child_spec(archive_policy))

    organization_id = "org-archive-" <> Integer.to_string(System.unique_integer([:positive]))
    mission_id = "mission-archive-" <> Integer.to_string(System.unique_integer([:positive]))
    persist_mission_scope(organization_id, mission_id)

    %{mission_id: mission_id, base_path: base_path, archive_policy: archive_policy}
  end

  test "archives raw evidence to segment files and replays by evidence, source, contact, and metadata",
       %{
         mission_id: mission_id,
         archive_policy: archive_policy
       } do
    first_receipt_time = DateTime.from_unix!(1_700_500_000, :second)
    second_receipt_time = DateTime.add(first_receipt_time, 10, :second)

    raw_evidence_alpha =
      RawEvidence.new(%{
        evidence_id: "evidence-alpha",
        mission_id: mission_id,
        protocol_family: :tm,
        direction: :downlink,
        raw: <<1, 2, 3>>,
        receipt_time: first_receipt_time,
        source_ref: "antenna-alpha",
        metadata: %{
          "realized_contact_id" => "contact-alpha",
          "antenna_id" => "ant-a"
        }
      })

    raw_evidence_beta =
      RawEvidence.new(%{
        evidence_id: "evidence-beta",
        mission_id: mission_id,
        protocol_family: :tm,
        direction: :downlink,
        raw: <<4, 5, 6>>,
        receipt_time: second_receipt_time,
        source_ref: "antenna-beta",
        metadata: %{
          "realized_contact_id" => "contact-beta",
          "antenna_id" => "ant-b"
        }
      })

    assert :ok = IngressArchive.persist_raw_evidence(archive_policy, raw_evidence_alpha)
    assert :ok = IngressArchive.persist_raw_evidence(archive_policy, raw_evidence_beta)

    stats_before_flush = IngressArchive.stats(archive_policy, mission_id)
    assert stats_before_flush.queue_depth == 2
    assert stats_before_flush.oldest_buffered_age_ms >= 0
    assert stats_before_flush.flush_count == 0

    assert :ok = IngressArchive.flush(archive_policy, mission_id)

    stats_after_flush = IngressArchive.stats(archive_policy, mission_id)
    assert stats_after_flush.queue_depth == 0
    assert stats_after_flush.flush_count == 1
    assert stats_after_flush.flush_failure_count == 0
    assert stats_after_flush.flushed_count == 2
    assert stats_after_flush.segment_count == 1
    assert stats_after_flush.flushed_bytes_total > 0
    assert stats_after_flush.avg_flush_us >= 0.0
    assert stats_after_flush.avg_segment_bytes > 0.0

    assert {:ok, [fetched_alpha]} =
             IngressArchive.fetch_raw_evidences(
               archive_policy,
               mission_id,
               Scope.new(%{evidence_ids: ["evidence-alpha"]})
             )

    assert fetched_alpha.evidence_id == "evidence-alpha"
    assert fetched_alpha.raw == <<1, 2, 3>>

    assert {:ok, [source_filtered]} =
             IngressArchive.fetch_raw_evidences(
               archive_policy,
               mission_id,
               Scope.new(%{source_ref: "antenna-beta"})
             )

    assert source_filtered.evidence_id == "evidence-beta"

    assert {:ok, [contact_filtered]} =
             IngressArchive.fetch_raw_evidences(
               archive_policy,
               mission_id,
               Scope.new(%{realized_contact_id: "contact-alpha"})
             )

    assert contact_filtered.evidence_id == "evidence-alpha"

    assert {:ok, [metadata_filtered]} =
             IngressArchive.fetch_raw_evidences(
               archive_policy,
               mission_id,
               Scope.new(%{metadata_match: %{"antenna_id" => "ant-b"}})
             )

    assert metadata_filtered.evidence_id == "evidence-beta"
  end

  test "treats already-indexed evidence entries as idempotent archive success", %{
    mission_id: mission_id
  } do
    receipt_time = DateTime.from_unix!(1_700_700_000, :second)

    raw_evidence =
      RawEvidence.new(%{
        evidence_id: "evidence-idempotent",
        mission_id: mission_id,
        protocol_family: :tm,
        direction: :downlink,
        raw: <<1, 2, 3>>,
        receipt_time: receipt_time
      })

    assert :ok =
             FileSystem.persist_segment("segment-alpha", [raw_evidence],
               object_key: "mission-alpha/segment-alpha.bin",
               organization_id: "org-idempotent"
             )

    assert :ok =
             FileSystem.persist_segment("segment-beta", [raw_evidence],
               object_key: "mission-alpha/segment-beta.bin",
               organization_id: "org-idempotent"
             )

    assert 1 == Repo.aggregate(IngressArchiveEvidenceEntryRow, :count, :evidence_id)

    assert {:error, {:archive_evidence_identity_conflict, ["evidence-idempotent"]}} =
             FileSystem.persist_segment("segment-collision", [%{raw_evidence | raw: <<9, 9, 9>>}],
               object_key: "mission-alpha/segment-collision.bin"
             )
  end

  test "batch archive receipt is durable only after deterministic object and index exist", %{
    mission_id: mission_id,
    base_path: base_path,
    archive_policy: archive_policy
  } do
    raw_evidence =
      RawEvidence.new(%{
        evidence_id: "evidence-durable-batch",
        mission_id: mission_id,
        protocol_family: :tm,
        direction: :downlink,
        raw: :binary.copy(<<9>>, 128),
        receipt_time: DateTime.from_unix!(1_700_800_000, :second)
      })

    batch = Batch.new("journal-stream-alpha", 0, 128, [raw_evidence])

    assert {:ok, %Receipt{completion: :durable} = first_receipt} =
             IngressArchive.persist_batch(archive_policy, batch)

    assert first_receipt.batch_id == batch.batch_id
    assert first_receipt.end_offset == 128

    assert {:ok, [fetched]} =
             IngressArchive.fetch_raw_evidences(
               archive_policy,
               mission_id,
               Scope.new(%{evidence_ids: [raw_evidence.evidence_id]})
             )

    assert fetched.raw == raw_evidence.raw

    object_paths = Path.wildcard(Path.join(base_path, "**/*.bin"))
    assert length(object_paths) == 1

    assert {:ok, %Receipt{completion: :durable} = replay_receipt} =
             IngressArchive.persist_batch(archive_policy, batch)

    assert replay_receipt.batch_id == first_receipt.batch_id
    assert Path.wildcard(Path.join(base_path, "**/*.bin")) == object_paths
    assert 1 == Repo.aggregate(IngressArchiveEvidenceEntryRow, :count, :evidence_id)
  end

  test "retries a deterministic batch after its object was written before its index", %{
    mission_id: mission_id,
    base_path: base_path,
    archive_policy: archive_policy
  } do
    raw_evidence =
      RawEvidence.new(%{
        evidence_id: "evidence-object-before-index",
        mission_id: mission_id,
        protocol_family: :tm,
        direction: :downlink,
        raw: :binary.copy(<<8>>, 64),
        receipt_time: DateTime.from_unix!(1_700_850_000, :second)
      })

    batch = Batch.new("journal-stream-crash", 64, 128, [raw_evidence])

    assert {:ok, object_key, _bytes} =
             FileSystem.store_segment_object(batch.batch_id, batch.raw_evidences,
               base_path: base_path
             )

    assert File.exists?(Path.join(base_path, object_key))
    assert 0 == Repo.aggregate(IngressArchiveEvidenceEntryRow, :count, :evidence_id)

    assert {:ok, %Receipt{completion: :durable}} =
             IngressArchive.persist_batch(archive_policy, batch)

    assert 1 == Repo.aggregate(IngressArchiveEvidenceEntryRow, :count, :evidence_id)
    assert length(Path.wildcard(Path.join(base_path, "**/*.bin"))) == 1
  end

  test "stats and flush tolerate legacy writer state without buffer sizes", %{
    mission_id: mission_id,
    archive_policy: archive_policy
  } do
    receipt_time = DateTime.from_unix!(1_700_900_000, :second)

    raw_evidence =
      RawEvidence.new(%{
        evidence_id: "evidence-legacy-state",
        mission_id: mission_id,
        protocol_family: :tm,
        direction: :downlink,
        raw: <<7, 8, 9>>,
        receipt_time: receipt_time
      })

    :sys.replace_state(Cadence.MissionRuntime.IngressArchive.FileSystem.Writer, fn state ->
      state
      |> Map.put(:buffers, %{mission_id => [raw_evidence]})
      |> Map.put(:buffer_started_at_ms, %{mission_id => System.monotonic_time(:millisecond)})
      |> Map.delete(:buffer_sizes)
    end)

    stats_before_flush = IngressArchive.stats(archive_policy, mission_id)
    assert stats_before_flush.queue_depth == 1

    assert :ok = IngressArchive.flush(archive_policy, mission_id)
    assert 1 == Repo.aggregate(IngressArchiveEvidenceEntryRow, :count, :evidence_id)

    stats_after_flush = IngressArchive.stats(archive_policy, mission_id)
    assert stats_after_flush.queue_depth == 0
    assert stats_after_flush.flush_count == 1
  end

  @ingress_stats_keys ~w(avg_flush_us avg_segment_bytes backpressured? flush_count flush_failure_count
                         flush_total_us flushed_bytes_total flushed_count last_completed_at last_error
                         last_flush_error oldest_buffered_age_ms processing? queue_depth segment_count)a

  test "stats expose exactly the ingress key set", %{
    mission_id: mission_id,
    archive_policy: archive_policy
  } do
    assert archive_policy |> IngressArchive.stats(mission_id) |> Map.keys() |> Enum.sort() ==
             Enum.sort(@ingress_stats_keys)
  end

  test "a segment object cannot be overwritten with different evidence, and an identical retry is idempotent",
       %{mission_id: mission_id, base_path: base_path} do
    evidence = fn raw ->
      RawEvidence.new(%{
        evidence_id: "evidence-immutable",
        mission_id: mission_id,
        protocol_family: :tm,
        direction: :downlink,
        raw: raw,
        receipt_time: DateTime.from_unix!(1_700_950_000, :second)
      })
    end

    assert {:ok, key, size} =
             FileSystem.store_segment_object("fixed", [evidence.(<<1>>)], base_path: base_path)

    assert {:ok, ^key, ^size} =
             FileSystem.store_segment_object("fixed", [evidence.(<<1>>)], base_path: base_path)

    assert {:error, {:archive_segment_identity_collision, path}} =
             FileSystem.store_segment_object("fixed", [evidence.(<<2>>)], base_path: base_path)

    assert path == Path.join(base_path, key)

    assert {:ok, [%RawEvidence{raw: <<1>>}]} =
             FileSystem.load_segment_object(key, base_path: base_path)
  end

  test "a flush that stores its object but fails to index keeps its segment id across retries", %{
    mission_id: mission_id,
    base_path: base_path,
    archive_policy: archive_policy
  } do
    evidence = fn raw ->
      RawEvidence.new(%{
        evidence_id: "evidence-retry-segment",
        mission_id: mission_id,
        protocol_family: :tm,
        direction: :downlink,
        raw: raw,
        receipt_time: DateTime.from_unix!(1_700_960_000, :second)
      })
    end

    assert :ok = IngressArchive.persist_raw_evidences(archive_policy, [evidence.(<<1>>)])
    assert :ok = IngressArchive.flush(archive_policy, mission_id)

    # Same id, other bytes: the index refuses it after the object is stored.
    assert :ok = IngressArchive.persist_raw_evidences(archive_policy, [evidence.(<<2>>)])

    assert {:error, {:archive_evidence_identity_conflict, _ids}} =
             IngressArchive.flush(archive_policy, mission_id)

    assert {:error, {:archive_evidence_identity_conflict, _ids}} =
             IngressArchive.flush(archive_policy, mission_id)

    # The first segment plus ONE object for the failing batch, however often it is retried.
    assert length(Path.wildcard(Path.join(base_path, "**/*.bin"))) == 2
  end
end
