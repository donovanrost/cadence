defmodule Cadence.Workspace.DashboardDefinitions.Contracts.OperationalEventsTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Workspace.DashboardDefinitions.Contracts.LifecycleEvent

  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Workspace.DashboardDefinitions.Contracts.OperationalEvents, as: DashboardEvents

  test "builds a canonical dashboard lifecycle event envelope" do
    occurred_at = DateTime.from_unix!(1_700_060_100, :second)

    lifecycle_event =
      LifecycleEvent.new(%{
        dashboard_lifecycle_event_id: "dashboard-lifecycle-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        dashboard_id: "dashboard-1",
        event_type: :published,
        dashboard_version: 3,
        previous_lifecycle_state: "active",
        current_lifecycle_state: "active",
        previous_published_version: 2,
        current_published_version: 3,
        actor_id: "operator-1",
        occurred_at: occurred_at,
        payload: %{"dashboard_name" => "Power"}
      })

    event = DashboardEvents.from_dashboard_lifecycle_event(lifecycle_event)

    assert event.event_id == "operational_event:dashboard_lifecycle_event:dashboard-lifecycle-1"
    assert event.organization_id == "org-1"
    assert event.mission_id == "mission-1"
    assert event.occurred_at == occurred_at
    assert event.recorded_at == occurred_at
    assert event.effective_at == occurred_at
    assert event.category == :dashboard
    assert event.kind == :dashboard_published
    assert event.severity == :info
    assert event.actor == %{kind: :user, id: "operator-1"}
    assert event.subject == %{kind: :dashboard, id: "dashboard-1"}

    assert event.causality == %{
             correlation_id: "dashboard-1",
             source_record_kind: :dashboard_lifecycle_event,
             source_record_id: "dashboard-lifecycle-1"
           }

    assert event.payload == %{
             dashboard_lifecycle_event_id: "dashboard-lifecycle-1",
             dashboard_id: "dashboard-1",
             event_type: :published,
             dashboard_version: 3,
             lifecycle_payload: %{"dashboard_name" => "Power"}
           }

    assert event.previous == %{lifecycle_state: "active", published_version: 2}

    assert event.current == %{
             lifecycle_state: "active",
             published_version: 3,
             dashboard_version: 3
           }

    assert event.metadata == %{"dashboard_name" => "Power"}
  end

  test "maps every dashboard lifecycle event type to a stable operational kind" do
    occurred_at = DateTime.from_unix!(1_700_060_100, :second)

    expected_kinds = %{
      published: :dashboard_published,
      archived: :dashboard_archived,
      restored: :dashboard_restored,
      reverted: :dashboard_reverted,
      comparison_review_requested: :dashboard_comparison_review_requested,
      comparison_review_resolved: :dashboard_comparison_review_resolved,
      health_snapshot_captured: :dashboard_health_snapshot_captured,
      publish_readiness_checked: :dashboard_publish_readiness_checked
    }

    for {event_type, expected_kind} <- expected_kinds do
      lifecycle_event =
        LifecycleEvent.new(%{
          organization_id: "org-1",
          mission_id: "mission-1",
          dashboard_id: "dashboard-1",
          event_type: event_type,
          dashboard_version: 1,
          current_lifecycle_state: "active",
          occurred_at: occurred_at
        })

      assert %Event{kind: ^expected_kind} =
               DashboardEvents.from_dashboard_lifecycle_event(lifecycle_event)
    end
  end

  test "builds a canonical source capability posture event envelope" do
    observed_at = DateTime.from_unix!(1_700_060_100, :second)

    event =
      DashboardEvents.from_source_capability_posture(%{
        source_capability_posture_id: "dashboard-1:resolve-1:req-telemetry",
        organization_id: "org-1",
        mission_id: "mission-1",
        dashboard_id: "dashboard-1",
        dashboard_version: 4,
        resolve_id: "resolve-1",
        source_request_id: "req-telemetry",
        logical_source: :telemetry,
        data_source_id: "flight-questdb",
        source_binding_id: "flight-telemetry",
        realm: :flight,
        replay_run_id: "replay-1",
        dataset: "flight",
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
        ],
        source_execution_status: :cache_hit,
        source_execution_cache_status: :hit,
        source_execution_operator_action: :none,
        source_execution_runtime_action: :none,
        source_execution_warning_codes: [],
        observed_at: observed_at,
        metadata: %{resolve_mode: :live_tick}
      })

    assert event.event_id ==
             "operational_event:source_capability_posture:replay-1:dashboard-1:resolve-1:req-telemetry"

    assert event.organization_id == "org-1"
    assert event.mission_id == "mission-1"
    assert DateTime.compare(event.occurred_at, observed_at) == :eq
    assert event.category == :data_source
    assert event.kind == :source_capability_fallback
    assert event.severity == :warning
    assert event.subject == %{kind: :data_source, id: "flight-questdb"}

    assert event.scope == %{
             logical_source: :telemetry,
             data_source_id: "flight-questdb",
             source_binding_id: "flight-telemetry",
             data_realm: :flight,
             replay_run_id: "replay-1",
             dataset: "flight",
             dashboard_id: "dashboard-1",
             source_request_id: "req-telemetry"
           }

    assert event.causality == %{
             correlation_id: "resolve-1",
             source_record_kind: :source_capability_posture,
             source_record_id: "dashboard-1:resolve-1:req-telemetry",
             replay_run_id: "replay-1"
           }

    assert event.payload.source_request_id == "req-telemetry"
    assert event.payload.status == :fallback
    assert event.payload.requested_products == [:link_rf_metric_history]
    assert event.payload.supported_products == [:transport_bitrate_history]
    assert event.payload.requested_time_axis == :generation_time
    assert event.payload.executed_time_axis == :receipt_time
    assert event.payload.source_execution_cache_status == :hit

    assert event.current == %{
             capability_status: :fallback,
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

    assert event.metadata == %{resolve_mode: :live_tick}
  end
end
