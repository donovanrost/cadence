defmodule Cadence.Management.Catalog.Contracts.OperationalEventsTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Management.Catalog.Contracts.Revision

  alias Cadence.Management.Catalog.Contracts.OperationalEvents, as: CatalogEvents

  test "builds a canonical catalog revision envelope" do
    occurred_at = ~U[2026-06-22 12:00:00Z]

    revision =
      Revision.new(%{
        catalog_revision_id: "catalog-revision-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        catalog_database_id: "bus-catalog",
        revision_number: 3,
        revision_label: "FSW 3.7",
        catalog_family: :telemetry,
        artifact_id: "artifact-1",
        import_run_id: "import-run-1",
        mission_model_revision_id: "mission-model-1",
        content_sha256: "sha256:abc",
        created_by: %{"service_identity_id" => "svc-importer"},
        notes: "flight software update",
        metadata: %{"source_artifact_name" => "bus.json"}
      })

    event = CatalogEvents.from_catalog_revision(revision, occurred_at)

    assert event.event_id == "operational_event:catalog_revision:catalog-revision-1"
    assert event.category == :catalog
    assert event.kind == :catalog_revision_registered
    assert event.severity == :info
    assert event.actor == %{kind: :service, id: "svc-importer"}
    assert event.subject == %{kind: :catalog_revision, id: "catalog-revision-1"}
    assert event.scope == %{catalog_database_id: "bus-catalog", catalog_family: :telemetry}

    assert event.causality == %{
             correlation_id: "bus-catalog",
             source_record_kind: :catalog_revision,
             source_record_id: "catalog-revision-1",
             import_run_id: "import-run-1"
           }

    assert event.payload.catalog_revision_id == "catalog-revision-1"
    assert event.payload.catalog_database_id == "bus-catalog"
    assert event.payload.revision_number == 3
    assert event.payload.revision_label == "FSW 3.7"
    assert event.payload.catalog_family == :telemetry
    assert event.payload.mission_model_revision_id == "mission-model-1"
    assert event.current.revision_number == 3
    assert event.metadata == %{"source_artifact_name" => "bus.json"}
  end
end
