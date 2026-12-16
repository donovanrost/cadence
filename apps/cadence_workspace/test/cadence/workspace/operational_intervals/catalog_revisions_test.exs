defmodule Cadence.Workspace.OperationalIntervals.CatalogRevisionsTest do
  use Cadence.DataCase, async: true

  import Cadence.OperationalEventsFixtures

  alias Cadence.Models.Catalog.Contracts.OperationalEvents, as: CatalogEvents
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Workspace.OperationalIntervals.CatalogRevisions

  setup do
    organization_id =
      "org-operational-events-" <> Integer.to_string(System.unique_integer([:positive]))

    mission_id =
      "operational-events-" <> Integer.to_string(System.unique_integer([:positive]))

    persist_mission_scope(organization_id, mission_id)

    %{organization_id: organization_id, mission_id: mission_id}
  end

  test "projects catalog revision intervals from canonical operational events", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    first_registered_at = ~U[2026-06-21 20:00:00Z]
    second_registered_at = ~U[2026-06-21 21:00:00Z]

    first_revision =
      catalog_revision(
        organization_id,
        mission_id,
        "catalog-revision-a",
        revision_number: 1,
        revision_label: "FSW 3.6",
        mission_model_revision_id: "mission-model-a",
        import_run_id: "import-run-a"
      )

    second_revision =
      catalog_revision(
        organization_id,
        mission_id,
        "catalog-revision-b",
        revision_number: 2,
        revision_label: "FSW 3.7",
        mission_model_revision_id: "mission-model-b",
        import_run_id: "import-run-b"
      )

    assert {:ok, _event} =
             first_revision
             |> CatalogEvents.from_catalog_revision(first_registered_at)
             |> OperationalEvents.persist_event()

    assert {:ok, _event} =
             second_revision
             |> CatalogEvents.from_catalog_revision(second_registered_at)
             |> OperationalEvents.persist_event()

    [first_interval, second_interval] =
      CatalogRevisions.catalog_revision_intervals(organization_id, mission_id,
        catalog_database_id: "bus-catalog",
        order: :asc
      )

    assert first_interval.kind == :catalog_revision
    assert first_interval.subject_kind == :catalog_revision
    assert first_interval.subject_id == "catalog-revision-a"
    assert DateTime.compare(first_interval.starts_at, first_registered_at) == :eq
    assert DateTime.compare(first_interval.ends_at, second_registered_at) == :eq
    assert first_interval.superseded_by_event_id == second_interval.source_event_id
    assert first_interval.payload["catalog_database_id"] == "bus-catalog"
    assert first_interval.payload["revision_number"] == 1
    assert first_interval.payload["revision_label"] == "FSW 3.6"
    assert first_interval.payload["catalog_family"] == "telemetry"
    assert first_interval.payload["mission_model_revision_id"] == "mission-model-a"
    assert first_interval.metadata["source_record_kind"] == :catalog_revision
    assert first_interval.metadata["source_record_id"] == "catalog-revision-a"

    assert second_interval.subject_id == "catalog-revision-b"
    assert DateTime.compare(second_interval.starts_at, second_registered_at) == :eq
    assert second_interval.ends_at == nil
    assert second_interval.payload["revision_number"] == 2

    [active_before_second] =
      CatalogRevisions.catalog_revision_intervals(organization_id, mission_id,
        at: ~U[2026-06-21 20:30:00Z],
        catalog_family: :telemetry
      )

    assert active_before_second.subject_id == "catalog-revision-a"

    [active_after_second] =
      CatalogRevisions.catalog_revision_intervals(organization_id, mission_id,
        at: ~U[2026-06-21 21:30:00Z],
        catalog_revision_id: "catalog-revision-b"
      )

    assert active_after_second.payload["revision_label"] == "FSW 3.7"
  end
end
