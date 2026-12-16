# planes:home reads
# Imports Cadence.OperationalEventsFixtures, a Control support module (it builds Control rows).
defmodule Cadence.Workspace.OperationalIntervals.TransportTest do
  use Cadence.DataCase, async: true

  import Cadence.OperationalEventsFixtures

  alias Cadence.MissionRuntime.Engine.Contracts.OperationalEvents, as: TransportEvents
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.TransportIntervals

  setup do
    organization_id =
      "org-operational-events-" <> Integer.to_string(System.unique_integer([:positive]))

    mission_id =
      "operational-events-" <> Integer.to_string(System.unique_integer([:positive]))

    persist_mission_scope(organization_id, mission_id)

    %{organization_id: organization_id, mission_id: mission_id}
  end

  test "projects transport execution intervals from canonical operational events", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    initialized_at = ~U[2026-06-30 12:00:00Z]
    control_at = ~U[2026-06-30 12:05:00Z]
    other_transport_at = ~U[2026-06-30 12:02:00Z]

    assert {:ok, _event} =
             transport_capability_record(
               mission_id,
               "transport-record-1",
               "uplink-heartbeat",
               :initialized,
               initialized_at,
               state_snapshot: %{active?: true, heartbeat_count: 0}
             )
             |> TransportEvents.from_transport_capability_record()
             |> OperationalEvents.persist_event()

    assert {:ok, _event} =
             transport_capability_record(
               mission_id,
               "transport-record-2",
               "uplink-heartbeat",
               :control_input_handled,
               control_at,
               state_snapshot: %{active?: false, last_control_command: :pause},
               metadata: %{interaction: :control_input}
             )
             |> TransportEvents.from_transport_capability_record()
             |> OperationalEvents.persist_event()

    assert {:ok, _event} =
             transport_capability_record(
               mission_id,
               "transport-record-3",
               "downlink-heartbeat",
               :initialized,
               other_transport_at,
               path_id: "downlink-path-alpha",
               state_snapshot: %{active?: true, heartbeat_count: 0}
             )
             |> TransportEvents.from_transport_capability_record()
             |> OperationalEvents.persist_event()

    [first_interval, second_interval] =
      TransportIntervals.transport_execution_intervals(organization_id, mission_id,
        capability_instance_id: "uplink-heartbeat",
        order: :asc
      )

    assert first_interval.kind == :transport_execution
    assert first_interval.subject_kind == :transport
    assert first_interval.subject_id == "uplink-heartbeat"
    assert DateTime.compare(first_interval.starts_at, initialized_at) == :eq
    assert DateTime.compare(first_interval.ends_at, control_at) == :eq
    assert first_interval.superseded_by_event_id == second_interval.source_event_id
    assert first_interval.payload["transport_record_id"] == "transport-record-1"
    assert first_interval.payload["contact_id"] == "realized-contact-1"
    assert first_interval.payload["path_id"] == "uplink-path-alpha"
    assert first_interval.payload["event_kind"] == "initialized"
    assert first_interval.payload["family_key"] == "heartbeat_monitor"

    assert first_interval.payload["state_snapshot"] == %{
             "active?" => true,
             "heartbeat_count" => 0
           }

    assert first_interval.metadata["source_record_kind"] == :transport_capability_record
    assert first_interval.metadata["source_record_id"] == "transport-record-1"
    assert first_interval.metadata["event_kind"] == :transport_initialized

    assert second_interval.payload["transport_record_id"] == "transport-record-2"
    assert second_interval.payload["event_kind"] == "control_input_handled"

    assert second_interval.payload["state_snapshot"] == %{
             "active?" => false,
             "last_control_command" => "pause"
           }

    assert is_nil(second_interval.ends_at)

    [active_before_control] =
      TransportIntervals.transport_execution_intervals(organization_id, mission_id,
        at: ~U[2026-06-30 12:03:00Z],
        capability_instance_id: "uplink-heartbeat"
      )

    assert active_before_control.payload["transport_record_id"] == "transport-record-1"

    [paused_interval] =
      TransportIntervals.transport_execution_intervals(organization_id, mission_id,
        event_kind: :control_input_handled
      )

    assert paused_interval.subject_id == "uplink-heartbeat"
    assert paused_interval.payload["record_metadata"] == %{"interaction" => "control_input"}

    [downlink_interval] =
      TransportIntervals.transport_execution_intervals(organization_id, mission_id,
        path_id: "downlink-path-alpha"
      )

    assert downlink_interval.subject_id == "downlink-heartbeat"
    assert downlink_interval.ends_at == nil
  end

  test "scopes transport execution intervals by replay run without mixing live events", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    live_at = ~U[2026-06-30 12:00:00Z]
    replay_first_at = ~U[2026-06-30 12:01:00Z]
    other_replay_at = ~U[2026-06-30 12:02:00Z]
    replay_second_at = ~U[2026-06-30 12:03:00Z]

    assert {:ok, _event} =
             transport_capability_record(
               mission_id,
               "transport-live-record",
               "uplink-heartbeat",
               :initialized,
               live_at,
               state_snapshot: %{active?: true, source: :live}
             )
             |> TransportEvents.from_transport_capability_record()
             |> OperationalEvents.persist_event()

    assert {:ok, _event} =
             transport_capability_record(
               mission_id,
               "transport-replay-record-1",
               "uplink-heartbeat",
               :initialized,
               replay_first_at,
               state_snapshot: %{active?: true, source: :replay}
             )
             |> replay_scoped_event("replay-run-1")
             |> OperationalEvents.persist_event()

    assert {:ok, _event} =
             transport_capability_record(
               mission_id,
               "transport-other-replay-record",
               "uplink-heartbeat",
               :control_input_handled,
               other_replay_at,
               state_snapshot: %{active?: false, source: :other_replay}
             )
             |> replay_scoped_event("replay-run-2")
             |> OperationalEvents.persist_event()

    assert {:ok, _event} =
             transport_capability_record(
               mission_id,
               "transport-replay-record-2",
               "uplink-heartbeat",
               :timer_handled,
               replay_second_at,
               timer_key: "health-check",
               state_snapshot: %{active?: true, source: :replay}
             )
             |> replay_scoped_event("replay-run-1")
             |> OperationalEvents.persist_event()

    [live_interval] =
      TransportIntervals.transport_execution_intervals(organization_id, mission_id,
        capability_instance_id: "uplink-heartbeat",
        order: :asc
      )

    assert live_interval.payload["transport_record_id"] == "transport-live-record"
    assert live_interval.ends_at == nil

    [replay_first, replay_second] =
      TransportIntervals.transport_execution_intervals(organization_id, mission_id,
        capability_instance_id: "uplink-heartbeat",
        replay_run_id: "replay-run-1",
        order: :asc
      )

    assert replay_first.payload["transport_record_id"] == "transport-replay-record-1"

    assert replay_first.source_event_id ==
             "operational_event:transport_capability_record:replay-run-1:transport-replay-record-1"

    assert DateTime.compare(replay_first.ends_at, replay_second_at) == :eq
    assert replay_first.payload["replay_run_id"] == "replay-run-1"

    assert replay_second.payload["transport_record_id"] == "transport-replay-record-2"

    assert replay_second.source_event_id ==
             "operational_event:transport_capability_record:replay-run-1:transport-replay-record-2"

    assert replay_second.ends_at == nil
    assert replay_second.payload["replay_run_id"] == "replay-run-1"

    [other_replay_interval] =
      TransportIntervals.transport_execution_intervals(organization_id, mission_id,
        capability_instance_id: "uplink-heartbeat",
        replay_run_id: "replay-run-2",
        order: :asc
      )

    assert other_replay_interval.payload["transport_record_id"] ==
             "transport-other-replay-record"

    assert other_replay_interval.source_event_id ==
             "operational_event:transport_capability_record:replay-run-2:transport-other-replay-record"
  end
end
