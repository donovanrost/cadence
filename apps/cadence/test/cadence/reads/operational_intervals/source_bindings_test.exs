defmodule Cadence.Reads.OperationalIntervals.SourceBindingsTest do
  use Cadence.DataCase, async: true

  import Cadence.OperationalEventsFixtures

  alias Cadence.Management.DataSources

  alias Cadence.DataSources.{DataBinding, DataSource}

  alias Cadence.Reads.OperationalIntervals.SourceBindings

  @event_bus __MODULE__.EventBus

  setup do
    organization_id =
      "org-operational-events-" <> Integer.to_string(System.unique_integer([:positive]))

    mission_id =
      "operational-events-" <> Integer.to_string(System.unique_integer([:positive]))

    persist_mission_scope(organization_id, mission_id)

    %{organization_id: organization_id, mission_id: mission_id}
  end

  test "projects source-binding intervals from canonical operational events", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    first_event_at = ~U[2026-06-21 20:00:00Z]
    second_event_at = ~U[2026-06-21 21:00:00Z]

    assert {:ok, _source} =
             DataSources.persist_data_source(
               %DataSource{
                 data_source_id: "interval-questdb-v1",
                 owner: :cadence,
                 kind: :managed_tsdb,
                 adapter: Cadence.Dashboards.Sources.Telemetry,
                 organization_id: organization_id,
                 mission_id: mission_id,
                 isolation_level: :mission_isolated,
                 capabilities: %{range_scan?: true},
                 metadata: %{storage: :questdb}
               },
               event_bus: @event_bus
             )

    assert {:ok, _source} =
             DataSources.persist_data_source(
               %DataSource{
                 data_source_id: "interval-questdb-v2",
                 owner: :cadence,
                 kind: :managed_tsdb,
                 adapter: Cadence.Dashboards.Sources.Telemetry,
                 organization_id: organization_id,
                 mission_id: mission_id,
                 isolation_level: :mission_isolated,
                 capabilities: %{range_scan?: true},
                 metadata: %{storage: :questdb}
               },
               event_bus: @event_bus
             )

    binding = %DataBinding{
      binding_id: "interval-flight-telemetry",
      organization_id: organization_id,
      mission_id: mission_id,
      realm: :flight,
      logical_source: :telemetry,
      data_source_id: "interval-questdb-v1",
      dataset: "flight-v1",
      priority: 0
    }

    assert {:ok, registered} =
             DataSources.persist_data_binding(binding,
               actor_id: "operator-1",
               occurred_at: first_event_at,
               event_bus: @event_bus,
               payload: %{reason: :initial_binding}
             )

    assert {:ok, changed} =
             DataSources.persist_data_binding(
               %DataBinding{
                 binding
                 | data_source_id: "interval-questdb-v2",
                   dataset: "flight-v2",
                   priority: 1
               },
               actor_id: "operator-2",
               occurred_at: second_event_at,
               event_bus: @event_bus,
               payload: %{change_request_id: "CR-42"}
             )

    [first_interval, second_interval] =
      SourceBindings.source_binding_intervals(organization_id, mission_id,
        binding_id: "interval-flight-telemetry",
        order: :asc
      )

    assert first_interval.kind == :source_binding
    assert first_interval.subject_kind == :source_binding
    assert first_interval.subject_id == "interval-flight-telemetry"
    assert DateTime.compare(first_interval.starts_at, first_event_at) == :eq
    assert DateTime.compare(first_interval.ends_at, second_event_at) == :eq
    assert first_interval.superseded_by_event_id == second_interval.source_event_id
    assert first_interval.payload["binding_id"] == "interval-flight-telemetry"
    assert first_interval.payload["binding_version"] == 1
    assert first_interval.payload["status"] == "active"
    assert first_interval.payload["logical_source"] == "telemetry"
    assert first_interval.payload["realm"] == "flight"
    assert first_interval.payload["data_source_id"] == "interval-questdb-v1"
    assert first_interval.payload["dataset"] == "flight-v1"
    assert first_interval.metadata["source_record_kind"] == :data_source_binding_event
    assert first_interval.metadata["source_record_id"] == registered.current_event_id

    assert second_interval.subject_id == "interval-flight-telemetry"
    assert DateTime.compare(second_interval.starts_at, second_event_at) == :eq
    assert second_interval.ends_at == nil
    assert second_interval.payload["binding_version"] == 2
    assert second_interval.payload["data_source_id"] == "interval-questdb-v2"
    assert second_interval.metadata["source_record_id"] == changed.current_event_id

    [active_before_change] =
      SourceBindings.source_binding_intervals(organization_id, mission_id,
        at: ~U[2026-06-21 20:30:00Z],
        logical_source: :telemetry,
        realm: :flight
      )

    assert active_before_change.payload["data_source_id"] == "interval-questdb-v1"

    [active_after_change] =
      SourceBindings.source_binding_intervals(organization_id, mission_id,
        at: ~U[2026-06-21 21:30:00Z],
        data_source_id: "interval-questdb-v2"
      )

    assert active_after_change.payload["dataset"] == "flight-v2"
  end
end
