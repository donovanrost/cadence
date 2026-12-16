defmodule Cadence.Contacts.Schedule.Contracts.OperationalEventsTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Contacts.Schedule.Contracts.{ContactAction, RealizedContact, ScheduledContact}

  alias Cadence.Contacts.Schedule.Contracts.OperationalEvents, as: ContactEvents

  test "builds canonical contact interval envelopes" do
    starts_at = ~U[2026-06-30 12:00:00Z]
    ends_at = ~U[2026-06-30 12:10:00Z]
    recorded_at = ~U[2026-06-30 11:59:58Z]

    scheduled_contact =
      ScheduledContact.new(%{
        scheduled_contact_id: "scheduled-contact-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        source_endpoint_refs: ["endpoint-a"],
        starts_at: starts_at,
        ends_at: ends_at,
        provider_contact_ref: "provider-pass-1",
        lifecycle_state: :scheduled,
        metadata: %{"operator_label" => "alpha"}
      })

    scheduled_event =
      ContactEvents.from_scheduled_contact_interval(scheduled_contact, recorded_at)

    assert scheduled_event.event_id ==
             "operational_event:scheduled_contact_interval:scheduled-contact-1"

    assert scheduled_event.organization_id == "org-1"
    assert scheduled_event.mission_id == "mission-1"
    assert scheduled_event.occurred_at == starts_at
    assert scheduled_event.recorded_at == recorded_at
    assert scheduled_event.effective_at == starts_at
    assert scheduled_event.category == :contact
    assert scheduled_event.kind == :scheduled_contact_interval
    assert scheduled_event.subject == %{kind: :contact, id: "scheduled-contact-1"}
    assert scheduled_event.scope.contact_id == "scheduled-contact-1"
    assert scheduled_event.scope.source_endpoint_refs == ["endpoint-a"]

    assert scheduled_event.causality == %{
             correlation_id: "scheduled-contact-1",
             source_record_kind: :scheduled_contact,
             source_record_id: "scheduled-contact-1"
           }

    assert scheduled_event.current.scheduled_contact_id == "scheduled-contact-1"
    assert scheduled_event.current.starts_at == starts_at
    assert scheduled_event.current.ends_at == ends_at
    assert scheduled_event.current.status == :scheduled
    assert scheduled_event.current.provider_contact_ref == "provider-pass-1"

    realized_contact =
      RealizedContact.new(%{
        realized_contact_id: "realized-contact-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        scheduled_contact_id: "scheduled-contact-1",
        source_endpoint_refs: ["endpoint-a"],
        realized_at: starts_at,
        initial_time: starts_at,
        lifecycle_state: :active,
        clock_mode: :replay,
        metadata: %{"stopped_at" => DateTime.to_iso8601(ends_at)}
      })

    realized_event = ContactEvents.from_realized_contact_interval(realized_contact, recorded_at)

    assert realized_event.event_id ==
             "operational_event:realized_contact_interval:realized-contact-1"

    assert realized_event.category == :contact
    assert realized_event.kind == :realized_contact_interval
    assert realized_event.subject == %{kind: :contact, id: "realized-contact-1"}

    assert realized_event.causality == %{
             correlation_id: "realized-contact-1",
             source_record_kind: :realized_contact,
             source_record_id: "realized-contact-1"
           }

    assert realized_event.current.realized_contact_id == "realized-contact-1"
    assert realized_event.current.scheduled_contact_id == "scheduled-contact-1"
    assert realized_event.current.starts_at == starts_at
    assert realized_event.current.ends_at == DateTime.to_iso8601(ends_at)
    assert realized_event.current.status == :active
    assert realized_event.current.clock_mode == :replay
  end

  test "builds canonical contact action envelopes" do
    occurred_at = ~U[2026-06-30 12:08:00Z]

    contact_action =
      ContactAction.new(%{
        contact_action_id: "contact-action-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        scheduled_contact_id: "scheduled-contact-1",
        realized_contact_id: "realized-contact-1",
        action_kind: :realized_contact_ended_early,
        reason: "operator stop",
        actor: %{kind: :user, id: "operator-1"},
        metadata: %{ended_early?: true},
        occurred_at: occurred_at
      })

    event = ContactEvents.from_contact_action(contact_action)

    assert event.event_id == "operational_event:contact_action:contact-action-1"
    assert event.organization_id == "org-1"
    assert event.mission_id == "mission-1"
    assert event.occurred_at == occurred_at
    assert event.recorded_at == occurred_at
    assert event.effective_at == occurred_at
    assert event.category == :contact
    assert event.kind == :realized_contact_ended_early
    assert event.severity == :warning
    assert event.actor == %{kind: :user, id: "operator-1"}
    assert event.subject == %{kind: :contact, id: "realized-contact-1"}

    assert event.scope == %{
             contact_id: "realized-contact-1",
             scheduled_contact_id: "scheduled-contact-1",
             realized_contact_id: "realized-contact-1"
           }

    assert event.causality == %{
             correlation_id: "realized-contact-1",
             source_record_kind: :contact_action,
             source_record_id: "contact-action-1"
           }

    assert event.current.contact_action_id == "contact-action-1"
    assert event.current.action_kind == :realized_contact_ended_early
    assert event.current.reason == "operator stop"
    assert event.current.actor == %{kind: :user, id: "operator-1"}
    assert event.current.action_metadata == %{ended_early?: true}
    assert event.metadata == %{ended_early?: true}
  end
end
