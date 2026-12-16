defmodule Cadence.Telemetry.Limits.Contracts.OperationalEventsTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Telemetry.Limits.Contracts.DefinitionLifecycleEvent
  alias Cadence.Telemetry.Limits.Contracts.OperationalEvents, as: LimitEvents

  test "builds a canonical limit definition lifecycle event envelope" do
    observed_at = DateTime.from_unix!(1_700_060_100, :second)
    active_from = DateTime.from_unix!(1_700_060_200, :second)

    lifecycle_event =
      DefinitionLifecycleEvent.new(%{
        limit_definition_lifecycle_event_id: "limit-lifecycle-1",
        definition_activation_key: "limit-activation-key-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        point_id: "HK.counter",
        limit_set_name: "ops",
        scope_type: :spacecraft,
        scope_ref: "SC-1",
        realm: :flight,
        event_type: :activated,
        limit_definition_id: "counter-limits",
        limit_definition_version: 2,
        previous_limit_definition_id: "counter-limits",
        previous_limit_definition_version: 1,
        active_from: active_from,
        reason: :definition_persisted,
        observed_at: observed_at,
        payload: %{"change_request" => "CR-17"}
      })

    event = LimitEvents.from_limit_definition_lifecycle_event(lifecycle_event)

    assert event.event_id ==
             "operational_event:limit_definition_lifecycle_event:limit-lifecycle-1"

    assert event.organization_id == "org-1"
    assert event.mission_id == "mission-1"
    assert DateTime.compare(event.occurred_at, observed_at) == :eq
    assert DateTime.compare(event.effective_at, active_from) == :eq
    assert event.category == :limits
    assert event.kind == :limit_definition_activated
    assert event.severity == :info
    assert event.actor == %{kind: :system}
    assert event.subject == %{kind: :limit_definition, id: "counter-limits"}

    assert event.scope == %{
             point_id: "HK.counter",
             limit_set_name: "ops",
             scope_type: :spacecraft,
             scope_ref: "SC-1",
             data_realm: :flight
           }

    assert event.causality == %{
             correlation_id: "limit-activation-key-1",
             source_record_kind: :limit_definition_lifecycle_event,
             source_record_id: "limit-lifecycle-1"
           }

    assert event.previous == %{
             limit_definition_id: "counter-limits",
             limit_definition_version: 1
           }

    assert event.current == %{
             limit_definition_id: "counter-limits",
             limit_definition_version: 2,
             active_from: lifecycle_event.active_from,
             active_to: nil,
             reason: :definition_persisted
           }

    assert event.metadata == %{"change_request" => "CR-17"}
  end
end
