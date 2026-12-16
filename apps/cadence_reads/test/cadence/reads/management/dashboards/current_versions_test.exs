# planes:home reads
# Pinned: it needs the dashboards' runtime invalidation consumer, which Cadence.Workspace.Application starts until
# the Workspace wiring moves (E11b).
defmodule Cadence.Workspace.DashboardDefinitions.CurrentVersionsTest do
  use Cadence.DataCase, async: false

  import Cadence.Workspace.Dashboards.DocumentStoreFixtures

  alias Cadence.Workspace.Dashboards.ReadinessFixtures

  alias Cadence.Workspace.DashboardDefinitions.Contracts.Document
  alias Cadence.Workspace.DashboardDefinitions.{CurrentVersions, Documents}
  alias Cadence.Workspace.Dashboards.{RuntimeCache, RuntimeInvalidation}

  @org "org-current-versions"
  @mission "mission-current-versions"
  @dashboard "dashboard-current-versions"

  setup do
    RuntimeCache.reset()
    on_exit(fn -> RuntimeCache.reset() end)
    persist_mission_scope(@org, @mission)

    document =
      "value_tile_latest.v1.json"
      |> load_fixture!()
      |> scope_document(@org, @mission, @dashboard)

    %{document: document}
  end

  test "created, saved and restored versions are each current immediately", %{document: document} do
    :ok =
      RuntimeInvalidation.subscribe(%{
        organization_id: @org,
        mission_id: @mission,
        dashboard_id: @dashboard
      })

    assert {:ok, created} =
             CurrentVersions.create(@org, document,
               created_by: "user-1",
               publish_readiness: ReadinessFixtures.check(@org, document.mission_id)
             )

    assert summary().published_version == 1
    assert_receive {:dashboard_runtime_invalidated, _}

    assert {:ok, saved} =
             CurrentVersions.save(@org, @mission, @dashboard, %{created | name: "Second"},
               expected_version: 1,
               created_by: "user-1",
               change_summary: "Rename",
               publish_readiness: ReadinessFixtures.check(@org, @mission)
             )

    assert Document.version(saved) == 2
    assert %{published_version: 2, latest_version: 2, draft_version: nil} = summary()

    assert {:ok, %Document{name: "Second"}} =
             Documents.fetch_published(@org, @mission, @dashboard)

    assert {:ok, restored} =
             CurrentVersions.restore(@org, @mission, @dashboard, 1,
               expected_version: 2,
               created_by: "user-2",
               publish_readiness: ReadinessFixtures.check(@org, @mission)
             )

    assert restored.version == 3
    assert restored.based_on_version == 1
    assert restored.change_summary == "Restored from version 1"
    assert %{published_version: 3, latest_version: 3} = summary()

    assert {:ok, %Document{name: name}} =
             Documents.fetch_published(@org, @mission, @dashboard)

    assert name == document.name
  end

  test "a stale save writes nothing", %{document: document} do
    {:ok, created} =
      CurrentVersions.create(@org, document,
        publish_readiness: ReadinessFixtures.check(@org, document.mission_id)
      )

    assert {:error, {:dashboard_version_conflict, 1}} =
             CurrentVersions.save(@org, @mission, @dashboard, %{created | name: "Stale"},
               expected_version: 7,
               publish_readiness: ReadinessFixtures.check(@org, @mission)
             )

    assert %{published_version: 1, latest_version: 1} = summary()
    assert length(Documents.list_versions(@org, @mission, @dashboard)) == 1
  end

  defp summary do
    @org
    |> Documents.list_summaries(@mission)
    |> Enum.find(&(&1.dashboard_id == @dashboard))
  end
end
