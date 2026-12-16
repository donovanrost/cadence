defmodule Cadence.MissionRuntime.ReplayTest do
  alias Cadence.Management.Governance
  alias Cadence.Management.Spacecraft.SpacecraftStore
  alias Cadence.MissionRuntime.Engine
  alias Cadence.Platform.Jobs.Runner, as: JobRunner
  alias Cadence.Platform.OperationalEvents
  alias Cadence.TestSupport.LayerJobRunner

  alias Cadence.Control.Replay, as: ControlReplay
  alias Cadence.MissionRuntime.Replay
  alias Cadence.MissionRuntime.Replay.Store, as: ReplayStore
  alias Cadence.Platform.Jobs
  alias Cadence.ReplayDiff
  use Cadence.DataCase, async: false

  alias Cadence.Capability.Dispatch.{
    BindingRule,
    BindingSet,
    CapabilityConfig,
    CapabilityInstance
  }

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Replay.Contracts.{Run, Scope}

  alias Cadence.MissionRuntime.Engine.ManagedRecords.{
    ManagedActionRequestRow,
    ManagedCapabilityRecordRow,
    ManagedTimerEventRow
  }

  alias Cadence.Data.Telemetry.CurrentValueStore.Postgres.TelemetryLatestValueRow
  alias Cadence.Data.Telemetry.SampleRecords.TelemetrySampleRow
  alias Cadence.MissionRuntime.IngressArchive.Postgres.RawEvidenceRow

  alias Cadence.MissionRuntime.Replay.Store.{
    ReplayDispatchDecisionRow,
    ReplayDispatchWorkItemRow,
    ReplayManagedActionRequestRow,
    ReplayManagedCapabilityRecordRow,
    ReplayManagedTimerEventRow,
    ReplayRunRow,
    ReplayTelemetrySampleRow
  }

  alias Cadence.Management.SourceEndpoints.Contracts.SourceEndpoint
  alias Cadence.Management.Spacecraft
  alias Cadence.Telemetry.PacketDefinition

  setup do
    Engine.stop_mission("mission-alpha")
    on_exit(fn -> Engine.stop_mission("mission-alpha") end)
    :ok
  end

  test "replays persisted evidence into replay tables without mutating live canonical data" do
    binding_set = persist_binding_set_fixture()

    raw_evidence =
      RawEvidence.new(%{
        mission_id: "mission-alpha",
        raw: build_space_packet(42, 2, <<0, 7>>)
      })

    assert {:ok, _live_result} =
             Cadence.IngressTestSupport.process_and_persist_telemetry_ingress(raw_evidence)

    live_sample_count = Repo.aggregate(TelemetrySampleRow, :count, :sample_id)
    live_latest_count = Repo.aggregate(TelemetryLatestValueRow, :count, :id)

    assert {:ok, replay_run} =
             ControlReplay.replay_telemetry_evidence(
               "mission-alpha",
               raw_evidence.evidence_id,
               binding_set.binding_set_id,
               binding_set.version
             )

    assert replay_run.status == :completed
    assert replay_run.replayed_evidence_count == 1
    assert replay_run.replayed_packet_count == 1
    assert replay_run.replayed_sample_count == 1

    assert Repo.aggregate(ReplayRunRow, :count, :replay_run_id) == 1
    assert Repo.aggregate(ReplayDispatchDecisionRow, :count, :dispatch_decision_id) == 1
    assert Repo.aggregate(ReplayDispatchWorkItemRow, :count, :id) == 1
    assert Repo.aggregate(ReplayTelemetrySampleRow, :count, :sample_id) == 1

    assert Repo.aggregate(TelemetrySampleRow, :count, :sample_id) == live_sample_count
    assert Repo.aggregate(TelemetryLatestValueRow, :count, :id) == live_latest_count

    assert {:ok, fetched_run} = ReplayStore.fetch_run(replay_run.replay_run_id)
    assert fetched_run.status == :completed
    assert fetched_run.replayed_sample_count == 1

    replay_samples = ReplayStore.telemetry_samples(replay_run.replay_run_id)
    assert Enum.map(replay_samples, & &1.raw_value) == [7]

    diff_report = ReplayDiff.diff_run(replay_run.replay_run_id)
    assert diff_report.compared_count == 1
    assert diff_report.matching_count == 1
    assert diff_report.mismatches == []
    assert diff_report.missing_live == []
    assert diff_report.extra_live == []
  end

  # CB-9 (#512): a replay holds the set it reads to the hash recorded when that version was
  # activated, not to the hash of the set it just read.
  describe "a replay is held to the version's recorded hash" do
    test "a version whose recorded hash differs from the set stored is refused" do
      binding_set = persist_binding_set_fixture()

      raw_evidence =
        RawEvidence.new(%{mission_id: "mission-alpha", raw: build_space_packet(42, 2, <<0, 7>>)})

      assert {:ok, _row} = Repo.insert(RawEvidenceRow.changeset(raw_evidence))

      Repo.update_all(
        from(row in "mission_binding_set_activations",
          prefix: "control",
          where: row.mission_id == "mission-alpha"
        ),
        set: [binding_set_content_sha256: "not-what-was-recorded"]
      )

      assert {:error, {:mission_runtime_spec_mismatch, :binding_set_content_sha256}} =
               ControlReplay.replay_telemetry_evidence(
                 "mission-alpha",
                 raw_evidence.evidence_id,
                 binding_set.binding_set_id,
                 binding_set.version
               )
    end

    test "a version that was never activated has no recorded hash and is not replayed" do
      persist_mission_scope("org-replay-unactivated", "mission-replay-unactivated")

      binding_set =
        BindingSet.new(%{
          mission_id: "mission-replay-unactivated",
          binding_set_id: "never-activated",
          version: 1
        })

      assert {:ok, _} = Governance.persist_binding_set(binding_set)

      raw_evidence =
        RawEvidence.new(%{
          mission_id: "mission-replay-unactivated",
          raw: build_space_packet(42, 2, <<0, 7>>)
        })

      assert {:ok, _row} = Repo.insert(RawEvidenceRow.changeset(raw_evidence))

      assert {:error, {:binding_set_hash_not_recorded, "never-activated", 1}} =
               ControlReplay.replay_telemetry_evidence(
                 "mission-replay-unactivated",
                 raw_evidence.evidence_id,
                 "never-activated",
                 1
               )
    end
  end

  test "lists replay runs for an organization and mission newest first" do
    persist_mission_scope("org-replay-list", "mission-replay-list")
    persist_mission_scope("org-replay-list", "mission-replay-other")

    older_run =
      replay_run("mission-replay-list", "replay-run-older", ~U[2026-06-17 11:00:00Z])

    newer_run =
      replay_run("mission-replay-list", "replay-run-newer", ~U[2026-06-17 12:00:00Z])

    other_mission_run =
      replay_run("mission-replay-other", "replay-run-other", ~U[2026-06-17 13:00:00Z])

    Repo.insert!(ReplayRunRow.changeset(older_run))
    Repo.insert!(ReplayRunRow.changeset(newer_run))
    Repo.insert!(ReplayRunRow.changeset(other_mission_run))

    assert ["replay-run-newer", "replay-run-older"] =
             "org-replay-list"
             |> ReplayStore.list_runs("mission-replay-list")
             |> Enum.map(& &1.replay_run_id)

    assert ["replay-run-older"] =
             "org-replay-list"
             |> ReplayStore.list_runs("mission-replay-list", order: :asc, limit: 1)
             |> Enum.map(& &1.replay_run_id)
  end

  test "replays an async scoped run over a filtered evidence window" do
    binding_set = persist_binding_set_fixture()

    older_evidence =
      RawEvidence.new(%{
        mission_id: "mission-alpha",
        spacecraft_id: "sc-1",
        receipt_time: DateTime.from_unix!(1_700_000_100, :second),
        raw: build_space_packet(42, 1, <<0, 10>>)
      })

    newer_evidence =
      RawEvidence.new(%{
        mission_id: "mission-alpha",
        spacecraft_id: "sc-2",
        receipt_time: DateTime.from_unix!(1_700_000_200, :second),
        raw: build_space_packet(42, 2, <<0, 20>>)
      })

    assert {:ok, _older_result} =
             Cadence.IngressTestSupport.process_and_persist_telemetry_ingress(older_evidence)

    assert {:ok, _newer_result} =
             Cadence.IngressTestSupport.process_and_persist_telemetry_ingress(newer_evidence)

    scope =
      Scope.new(%{
        from_receipt_time: DateTime.from_unix!(1_700_000_150, :second),
        spacecraft_id: "sc-2"
      })

    assert {:ok, replay_run} =
             Replay.start_replay_telemetry_scope(
               "mission-alpha",
               scope,
               binding_set.binding_set_id,
               binding_set.version
             )

    assert replay_run.status == :running

    assert {:ok, queued_job} =
             Jobs.fetch_job_for_run(:replay_telemetry_scope, replay_run.replay_run_id)

    assert queued_job.status == :queued

    assert [claimed_job] = Jobs.claim_jobs(1)
    assert claimed_job.job_id == queued_job.job_id
    assert claimed_job.run_id == replay_run.replay_run_id

    assert {:ok, completed_job} =
             JobRunner.run_job(LayerJobRunner.for_layer(:control), claimed_job.job_id)

    assert completed_job.status == :completed

    assert {:ok, completed_run} = ReplayStore.fetch_run(replay_run.replay_run_id)

    assert completed_run.replayed_evidence_count == 1
    assert completed_run.replayed_packet_count == 1
    assert completed_run.replayed_sample_count == 1

    replay_samples = ReplayStore.telemetry_samples(replay_run.replay_run_id)
    assert completed_job.job_type == :replay_telemetry_scope
    assert completed_job.attempt_count == 1
    assert Enum.map(replay_samples, & &1.raw_value) == [20]
  end

  test "reports replay mismatches against live canonical telemetry" do
    binding_set = persist_binding_set_fixture()

    raw_evidence =
      RawEvidence.new(%{
        mission_id: "mission-alpha",
        raw: build_space_packet(42, 3, <<0, 33>>)
      })

    assert {:ok, _live_result} =
             Cadence.IngressTestSupport.process_and_persist_telemetry_ingress(raw_evidence)

    assert {1, nil} =
             Repo.update_all(
               from(sample_row in TelemetrySampleRow,
                 where: sample_row.evidence_id == ^raw_evidence.evidence_id
               ),
               set: [raw_value: %{"value" => 99}, engineering_value: %{"value" => 99}]
             )

    assert {:ok, replay_run} =
             ControlReplay.replay_telemetry_evidence(
               "mission-alpha",
               raw_evidence.evidence_id,
               binding_set.binding_set_id,
               binding_set.version
             )

    diff_report = ReplayDiff.diff_run(replay_run.replay_run_id)

    assert diff_report.compared_count == 1
    assert diff_report.matching_count == 0

    assert diff_report.mismatches == [
             %{
               evidence_id: raw_evidence.evidence_id,
               point_id: "HK.counter",
               replay_raw_value: 33,
               live_raw_value: 99,
               replay_engineering_value: 33,
               live_engineering_value: 99,
               replay_quality_state: "good",
               live_quality_state: "good"
             }
           ]
  end

  # #56: the report is ordered in Elixir (bytewise), not by the database's text collation. Under
  # en_US (CI) the replay query returns HK.a, HK.b, HK.B; bytewise it's HK.B, HK.a, HK.b.
  test "reports missing live samples in bytewise {evidence, point} order" do
    binding_set = persist_binding_set_fixture()

    raw_evidence =
      RawEvidence.new(%{mission_id: "mission-alpha", raw: build_space_packet(42, 4, <<0, 33>>)})

    assert {:ok, _live_result} =
             Cadence.IngressTestSupport.process_and_persist_telemetry_ingress(raw_evidence)

    assert {:ok, replay_run} =
             ControlReplay.replay_telemetry_evidence(
               "mission-alpha",
               raw_evidence.evidence_id,
               binding_set.binding_set_id,
               binding_set.version
             )

    replayed =
      Repo.one!(
        from(row in ReplayTelemetrySampleRow,
          where: row.replay_run_id == ^replay_run.replay_run_id
        )
      )

    for point <- ["HK.b", "HK.B", "HK.a"] do
      replayed
      |> Ecto.put_meta(state: :built)
      |> Map.merge(%{sample_id: "#{replayed.sample_id}-#{point}", point_id: point})
      |> Repo.insert!()
    end

    diff_report = ReplayDiff.diff_run(replay_run.replay_run_id)

    assert diff_report.matching_count == 1
    assert Enum.map(diff_report.missing_live, & &1.point_id) == ["HK.B", "HK.a", "HK.b"]
  end

  test "replays managed capability runtime records into replay tables and operational events" do
    assert_managed_replay("mission-managed-replay")
  end

  # The same replay over a populated version stored as membership (#447): the mission has an
  # organization, so storage infers it and writes artifacts and members, and Replay's reader
  # (fetch_binding_set/3) expands them. Every assertion of the rows-form test above must hold.
  test "replays a populated membership version exactly as the rows form does (#447)" do
    mission_id = "mission-managed-replay-membership"
    persist_mission_scope("org-managed-replay-membership", mission_id)

    assert_managed_replay(mission_id)

    assert "membership" ==
             Repo.one!(
               from(row in "governed_binding_sets",
                 prefix: "management",
                 where:
                   row.mission_id == ^mission_id and row.binding_set_id == "managed-replay-basis",
                 select: row.storage_form
               )
             )

    assert Repo.one!(
             from(member in "governed_binding_set_members",
               prefix: "management",
               where: member.mission_id == ^mission_id,
               select: count(member.id)
             )
           ) > 0
  end

  defp assert_managed_replay(mission_id) do
    source_endpoint = persist_source_endpoint(mission_id)

    binding_set =
      persist_packet_counter_binding_set(mission_id, source_endpoint.source_endpoint_id)

    raw_evidence =
      RawEvidence.new(%{
        mission_id: mission_id,
        source_endpoint_ref: source_endpoint.source_endpoint_id,
        spacecraft_id: source_endpoint.spacecraft_id,
        source_ref: source_endpoint.source_ref,
        receipt_time: DateTime.from_unix!(1_700_001_000, :second),
        raw: build_space_packet(42, 4, <<0, 1>>)
      })

    assert {:ok, _row} = Repo.insert(RawEvidenceRow.changeset(raw_evidence))

    live_capability_record_count =
      Repo.aggregate(ManagedCapabilityRecordRow, :count, :capability_record_id)

    live_action_request_count =
      Repo.aggregate(ManagedActionRequestRow, :count, :action_request_id)

    live_timer_event_count =
      Repo.aggregate(ManagedTimerEventRow, :count, :timer_event_id)

    assert {:ok, replay_run} =
             ControlReplay.replay_telemetry_evidence(
               mission_id,
               raw_evidence.evidence_id,
               binding_set.binding_set_id,
               binding_set.version
             )

    assert replay_run.status == :completed
    assert replay_run.replayed_evidence_count == 1
    assert replay_run.replayed_packet_count == 1
    assert replay_run.replayed_sample_count == 0

    assert Repo.aggregate(ReplayManagedCapabilityRecordRow, :count, :capability_record_id) == 3
    assert Repo.aggregate(ReplayManagedActionRequestRow, :count, :action_request_id) == 1
    assert Repo.aggregate(ReplayManagedTimerEventRow, :count, :timer_event_id) == 2

    assert Repo.aggregate(ManagedCapabilityRecordRow, :count, :capability_record_id) ==
             live_capability_record_count

    assert Repo.aggregate(ManagedActionRequestRow, :count, :action_request_id) ==
             live_action_request_count

    assert Repo.aggregate(ManagedTimerEventRow, :count, :timer_event_id) == live_timer_event_count

    capability_records = ReplayStore.managed_capability_records(replay_run.replay_run_id)
    assert length(capability_records) == 3

    assert Enum.map(capability_records, & &1.family_key) == [
             :packet_counter,
             :packet_counter,
             :packet_counter
           ]

    assert Enum.sort(Enum.map(capability_records, & &1.event_kind)) == [
             :initialized,
             :record_handled,
             :timer_handled
           ]

    initialized_record = Enum.find(capability_records, &(&1.event_kind == :initialized))
    handled_record = Enum.find(capability_records, &(&1.event_kind == :record_handled))
    timer_handled_record = Enum.find(capability_records, &(&1.event_kind == :timer_handled))

    assert DateTime.compare(initialized_record.recorded_at, raw_evidence.receipt_time) == :eq
    assert DateTime.compare(handled_record.recorded_at, raw_evidence.receipt_time) == :eq

    action_requests = ReplayStore.managed_action_requests(replay_run.replay_run_id)
    assert Enum.map(action_requests, & &1.action_kind) == [:schedule_timer]
    assert Enum.map(action_requests, & &1.request_document["timer_key"]) == ["flush"]
    assert DateTime.compare(hd(action_requests).requested_at, raw_evidence.receipt_time) == :eq

    timer_events = ReplayStore.managed_timer_events(replay_run.replay_run_id)
    assert Enum.map(timer_events, & &1.event_kind) == [:scheduled, :fired]
    assert Enum.map(timer_events, & &1.timer_key) == ["flush", "flush"]

    [scheduled_timer_event, fired_timer_event] = timer_events

    assert DateTime.compare(
             scheduled_timer_event.due_at,
             DateTime.add(raw_evidence.receipt_time, 25, :millisecond)
           ) == :eq

    assert DateTime.compare(fired_timer_event.occurred_at, scheduled_timer_event.due_at) == :eq

    assert DateTime.compare(timer_handled_record.recorded_at, fired_timer_event.occurred_at) ==
             :eq

    replay_runtime_events =
      OperationalEvents.list_events(mission_id,
        category: :runtime,
        replay_run_id: replay_run.replay_run_id,
        limit: 20,
        order: :asc
      )

    assert length(replay_runtime_events) == 6

    assert Enum.all?(
             replay_runtime_events,
             &(&1.actor == %{kind: :replay, id: replay_run.replay_run_id})
           )

    assert Enum.all?(
             replay_runtime_events,
             &(map_value(&1.causality, :replay_run_id) == replay_run.replay_run_id)
           )

    assert Enum.all?(
             replay_runtime_events,
             &(map_value(&1.scope, :replay_run_id) == replay_run.replay_run_id)
           )

    assert Enum.frequencies_by(replay_runtime_events, & &1.kind) == %{
             managed_action_requested: 1,
             managed_capability_initialized: 1,
             managed_capability_record_handled: 1,
             managed_capability_timer_handled: 1,
             managed_timer_fired: 1,
             managed_timer_scheduled: 1
           }

    assert Enum.frequencies_by(
             replay_runtime_events,
             &map_value(&1.causality, :source_record_kind)
           ) == %{
             managed_action_request: 1,
             managed_capability_record: 3,
             managed_timer_event: 2
           }

    assert Enum.map(replay_runtime_events, & &1.subject.kind) |> Enum.uniq() == [
             :capability_instance
           ]
  end

  defp map_value(map, key) when is_map(map) and is_atom(key) do
    Map.get(map, key) || Map.get(map, Atom.to_string(key))
  end

  defp persist_binding_set_fixture do
    packet_definition =
      PacketDefinition.new(%{
        mission_id: "mission-alpha",
        packet_definition_id: "hk-replay",
        packet_name: "HK",
        apid: 42,
        fields: [%{name: "counter", offset_bits: 0, size_bits: 16, data_type: :uint}]
      })

    binding_set =
      BindingSet.new(%{
        mission_id: "mission-alpha",
        binding_set_id: "mission-alpha-replay",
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

  defp replay_run(mission_id, replay_run_id, started_at) do
    Run.new(%{
      replay_run_id: replay_run_id,
      mission_id: mission_id,
      binding_set_id: mission_id <> "-binding-set",
      binding_set_version: 1,
      status: :completed,
      replayed_evidence_count: 1,
      replayed_packet_count: 1,
      replayed_sample_count: 1,
      started_at: started_at,
      completed_at: DateTime.add(started_at, 60, :second)
    })
  end

  defp persist_packet_counter_binding_set(mission_id, source_endpoint_ref) do
    binding_set =
      BindingSet.new(%{
        mission_id: mission_id,
        binding_set_id: "managed-replay-basis",
        version: 1,
        capability_instances: [
          CapabilityInstance.new(%{
            capability_instance_id: "packet-counter-managed-replay",
            family_key: :packet_counter,
            target_scope: :source_endpoint,
            source_endpoint_ref: source_endpoint_ref,
            capability_config:
              CapabilityConfig.inline(%{
                "metric_name" => "packet_window",
                "flush_interval_ms" => 25
              })
          })
        ],
        rules: [
          BindingRule.new(%{
            binding_rule_id: "packet-counter-replay-rule",
            capability_instance_id: "packet-counter-managed-replay",
            selector: %{
              scope: %{target_scope: :source_endpoint, source_endpoint_ref: source_endpoint_ref},
              match: %{packet_kind: :space_packet, apid: 42}
            },
            fanout_mode: :multi,
            priority: 10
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

  defp persist_source_endpoint(mission_id) do
    spacecraft =
      Spacecraft.new(%{
        spacecraft_id: "sc-" <> mission_id,
        mission_id: mission_id,
        display_name: "SC " <> mission_id
      })

    assert {:ok, _persisted_spacecraft} = SpacecraftStore.persist_spacecraft(spacecraft)

    source_endpoint =
      SourceEndpoint.new(%{
        source_endpoint_id: "endpoint-" <> mission_id,
        mission_id: mission_id,
        spacecraft_id: "sc-" <> mission_id,
        source_ref: "provider/" <> mission_id
      })

    # The stored endpoint: it carries the mission's organization when the mission has one.
    assert {:ok, persisted} = Cadence.SourceEndpointFixtures.persist(source_endpoint)

    persisted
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
