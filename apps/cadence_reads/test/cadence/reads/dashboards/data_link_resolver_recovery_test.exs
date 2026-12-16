# planes:home reads
# Pinned: it needs the Reads fact consumers that project mission events (they move with E11b).
defmodule Cadence.Workspace.Dashboards.DataLinkResolverRecoveryTest do
  use Cadence.RuntimeCase, async: false, support: Cadence.ControlRuntimeTestSupport

  import Cadence.DataLinkResolverFixtures

  alias Cadence.Contacts.Execution
  alias Cadence.Contacts.Schedule
  alias Cadence.Contacts.Schedule.Contracts.ScheduledContact
  alias Cadence.Contribution.Dashboards.DataLink
  alias Cadence.Workspace.Dashboards.{DataLinkInspector, DataLinkResolver}
  alias Cadence.Workspace.MissionEvents, as: MissionEventReads

  test "does not resolve mission events or contacts outside the requested organization and mission" do
    organization_id = "org-resolver-events-scope-a"
    mission_id = "mission-resolver-events-scope-a"
    persist_mission_scope(organization_id, mission_id)

    scheduled_contact =
      ScheduledContact.new(%{
        scheduled_contact_id: "resolver-scope-contact",
        mission_id: mission_id,
        source_endpoint_refs: ["source-endpoint-alpha"],
        paths: contact_paths("source-endpoint-alpha"),
        starts_at: ~U[2026-06-20 12:00:00Z],
        ends_at: ~U[2026-06-20 12:10:00Z]
      })

    assert {:ok, _scheduled_contact} =
             Schedule.persist_scheduled_contact(organization_id, scheduled_contact)

    assert {:ok, _canceled_contact} =
             Execution.cancel_scheduled_contact(
               organization_id,
               mission_id,
               scheduled_contact.scheduled_contact_id,
               reason: "weather"
             )

    [mission_event] = MissionEventReads.list_for_mission(organization_id, mission_id, order: :asc)
    persist_mission_scope("org-resolver-events-scope-b", "mission-resolver-events-scope-b")

    assert {:error, event_inspector} =
             DataLinkResolver.resolve(
               %DataLink{
                 label: "Mission event",
                 target: :mission_event,
                 target_id: mission_event.mission_event_id
               },
               organization_id: "org-resolver-events-scope-b",
               mission_id: "mission-resolver-events-scope-b"
             )

    assert event_inspector.status == :missing

    assert {:error, contact_inspector} =
             DataLinkResolver.resolve(
               %DataLink{
                 label: "Contact",
                 target: :contact,
                 target_id: scheduled_contact.scheduled_contact_id
               },
               organization_id: "org-resolver-events-scope-b",
               mission_id: "mission-resolver-events-scope-b"
             )

    assert contact_inspector.status == :missing
  end

  test "returns a missing inspector for stale dashboard link ids" do
    inspector = DataLinkResolver.missing("stale-link-1")

    assert %DataLinkInspector{} = inspector
    assert inspector.status == :missing
    assert inspector.title == "Data link"
    assert inspector.target == :data_link
    assert inspector.target_id == "stale-link-1"
    assert row_value(inspector.rows, "Link") == "stale-link-1"
    assert inspector.related_links == []
  end

  test "returns an unsupported inspector for invalid data-link targets" do
    link = %DataLink{label: "Command", target: :command, target_id: "cmd-1"}

    assert {:error, inspector} =
             DataLinkResolver.resolve(link,
               organization_id: "org-resolver-unsupported",
               mission_id: "mission-resolver-unsupported"
             )

    assert inspector.status == :unsupported
    assert inspector.target == :command
    assert inspector.target_id == "cmd-1"
  end
end
