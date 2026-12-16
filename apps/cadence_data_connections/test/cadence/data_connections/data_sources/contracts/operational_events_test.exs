defmodule Cadence.DataConnections.DataSources.Contracts.OperationalEventsTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Flight.DataSources.DataBindingEvent

  alias Cadence.DataConnections.DataSources.Contracts.OperationalEvents, as: BindingEvents

  test "builds a canonical source-binding lifecycle event envelope" do
    occurred_at = ~U[2026-06-21 21:00:00Z]

    binding_event =
      DataBindingEvent.new(%{
        data_binding_event_id: "data-binding-event-1",
        binding_id: "flight-telemetry",
        organization_id: "org-1",
        mission_id: "mission-1",
        event_type: :changed,
        previous_status: :active,
        current_status: :active,
        previous_binding_version: 1,
        current_binding_version: 2,
        previous_logical_source: :telemetry,
        current_logical_source: :telemetry,
        previous_realm: :flight,
        current_realm: :flight,
        previous_data_source_id: "questdb-v1",
        current_data_source_id: "questdb-v2",
        previous_dataset: "flight-v1",
        current_dataset: "flight-v2",
        previous_priority: 0,
        current_priority: 1,
        previous_active_from: ~U[2026-06-21 20:00:00Z],
        current_active_from: ~U[2026-06-21 21:00:00Z],
        actor_id: "operator-1",
        occurred_at: occurred_at,
        payload: %{"change_request_id" => "CR-42"}
      })

    event = BindingEvents.from_data_binding_event(binding_event)

    assert event.event_id == "operational_event:data_source_binding_event:data-binding-event-1"
    assert event.category == :data_source
    assert event.kind == :source_binding_changed
    assert event.severity == :info
    assert event.actor == %{kind: :user, id: "operator-1"}
    assert event.subject == %{kind: :source_binding, id: "flight-telemetry"}

    assert event.scope == %{
             logical_source: :telemetry,
             source_binding_id: "flight-telemetry",
             data_source_id: "questdb-v2",
             data_realm: :flight,
             dataset: "flight-v2"
           }

    assert event.causality == %{
             correlation_id: "flight-telemetry",
             source_record_kind: :data_source_binding_event,
             source_record_id: "data-binding-event-1"
           }

    assert Map.delete(event.previous, :active_from) == %{
             status: :active,
             binding_version: 1,
             logical_source: :telemetry,
             realm: :flight,
             data_source_id: "questdb-v1",
             dataset: "flight-v1",
             priority: 0,
             active_to: nil
           }

    assert DateTime.compare(event.previous.active_from, ~U[2026-06-21 20:00:00Z]) == :eq

    assert Map.delete(event.current, :active_from) == %{
             status: :active,
             binding_version: 2,
             logical_source: :telemetry,
             realm: :flight,
             data_source_id: "questdb-v2",
             dataset: "flight-v2",
             priority: 1,
             active_to: nil
           }

    assert DateTime.compare(event.current.active_from, ~U[2026-06-21 21:00:00Z]) == :eq

    assert event.payload.lifecycle_payload == %{"change_request_id" => "CR-42"}
    assert event.metadata == %{"change_request_id" => "CR-42"}
  end
end
