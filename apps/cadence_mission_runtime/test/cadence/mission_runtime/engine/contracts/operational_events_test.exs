defmodule Cadence.MissionRuntime.Engine.Contracts.OperationalEventsTest do
  use Cadence.UnitCase, async: true

  alias Cadence.MissionRuntime.Engine.Contracts.OperationalEvents, as: TransportEvents

  alias Cadence.MissionRuntime.Engine.Contracts.{
    TransportActionRequest,
    TransportCapabilityRecord,
    TransportTimerEvent
  }

  test "builds canonical transport action request envelopes" do
    requested_at = ~U[2026-06-30 12:09:00Z]

    action_request = %TransportActionRequest{
      action_request_id: "transport-action-1",
      mission_id: "mission-1",
      realized_contact_id: "realized-contact-1",
      path_id: "uplink-path-1",
      capability_instance_id: "uplink-gateway-1",
      family_key: :uplink_gateway,
      activation_id: "activation-1",
      binding_set_id: "binding-set-1",
      binding_set_version: 4,
      partition_affinity: :source_endpoint,
      partition_value: "endpoint-a",
      command_release_attempt_id: "release-attempt-1",
      command_request_id: "command-request-1",
      source_endpoint_ref: "endpoint-a",
      command_name: "NOOP",
      signal_phase: :completion,
      action_kind: :uplink_request,
      request_document: %{"transfer_frame_count" => 1},
      requested_at: requested_at,
      metadata: %{timer_key: "cop1"}
    }

    event = TransportEvents.from_transport_action_request(action_request)

    assert event.event_id == "operational_event:transport_action_request:transport-action-1"
    assert event.mission_id == "mission-1"
    assert event.occurred_at == requested_at
    assert event.recorded_at == requested_at
    assert event.effective_at == requested_at
    assert event.category == :comms
    assert event.kind == :transport_action_requested
    assert event.severity == :info
    assert event.actor == %{kind: :system}
    assert event.subject == %{kind: :transport, id: "uplink-gateway-1"}

    assert event.scope == %{
             contact_id: "realized-contact-1",
             realized_contact_id: "realized-contact-1",
             path_id: "uplink-path-1",
             capability_instance_id: "uplink-gateway-1",
             source_endpoint_ref: "endpoint-a",
             binding_set_id: "binding-set-1",
             activation_id: "activation-1"
           }

    assert event.causality == %{
             correlation_id: "release-attempt-1",
             causation_event_id: "release-attempt-1",
             source_record_kind: :transport_action_request,
             source_record_id: "transport-action-1"
           }

    assert event.current.action_request_id == "transport-action-1"
    assert event.current.action_kind == :uplink_request
    assert event.current.command_release_attempt_id == "release-attempt-1"
    assert event.current.command_request_id == "command-request-1"
    assert event.current.request_document == %{"transfer_frame_count" => 1}
    assert event.metadata == %{timer_key: "cop1"}
  end

  test "builds canonical transport capability record envelopes" do
    recorded_at = ~U[2026-06-30 12:08:30Z]

    capability_record = %TransportCapabilityRecord{
      transport_record_id: "transport-record-1",
      mission_id: "mission-1",
      realized_contact_id: "realized-contact-1",
      path_id: "uplink-path-1",
      capability_instance_id: "uplink-gateway-1",
      family_key: :uplink_gateway,
      activation_id: "activation-1",
      binding_set_id: "binding-set-1",
      binding_set_version: 4,
      partition_affinity: :source_endpoint,
      partition_value: "endpoint-a",
      event_kind: :control_input_handled,
      timer_key: "cop1-timeout",
      emitted_record_kinds: [:transfer_frame],
      emitted_record_count: 1,
      action_request_count: 2,
      state_snapshot: %{active?: true, last_control_command: :resume},
      recorded_at: recorded_at,
      metadata: %{interaction: :control_input}
    }

    event = TransportEvents.from_transport_capability_record(capability_record)

    assert event.event_id == "operational_event:transport_capability_record:transport-record-1"
    assert event.mission_id == "mission-1"
    assert event.occurred_at == recorded_at
    assert event.recorded_at == recorded_at
    assert event.effective_at == recorded_at
    assert event.category == :comms
    assert event.kind == :transport_control_input_handled
    assert event.severity == :info
    assert event.actor == %{kind: :system}
    assert event.subject == %{kind: :transport, id: "uplink-gateway-1"}

    assert event.scope == %{
             contact_id: "realized-contact-1",
             realized_contact_id: "realized-contact-1",
             path_id: "uplink-path-1",
             capability_instance_id: "uplink-gateway-1",
             binding_set_id: "binding-set-1",
             activation_id: "activation-1",
             timer_key: "cop1-timeout"
           }

    assert event.causality == %{
             correlation_id: "uplink-gateway-1",
             source_record_kind: :transport_capability_record,
             source_record_id: "transport-record-1"
           }

    assert event.current.transport_record_id == "transport-record-1"
    assert event.current.event_kind == :control_input_handled
    assert event.current.emitted_record_kinds == [:transfer_frame]
    assert event.current.emitted_record_count == 1
    assert event.current.action_request_count == 2
    assert event.current.state_snapshot == %{active?: true, last_control_command: :resume}
    assert event.current.record_metadata == %{interaction: :control_input}
    assert event.metadata == %{interaction: :control_input}
  end

  test "builds canonical transport timer event envelopes" do
    due_at = ~U[2026-06-30 12:10:00Z]
    occurred_at = ~U[2026-06-30 12:10:01Z]

    timer_event = %TransportTimerEvent{
      timer_event_id: "transport-timer-1",
      mission_id: "mission-1",
      realized_contact_id: "realized-contact-1",
      path_id: "uplink-path-1",
      capability_instance_id: "uplink-gateway-1",
      family_key: :uplink_gateway,
      activation_id: "activation-1",
      binding_set_id: "binding-set-1",
      binding_set_version: 4,
      partition_affinity: :source_endpoint,
      partition_value: "endpoint-a",
      timer_key: "cop1-timeout",
      event_kind: :fired,
      due_at: due_at,
      occurred_at: occurred_at,
      metadata: %{sequence_number: 42}
    }

    event = TransportEvents.from_transport_timer_event(timer_event)

    assert event.event_id == "operational_event:transport_timer_event:transport-timer-1"
    assert event.mission_id == "mission-1"
    assert event.occurred_at == occurred_at
    assert event.recorded_at == occurred_at
    assert event.effective_at == occurred_at
    assert event.category == :comms
    assert event.kind == :transport_timer_fired
    assert event.severity == :info
    assert event.actor == %{kind: :system}
    assert event.subject == %{kind: :transport, id: "uplink-gateway-1"}

    assert event.scope == %{
             contact_id: "realized-contact-1",
             realized_contact_id: "realized-contact-1",
             path_id: "uplink-path-1",
             capability_instance_id: "uplink-gateway-1",
             binding_set_id: "binding-set-1",
             activation_id: "activation-1",
             timer_key: "cop1-timeout"
           }

    assert event.causality == %{
             correlation_id: "uplink-gateway-1:cop1-timeout",
             source_record_kind: :transport_timer_event,
             source_record_id: "transport-timer-1"
           }

    assert event.current.timer_event_id == "transport-timer-1"
    assert event.current.event_kind == :fired
    assert event.current.due_at == due_at
    assert event.current.occurred_at == occurred_at
    assert event.current.timer_metadata == %{sequence_number: 42}
    assert event.metadata == %{sequence_number: 42}
  end

  test "builds replay-scoped native transport event envelopes" do
    occurred_at = ~U[2026-06-30 12:10:01Z]

    capability_record = %TransportCapabilityRecord{
      transport_record_id: "transport-record-1",
      mission_id: "mission-1",
      realized_contact_id: "realized-contact-1",
      path_id: "uplink-path-1",
      capability_instance_id: "uplink-gateway-1",
      family_key: :uplink_gateway,
      activation_id: "activation-1",
      binding_set_id: "binding-set-1",
      binding_set_version: 4,
      partition_affinity: :source_endpoint,
      partition_value: "endpoint-a",
      event_kind: :initialized,
      emitted_record_kinds: [],
      emitted_record_count: 0,
      action_request_count: 0,
      state_snapshot: %{active?: true},
      recorded_at: occurred_at,
      metadata: %{source: :replay}
    }

    action_request = %TransportActionRequest{
      action_request_id: "transport-action-1",
      mission_id: "mission-1",
      realized_contact_id: "realized-contact-1",
      path_id: "uplink-path-1",
      capability_instance_id: "uplink-gateway-1",
      family_key: :uplink_gateway,
      activation_id: "activation-1",
      binding_set_id: "binding-set-1",
      binding_set_version: 4,
      partition_affinity: :source_endpoint,
      partition_value: "endpoint-a",
      action_kind: :uplink_request,
      request_document: %{"frame_count" => 1},
      requested_at: occurred_at,
      metadata: %{source: :replay}
    }

    timer_event = %TransportTimerEvent{
      timer_event_id: "transport-timer-1",
      mission_id: "mission-1",
      realized_contact_id: "realized-contact-1",
      path_id: "uplink-path-1",
      capability_instance_id: "uplink-gateway-1",
      family_key: :uplink_gateway,
      activation_id: "activation-1",
      binding_set_id: "binding-set-1",
      binding_set_version: 4,
      partition_affinity: :source_endpoint,
      partition_value: "endpoint-a",
      timer_key: "cop1-timeout",
      event_kind: :fired,
      occurred_at: occurred_at,
      metadata: %{source: :replay}
    }

    capability_event =
      TransportEvents.from_transport_capability_record(capability_record, "replay-1")

    action_event = TransportEvents.from_transport_action_request(action_request, "replay-1")
    timer_event = TransportEvents.from_transport_timer_event(timer_event, "replay-1")

    assert capability_event.event_id ==
             "operational_event:transport_capability_record:replay-1:transport-record-1"

    assert action_event.event_id ==
             "operational_event:transport_action_request:replay-1:transport-action-1"

    assert timer_event.event_id ==
             "operational_event:transport_timer_event:replay-1:transport-timer-1"

    for event <- [capability_event, action_event, timer_event] do
      assert event.actor == %{kind: :replay, id: "replay-1"}
      assert event.scope.replay_run_id == "replay-1"
      assert event.causality.replay_run_id == "replay-1"
      assert event.payload.replay_run_id == "replay-1"
      assert event.current.replay_run_id == "replay-1"
      assert event.metadata.replay_run_id == "replay-1"
    end
  end
end
