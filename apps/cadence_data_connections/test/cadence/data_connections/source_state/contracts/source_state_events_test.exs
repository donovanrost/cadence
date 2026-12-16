defmodule Cadence.DataConnections.SourceState.Contracts.SourceStateEventsTest do
  use Cadence.UnitCase, async: true

  alias Cadence.DataConnections.SourceHealth.Contracts.SourceHealthEvent
  alias Cadence.DataConnections.SourceWatermarks.Contracts.SourceWatermarkEvent

  alias Cadence.DataConnections.SourceState.Contracts.SourceStateEvents

  test "builds a canonical source health event envelope" do
    observed_at = DateTime.from_unix!(1_700_060_100, :second)

    source_event =
      SourceHealthEvent.new(%{
        source_health_event_id: "source-health-event-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        logical_source: :telemetry,
        data_source_id: "flight-questdb",
        source_binding_id: "flight-telemetry",
        realm: :flight,
        replay_run_id: "replay-1",
        dataset: "flight",
        event_type: :unavailable,
        source_health: :unavailable,
        previous_source_health: :degraded,
        reason: :source_connection_failed,
        observed_at: observed_at,
        payload: %{"probe_id" => "probe-1"}
      })

    event = SourceStateEvents.from_source_health_event(source_event)

    assert event.event_id ==
             "operational_event:source_health_event:replay-1:source-health-event-1"

    assert event.organization_id == "org-1"
    assert event.mission_id == "mission-1"
    assert DateTime.compare(event.occurred_at, observed_at) == :eq
    assert DateTime.compare(event.effective_at, observed_at) == :eq
    assert event.category == :data_source
    assert event.kind == :source_health_unavailable
    assert event.severity == :error
    assert event.actor == %{kind: :system}
    assert event.subject == %{kind: :data_source, id: "flight-questdb"}

    assert event.scope == %{
             logical_source: :telemetry,
             data_source_id: "flight-questdb",
             source_binding_id: "flight-telemetry",
             data_realm: :flight,
             replay_run_id: "replay-1",
             dataset: "flight"
           }

    assert event.causality == %{
             correlation_id: source_event.source_health_key,
             source_record_kind: :source_health_event,
             source_record_id: "source-health-event-1",
             replay_run_id: "replay-1"
           }

    assert event.previous == %{source_health: :degraded}
    assert event.current == %{source_health: :unavailable, reason: :source_connection_failed}
    assert event.metadata == %{"probe_id" => "probe-1"}
  end

  test "builds a canonical source watermark event envelope" do
    observed_at = DateTime.from_unix!(1_700_060_100, :second)

    source_event =
      SourceWatermarkEvent.new(%{
        source_watermark_event_id: "source-watermark-event-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        logical_source: :telemetry,
        data_source_id: "flight-questdb",
        source_binding_id: "flight-telemetry",
        realm: :flight,
        replay_run_id: "replay-1",
        dataset: "flight",
        event_type: :retreated,
        complete_through: ~U[2026-06-21 12:00:00Z],
        previous_complete_through: ~U[2026-06-21 12:05:00Z],
        latest_receipt_time: ~U[2026-06-21 12:01:00Z],
        previous_latest_receipt_time: ~U[2026-06-21 12:06:00Z],
        retention_starts_at: ~U[2026-06-21 11:00:00Z],
        previous_retention_starts_at: ~U[2026-06-21 10:00:00Z],
        sample_count: 10,
        confidence: :best_effort,
        reason: :telemetry_storage_repaired,
        observed_at: observed_at,
        payload: %{"write_id" => "write-1"}
      })

    event = SourceStateEvents.from_source_watermark_event(source_event)

    assert event.event_id ==
             "operational_event:source_watermark_event:replay-1:source-watermark-event-1"

    assert event.category == :data_source
    assert event.kind == :source_watermark_retreated
    assert event.severity == :warning
    assert event.subject == %{kind: :data_source, id: "flight-questdb"}

    assert event.causality == %{
             correlation_id: source_event.source_watermark_key,
             source_record_kind: :source_watermark_event,
             source_record_id: "source-watermark-event-1",
             replay_run_id: "replay-1"
           }

    assert event.previous == %{
             complete_through: ~U[2026-06-21 12:05:00.000000Z],
             latest_receipt_time: ~U[2026-06-21 12:06:00.000000Z],
             retention_starts_at: ~U[2026-06-21 10:00:00.000000Z]
           }

    assert event.current == %{
             complete_through: ~U[2026-06-21 12:00:00.000000Z],
             latest_receipt_time: ~U[2026-06-21 12:01:00.000000Z],
             retention_starts_at: ~U[2026-06-21 11:00:00.000000Z],
             sample_count: 10,
             confidence: :best_effort,
             reason: :telemetry_storage_repaired
           }

    assert event.metadata == %{"write_id" => "write-1"}
  end
end
