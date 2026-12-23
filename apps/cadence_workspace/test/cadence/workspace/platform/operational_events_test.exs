defmodule Cadence.Platform.OperationalEventsTest do
  use Cadence.DataCase, async: true

  import Cadence.OperationalEventsFixtures

  alias Cadence.Contribution.Dashboards.PlannedSourceRequest
  alias Cadence.Workspace.Dashboards.{DashboardResolveResult, SourceExecutionSemantics}

  alias Cadence.MissionRuntime.Engine.Contracts.OperationalEvents, as: TransportEvents
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Platform.Repo
  alias Cadence.Workspace.OperationalEvidence

  setup do
    organization_id =
      "org-operational-events-" <> Integer.to_string(System.unique_integer([:positive]))

    mission_id =
      "operational-events-" <> Integer.to_string(System.unique_integer([:positive]))

    persist_mission_scope(organization_id, mission_id)

    %{organization_id: organization_id, mission_id: mission_id}
  end

  test "persists and reads canonical operational event envelopes", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    occurred_at = DateTime.from_unix!(1_700_060_100, :second)

    event =
      Event.new(%{
        event_id: "operational_event:binding_set_activation:activation-1",
        mission_id: mission_id,
        occurred_at: occurred_at,
        recorded_at: occurred_at,
        effective_at: occurred_at,
        category: :runtime,
        kind: :binding_set_activated,
        severity: :info,
        actor: %{kind: :system},
        subject: %{kind: :binding_set, id: "runtime-basis"},
        causality: %{
          correlation_id: "runtime-basis",
          source_record_kind: :binding_set_activation,
          source_record_id: "activation-1"
        },
        payload: %{binding_set_id: "runtime-basis", binding_set_version: 2},
        metadata: %{"operator supplied key" => "kept"}
      })

    assert {:ok, persisted_event} = OperationalEvents.persist_event(event)

    assert persisted_event.organization_id == organization_id
    assert persisted_event.event_id == event.event_id
    assert DateTime.compare(persisted_event.occurred_at, occurred_at) == :eq
    assert persisted_event.category == :runtime
    assert persisted_event.kind == :binding_set_activated
    assert persisted_event.subject == %{kind: :binding_set, id: "runtime-basis"}

    assert persisted_event.causality == %{
             correlation_id: "runtime-basis",
             source_record_kind: :binding_set_activation,
             source_record_id: "activation-1"
           }

    assert persisted_event.payload == %{
             "binding_set_id" => "runtime-basis",
             "binding_set_version" => 2
           }

    assert persisted_event.metadata == %{"operator supplied key" => "kept"}

    assert {:ok, fetched_event} = OperationalEvents.fetch_event(event.event_id)
    assert fetched_event.event_id == event.event_id

    assert {:ok, scoped_event} =
             OperationalEvents.fetch_event(organization_id, mission_id, event.event_id)

    assert scoped_event.event_id == event.event_id

    assert {:error, :not_found} =
             OperationalEvents.fetch_event("other-organization", mission_id, event.event_id)

    assert Enum.any?(
             OperationalEvents.list_all_events(mission_id),
             &(&1.event_id == event.event_id)
           )

    assert [listed_event] =
             OperationalEvents.list_events(
               organization_id,
               mission_id,
               category: :runtime,
               kind: :binding_set_activated,
               source_record_kind: :binding_set_activation,
               source_record_id: "activation-1"
             )

    assert listed_event.event_id == event.event_id
  end

  test "bulk upserts canonical operational events", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    occurred_at = DateTime.from_unix!(1_700_060_100, :second)

    events =
      Enum.map(1..2, fn ordinal ->
        Event.new(%{
          event_id: "operational_event:bulk:#{ordinal}",
          organization_id: organization_id,
          mission_id: mission_id,
          occurred_at: occurred_at,
          recorded_at: occurred_at,
          category: :runtime,
          kind: :operational_observable_metric_sampled,
          actor: %{kind: :system},
          payload: %{ordinal: ordinal}
        })
      end)

    assert {:ok, ^events} = OperationalEvents.persist_events(Cadence.Platform.Repo, events)
    assert {:ok, ^events} = OperationalEvents.persist_events(Cadence.Platform.Repo, events)

    assert Enum.map(events, & &1.event_id) ==
             organization_id
             |> OperationalEvents.list_events(mission_id,
               category: :runtime,
               kind: :operational_observable_metric_sampled
             )
             |> Enum.map(& &1.event_id)
             |> Enum.sort()
  end

  test "upserts by event id without duplicating the source record", %{
    mission_id: mission_id
  } do
    occurred_at = DateTime.from_unix!(1_700_060_100, :second)

    event =
      Event.new(%{
        event_id: "operational_event:binding_set_activation:activation-upsert",
        mission_id: mission_id,
        occurred_at: occurred_at,
        recorded_at: occurred_at,
        category: :runtime,
        kind: :binding_set_activated,
        subject: %{kind: :binding_set, id: "runtime-basis"},
        causality: %{
          source_record_kind: :binding_set_activation,
          source_record_id: "activation-upsert"
        },
        metadata: %{"attempt" => 1}
      })

    assert {:ok, _event} = OperationalEvents.persist_event(event)

    assert {:ok, updated_event} =
             OperationalEvents.persist_event(%Event{event | metadata: %{"attempt" => 2}})

    assert updated_event.metadata == %{"attempt" => 2}

    events =
      OperationalEvents.list_events(
        mission_id,
        source_record_kind: :binding_set_activation,
        source_record_id: "activation-upsert"
      )

    assert Enum.map(events, & &1.event_id) == [event.event_id]
  end

  test "records and lists dashboard source capability posture operational events", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    posture = %{
      status: :fallback,
      requested_sampling: :latest,
      supported_sampling: [:latest],
      requested_products: [:link_rf_metric_history],
      supported_products: [:transport_bitrate_history],
      requested_time_axis: :generation_time,
      executed_time_axis: :receipt_time,
      supported_time_axes: [:receipt_time],
      fallbacks: [
        %{
          capability: :time_axis,
          requested: :generation_time,
          executed: :receipt_time,
          reason: :unsupported_time_axis
        }
      ]
    }

    result = %DashboardResolveResult{
      dashboard_id: "dashboard-capability-events",
      resolve_mode: :live_tick,
      planned_source_requests: [
        %PlannedSourceRequest{
          request_id: "req-telemetry",
          organization_id: organization_id,
          mission_id: mission_id,
          logical_source: :telemetry,
          observables: ["HK.counter"],
          sampling: %{mode: :latest},
          metadata: %{
            capability_provenance: %{
              data_source_id: "flight-questdb",
              source_binding_id: "flight-telemetry",
              realm: :flight,
              capability_posture: posture
            }
          }
        }
      ],
      plan_metadata: %{
        source_request_count: 1,
        executed_source_request_count: 1,
        skipped_source_request_count: 0,
        cache: %{
          source_result_cache_by_request_id: %{
            "req-telemetry" => %{status: :hit}
          }
        }
      }
    }

    assert {:ok, [event]} =
             record_source_capability_postures(result,
               observed_at: ~U[2026-06-26 12:00:00Z],
               resolve_id: "resolve-capability-events"
             )

    assert event.kind == :source_capability_fallback
    assert event.subject == %{kind: :data_source, id: "flight-questdb"}

    assert [listed_event] =
             list_source_capability_posture_events(
               organization_id,
               mission_id,
               source_record_id:
                 "dashboard-capability-events:resolve-capability-events:req-telemetry"
             )

    assert listed_event.event_id == event.event_id
    assert listed_event.causality.source_record_kind == :source_capability_posture
    assert listed_event.payload["source_request_id"] == "req-telemetry"
    assert listed_event.payload["requested_products"] == ["link_rf_metric_history"]
    assert listed_event.payload["supported_products"] == ["transport_bitrate_history"]
    assert listed_event.current["capability_status"] == "fallback"
    assert listed_event.current["requested_products"] == ["link_rf_metric_history"]
    assert listed_event.current["supported_products"] == ["transport_bitrate_history"]
  end

  test "segregates source capability posture events by replay run id", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    observed_at = ~U[2026-06-26 12:00:00Z]
    posture_id = "dashboard-capability-events:resolve-capability-events:req-telemetry"

    replay_one =
      source_capability_posture_event(
        organization_id,
        mission_id,
        posture_id,
        "replay-run-1",
        observed_at
      )

    replay_two =
      source_capability_posture_event(
        organization_id,
        mission_id,
        posture_id,
        "replay-run-2",
        observed_at
      )

    assert replay_one.event_id != replay_two.event_id

    assert replay_one.event_id ==
             "operational_event:source_capability_posture:replay-run-1:#{posture_id}"

    assert replay_two.event_id ==
             "operational_event:source_capability_posture:replay-run-2:#{posture_id}"

    assert {:ok, _event} = OperationalEvents.persist_event(replay_one)
    assert {:ok, _event} = OperationalEvents.persist_event(replay_two)

    assert [listed_one] =
             list_source_capability_posture_events(
               organization_id,
               mission_id,
               source_record_id: posture_id,
               replay_run_id: "replay-run-1"
             )

    assert [listed_two] =
             list_source_capability_posture_events(
               organization_id,
               mission_id,
               source_record_id: posture_id,
               replay_run_id: "replay-run-2"
             )

    assert listed_one.event_id == replay_one.event_id
    assert listed_two.event_id == replay_two.event_id
    assert listed_one.payload["replay_run_id"] == "replay-run-1"
    assert listed_two.payload["replay_run_id"] == "replay-run-2"

    all_replay_postures =
      list_source_capability_posture_events(
        organization_id,
        mission_id,
        source_record_id: posture_id,
        order: :asc
      )

    assert Enum.map(all_replay_postures, & &1.event_id) == [
             replay_one.event_id,
             replay_two.event_id
           ]
  end

  test "segregates source health and watermark operational events by replay run id", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    observed_at = ~U[2026-06-26 12:00:00Z]

    health_replay_one =
      source_health_event(
        organization_id,
        mission_id,
        "source-health-event-1",
        "replay-run-1",
        observed_at
      )

    health_replay_two =
      source_health_event(
        organization_id,
        mission_id,
        "source-health-event-1",
        "replay-run-2",
        observed_at
      )

    watermark_replay_one =
      source_watermark_event(
        organization_id,
        mission_id,
        "source-watermark-event-1",
        "replay-run-1",
        observed_at
      )

    watermark_replay_two =
      source_watermark_event(
        organization_id,
        mission_id,
        "source-watermark-event-1",
        "replay-run-2",
        observed_at
      )

    assert health_replay_one.event_id ==
             "operational_event:source_health_event:replay-run-1:source-health-event-1"

    assert health_replay_two.event_id ==
             "operational_event:source_health_event:replay-run-2:source-health-event-1"

    assert watermark_replay_one.event_id ==
             "operational_event:source_watermark_event:replay-run-1:source-watermark-event-1"

    assert watermark_replay_two.event_id ==
             "operational_event:source_watermark_event:replay-run-2:source-watermark-event-1"

    assert {:ok, _event} = OperationalEvents.persist_event(health_replay_one)
    assert {:ok, _event} = OperationalEvents.persist_event(health_replay_two)
    assert {:ok, _event} = OperationalEvents.persist_event(watermark_replay_one)
    assert {:ok, _event} = OperationalEvents.persist_event(watermark_replay_two)

    assert [listed_health] =
             OperationalEvents.list_events(
               organization_id,
               mission_id,
               source_record_kind: :source_health_event,
               source_record_id: "source-health-event-1",
               replay_run_id: "replay-run-2"
             )

    assert [listed_watermark] =
             OperationalEvents.list_events(
               organization_id,
               mission_id,
               source_record_kind: :source_watermark_event,
               source_record_id: "source-watermark-event-1",
               replay_run_id: "replay-run-1"
             )

    assert listed_health.event_id == health_replay_two.event_id
    assert listed_watermark.event_id == watermark_replay_one.event_id
    assert listed_health.payload["replay_run_id"] == "replay-run-2"
    assert listed_watermark.payload["replay_run_id"] == "replay-run-1"
  end

  test "segregates native transport operational events by replay run id", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    occurred_at = ~U[2026-06-30 12:10:01Z]

    capability_replay_one =
      mission_id
      |> transport_capability_record(
        "transport-record-1",
        "uplink-heartbeat",
        :initialized,
        occurred_at,
        state_snapshot: %{active?: true}
      )
      |> TransportEvents.from_transport_capability_record("replay-run-1")

    capability_replay_two =
      mission_id
      |> transport_capability_record(
        "transport-record-1",
        "uplink-heartbeat",
        :initialized,
        occurred_at,
        state_snapshot: %{active?: true}
      )
      |> TransportEvents.from_transport_capability_record("replay-run-2")

    action_replay_one =
      mission_id
      |> transport_action_request("transport-action-1", occurred_at)
      |> TransportEvents.from_transport_action_request("replay-run-1")

    action_replay_two =
      mission_id
      |> transport_action_request("transport-action-1", occurred_at)
      |> TransportEvents.from_transport_action_request("replay-run-2")

    timer_replay_one =
      mission_id
      |> transport_timer_event("transport-timer-1", occurred_at)
      |> TransportEvents.from_transport_timer_event("replay-run-1")

    timer_replay_two =
      mission_id
      |> transport_timer_event("transport-timer-1", occurred_at)
      |> TransportEvents.from_transport_timer_event("replay-run-2")

    assert {:ok, _event} = OperationalEvents.persist_event(capability_replay_one)
    assert {:ok, _event} = OperationalEvents.persist_event(capability_replay_two)
    assert {:ok, _event} = OperationalEvents.persist_event(action_replay_one)
    assert {:ok, _event} = OperationalEvents.persist_event(action_replay_two)
    assert {:ok, _event} = OperationalEvents.persist_event(timer_replay_one)
    assert {:ok, _event} = OperationalEvents.persist_event(timer_replay_two)

    assert [listed_capability] =
             OperationalEvents.list_events(
               organization_id,
               mission_id,
               source_record_kind: :transport_capability_record,
               source_record_id: "transport-record-1",
               replay_run_id: "replay-run-2"
             )

    assert [listed_action] =
             OperationalEvents.list_events(
               organization_id,
               mission_id,
               source_record_kind: :transport_action_request,
               source_record_id: "transport-action-1",
               replay_run_id: "replay-run-1"
             )

    assert [listed_timer] =
             OperationalEvents.list_events(
               organization_id,
               mission_id,
               source_record_kind: :transport_timer_event,
               source_record_id: "transport-timer-1",
               replay_run_id: "replay-run-2"
             )

    assert listed_capability.event_id ==
             "operational_event:transport_capability_record:replay-run-2:transport-record-1"

    assert listed_action.event_id ==
             "operational_event:transport_action_request:replay-run-1:transport-action-1"

    assert listed_timer.event_id ==
             "operational_event:transport_timer_event:replay-run-2:transport-timer-1"
  end

  defp record_source_capability_postures(%DashboardResolveResult{} = result, opts) do
    result
    |> SourceExecutionSemantics.source_capability_posture_events(opts)
    |> Enum.reduce_while({:ok, []}, fn event, {:ok, events} ->
      case OperationalEvents.persist_event(event) do
        {:ok, persisted_event} -> {:cont, {:ok, [persisted_event | events]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, events} -> {:ok, Enum.reverse(events)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp list_source_capability_posture_events(organization_id, mission_id, opts) do
    OperationalEvidence.list_operational_events(
      organization_id,
      mission_id,
      Keyword.merge(opts,
        category: :data_source,
        source_record_kind: :source_capability_posture
      )
    )
  end

  test "the database names an event's time axis, spacecraft and endpoints (R87)", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    at = DateTime.from_unix!(1_700_060_100, :second)
    moved = DateTime.add(at, 600)

    events = [
      {"own", %{spacecraft_id: "craft-1"}, %{}, moved},
      {"payload", %{}, %{spacecraft_id: "craft-2", source_endpoint_ref: "ep-9"}, nil},
      {"endpoint", %{source_endpoint_ref: "ep-1"}, %{}, nil},
      {"listed", %{source_endpoint_refs: ["ep-2", "ep-3"]}, %{source_endpoint_refs: ["ep-4"]},
       nil}
    ]

    for {id, scope, payload, effective_at} <- events do
      assert {:ok, _} =
               OperationalEvents.persist_event(
                 Event.new(%{
                   event_id: "r87-columns-#{id}",
                   organization_id: organization_id,
                   mission_id: mission_id,
                   occurred_at: at,
                   recorded_at: at,
                   effective_at: effective_at,
                   category: :contact,
                   kind: :scheduled_contact_canceled,
                   scope: scope,
                   payload: payload
                 })
               )
    end

    %{rows: rows} =
      Repo.query!(
        """
        SELECT event_id, timeline_at, stamped_spacecraft_id, stamped_endpoint_ref,
               stamped_endpoint_refs
        FROM platform.operational_events WHERE mission_id = $1 ORDER BY event_id
        """,
        [mission_id]
      )

    by_id = Map.new(rows, fn [id | rest] -> {id, rest} end)

    naive = fn dt -> %{DateTime.to_naive(dt) | microsecond: {0, 6}} end

    assert [timeline, "craft-1", nil, []] = by_id["r87-columns-own"]
    assert timeline == naive.(moved)
    assert [timeline, "craft-2", "ep-9", []] = by_id["r87-columns-payload"]
    assert timeline == naive.(at)
    assert [_, nil, "ep-1", []] = by_id["r87-columns-endpoint"]
    assert [_, nil, nil, ["ep-2", "ep-3", "ep-4"]] = by_id["r87-columns-listed"]
  end
end
