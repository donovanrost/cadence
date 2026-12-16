defmodule Cadence.MissionRuntime.Engine.Contracts.ManagedOperationalEventsTest do
  use Cadence.UnitCase, async: true

  alias Cadence.MissionRuntime.Engine.Contracts.ManagedOperationalEvents, as: ManagedEvents

  alias Cadence.MissionRuntime.Engine.Contracts.{
    ManagedActionRequest,
    ManagedCapabilityRecord,
    ManagedTimerEvent
  }

  test "builds replay-scoped managed runtime event envelopes" do
    occurred_at = ~U[2026-06-30 12:10:01Z]

    capability_record = %ManagedCapabilityRecord{
      capability_record_id: "managed-record-1",
      mission_id: "mission-1",
      capability_instance_id: "packet-counter-1",
      family_key: :packet_counter,
      activation_id: "activation-1",
      binding_set_id: "binding-set-1",
      binding_set_version: 4,
      partition_affinity: :source_endpoint,
      partition_value: "endpoint-a",
      event_kind: :record_handled,
      packet_id: "packet-1",
      evidence_id: "evidence-1",
      emitted_record_kinds: [:telemetry_sample],
      emitted_record_count: 1,
      action_request_count: 1,
      state_snapshot: %{count: 1},
      recorded_at: occurred_at,
      metadata: %{source: :replay}
    }

    action_request = %ManagedActionRequest{
      action_request_id: "managed-action-1",
      mission_id: "mission-1",
      capability_instance_id: "packet-counter-1",
      family_key: :packet_counter,
      activation_id: "activation-1",
      binding_set_id: "binding-set-1",
      binding_set_version: 4,
      partition_affinity: :source_endpoint,
      partition_value: "endpoint-a",
      action_kind: :schedule_timer,
      packet_id: "packet-1",
      evidence_id: "evidence-1",
      request_document: %{"timer_key" => "flush"},
      requested_at: occurred_at
    }

    timer_record = %ManagedTimerEvent{
      timer_event_id: "managed-timer-1",
      mission_id: "mission-1",
      capability_instance_id: "packet-counter-1",
      family_key: :packet_counter,
      activation_id: "activation-1",
      binding_set_id: "binding-set-1",
      binding_set_version: 4,
      partition_affinity: :source_endpoint,
      partition_value: "endpoint-a",
      timer_key: "flush",
      event_kind: :fired,
      packet_id: "packet-1",
      evidence_id: "evidence-1",
      due_at: occurred_at,
      occurred_at: occurred_at,
      metadata: %{attempt: 1}
    }

    capability_event =
      ManagedEvents.from_managed_capability_record(capability_record, "replay-run-1")

    action_event = ManagedEvents.from_managed_action_request(action_request, "replay-run-1")
    timer_event = ManagedEvents.from_managed_timer_event(timer_record, "replay-run-1")

    assert capability_event.event_id ==
             "operational_event:managed_capability_record:replay-run-1:managed-record-1"

    assert capability_event.category == :runtime
    assert capability_event.kind == :managed_capability_record_handled
    assert capability_event.actor == %{kind: :replay, id: "replay-run-1"}
    assert capability_event.subject == %{kind: :capability_instance, id: "packet-counter-1"}
    assert capability_event.scope.replay_run_id == "replay-run-1"
    assert capability_event.causality.replay_run_id == "replay-run-1"
    assert capability_event.causality.source_record_kind == :managed_capability_record
    assert capability_event.current.state_snapshot == %{count: 1}

    assert action_event.kind == :managed_action_requested
    assert action_event.causality.source_record_kind == :managed_action_request
    assert action_event.current.request_document == %{"timer_key" => "flush"}
    assert action_event.current.replay_run_id == "replay-run-1"

    assert timer_event.kind == :managed_timer_fired
    assert timer_event.causality.source_record_kind == :managed_timer_event
    assert timer_event.current.timer_key == "flush"
    assert timer_event.current.replay_run_id == "replay-run-1"
  end
end
