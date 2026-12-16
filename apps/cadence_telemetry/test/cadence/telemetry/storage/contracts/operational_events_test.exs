defmodule Cadence.Telemetry.Storage.Contracts.OperationalEventsTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Telemetry.Storage.Contracts.OperationalEvents, as: TelemetryEvents

  alias Cadence.Telemetry.Storage.Contracts.ObservationIdentityDecisionEvent

  test "builds a canonical observation identity decision event envelope" do
    occurred_at = ~U[2026-06-22 12:10:00Z]

    decision_event =
      ObservationIdentityDecisionEvent.new(%{
        decision_event_id: "decision-event-1",
        observation_identity_id: "identity-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        realm: :replay,
        replay_run_id: "replay-1",
        data_source_id: "replay-questdb",
        binding_id: "replay-telemetry",
        observable_id: "HK.counter",
        point_id: "HK.counter",
        spacecraft_id: "sc-1",
        decision: :mark_conflict,
        decision_reason: "operator_reviewed_conflict",
        actor_id: "ops-1",
        actor_kind: "operator",
        evidence_ref: %{"ticket_id" => "ticket-1"},
        previous_state: %{"validity_state" => "canonical"},
        new_state: %{"validity_state" => "conflict"},
        occurred_at: occurred_at
      })

    event = TelemetryEvents.from_observation_identity_decision_event(decision_event)

    assert event.event_id ==
             "operational_event:telemetry_observation_identity_decision_event:decision-event-1"

    assert event.category == :telemetry
    assert event.kind == :telemetry_observation_marked_conflict
    assert event.severity == :warning
    assert event.actor == %{kind: :user, id: "ops-1"}
    assert event.subject == %{kind: :telemetry_point, id: "HK.counter"}

    assert event.scope == %{
             logical_source: :telemetry,
             data_source_id: "replay-questdb",
             source_binding_id: "replay-telemetry",
             data_realm: :replay,
             replay_run_id: "replay-1",
             point_id: "HK.counter",
             spacecraft_id: "sc-1"
           }

    assert event.causality == %{
             correlation_id: "identity-1",
             source_record_kind: :telemetry_observation_identity_decision_event,
             source_record_id: "decision-event-1",
             replay_run_id: "replay-1"
           }

    assert event.payload.decision == :mark_conflict
    assert event.payload.decision_reason == "operator_reviewed_conflict"
    assert event.previous == %{"validity_state" => "canonical"}
    assert event.current == %{"validity_state" => "conflict"}
    assert event.metadata == %{evidence_ref: %{"ticket_id" => "ticket-1"}}
  end
end
