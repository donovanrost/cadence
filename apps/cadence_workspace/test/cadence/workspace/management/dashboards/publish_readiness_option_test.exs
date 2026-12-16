defmodule Cadence.Workspace.DashboardDefinitions.PublishReadinessOptionTest do
  use Cadence.DataCase, async: false

  import Cadence.Workspace.Dashboards.DocumentStoreFixtures

  alias Cadence.Workspace.DashboardDefinitions.Contracts.{Document, ValidationResult}
  alias Cadence.Workspace.DashboardDefinitions.{CurrentVersions, Documents, DocumentStore}

  @org "org-readiness-option"
  @mission "mission-readiness-option"
  @dashboard "dashboard-readiness-option"

  setup do
    persist_mission_scope(@org, @mission)

    document =
      "value_tile_latest.v1.json"
      |> load_fixture!()
      |> scope_document(@org, @mission, @dashboard)

    %{document: document}
  end

  test "a publishing use case without the readiness check raises instead of publishing", c do
    assert_raise KeyError, ~r/publish_readiness/, fn ->
      CurrentVersions.create(@org, c.document, created_by: "user-1")
    end

    assert {:error, :dashboard_not_found} = Documents.fetch(@org, @mission, @dashboard)

    assert {:ok, _} = Documents.persist(@org, c.document)

    assert_raise KeyError, ~r/publish_readiness/, fn ->
      DocumentStore.publish_document(@org, @mission, @dashboard, 1, expected_version: 1)
    end

    assert {:error, :dashboard_not_published} =
             Documents.fetch_published(@org, @mission, @dashboard)
  end

  test "the check runs where the document is checked, and a failure publishes nothing", c do
    not_ready = %ValidationResult{
      valid?: false,
      errors: [%{code: :unready_publish_source_request, details: %{placement_id: "p1"}}]
    }

    assert {:error, {:invalid_dashboard_document, ^not_ready}} =
             CurrentVersions.create(@org, c.document,
               created_by: "user-1",
               publish_readiness: fn %Document{dashboard_id: @dashboard} -> not_ready end
             )

    # The create ran in one transaction with the check: the dashboard was not left behind.
    assert {:error, :dashboard_not_found} = Documents.fetch(@org, @mission, @dashboard)
  end
end
