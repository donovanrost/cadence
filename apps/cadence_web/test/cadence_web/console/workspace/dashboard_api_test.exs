defmodule CadenceWeb.Console.Workspace.DashboardAPITest do
  @moduledoc "D5: a dashboard resolved for the console viewer (docs/apogee/api/dashboards.md)."
  use CadenceWeb.ConnCase, async: false

  import CadenceWeb.OpsDashboardPageTestSupport

  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Workspace.DashboardDefinitions.Documents
  alias CadenceWeb.TestFixtures

  setup do: dashboard_page_setup()

  defp show(c, query \\ "", user \\ nil) do
    (user || c.user)
    |> TestFixtures.member_conn()
    |> get(
      "/api/v1/missions/#{c.mission.mission_id}/dashboards/#{c.document.dashboard_id}" <>
        query
    )
  end

  test "resolves the current version with the snapshot unchanged and no private metadata", c do
    body = c |> show() |> response(200)
    data = Jason.decode!(body)["data"]

    assert %{
             "id" => id,
             "name" => name,
             "tags" => [],
             "current_version" => 1,
             "updated_at" => updated_at
           } = data["dashboard"]

    assert id == c.document.dashboard_id
    assert name == c.document.name
    assert is_binary(updated_at)
    assert Map.has_key?(data["dashboard"], "description")
    assert data["can_edit"] == true
    assert data["scope_options"] == []
    assert data["snapshot"]["name"] == c.document.name
    assert is_binary(data["resolved_at"])
    refute body =~ "private-authoring-metadata"

    save(c, %{c.document | name: "Next version"}, 1)
    data = c |> show() |> json_response(200) |> Map.fetch!("data")
    assert data["dashboard"]["current_version"] == 2
    assert data["snapshot"]["name"] == "Next version"
  end

  test "admits Grafana ranges and the mission's own spacecraft only", c do
    craft = TestFixtures.persist_spacecraft!(c.mission)

    data =
      c
      |> show("?from=now-6h&to=now&spacecraft_id=#{craft.spacecraft_id}")
      |> json_response(200)
      |> Map.fetch!("data")

    assert [%{"id" => id}] = data["scope_options"]
    assert id == craft.spacecraft_id

    assert %{"error" => %{"code" => "invalid_params", "details" => %{"field" => "spacecraft_id"}}} =
             c |> show("?spacecraft_id=someone-elses") |> json_response(422)

    assert %{"error" => %{"details" => %{"field" => "range"}}} =
             c |> show("?from=now-6h") |> json_response(422)

    assert %{"error" => %{"details" => %{"field" => "range"}}} =
             c |> show("?from=yesterday&to=now") |> json_response(422)
  end

  describe "the scope past the first page (QA-2316)" do
    setup c do
      # More spacecraft than a page of options; "Craft 12" sorts last.
      crafts =
        for n <- 1..12 do
          label = n |> Integer.to_string() |> String.pad_leading(2, "0")
          TestFixtures.persist_spacecraft!(c.mission, display_name: "Craft #{label}", scid: n)
        end

      %{crafts: crafts}
    end

    test "a spacecraft beyond the options' first page is a valid scope, and is listed", c do
      last = List.last(c.crafts)

      data =
        c
        |> show("?from=now-6h&to=now&spacecraft_id=#{last.spacecraft_id}")
        |> json_response(200)
        |> Map.fetch!("data")

      ids = Enum.map(data["scope_options"], & &1["id"])
      assert length(ids) == 11
      assert List.last(ids) == last.spacecraft_id
      assert %{"name" => "Craft 12", "scid" => 12} = List.last(data["scope_options"])

      # Without a scope: the first page by name, never the fleet.
      data = c |> show("?from=now-6h&to=now") |> json_response(200) |> Map.fetch!("data")
      assert length(data["scope_options"]) == 10
    end

    test "an archived spacecraft or another mission's is not a scope", c do
      gone = hd(c.crafts)

      {:ok, _} =
        SpacecraftStore.archive_spacecraft(
          c.mission.organization_id,
          c.mission.mission_id,
          gone.spacecraft_id,
          %{}
        )

      assert %{"error" => %{"details" => %{"field" => "spacecraft_id"}}} =
               c
               |> show("?from=now-6h&to=now&spacecraft_id=#{gone.spacecraft_id}")
               |> json_response(422)
    end

    defp search(c, query) do
      c.user
      |> TestFixtures.member_conn()
      |> get("/api/v1/missions/#{c.mission.mission_id}/dashboards/scope-spacecraft" <> query)
      |> json_response(200)
    end

    test "the scope search finds by name or SCID, pages and counts the matches", c do
      body = search(c, "?q=craft%201")

      assert Enum.map(body["data"]["spacecraft"], & &1["name"]) == [
               "Craft 10",
               "Craft 11",
               "Craft 12"
             ]

      assert body["data"]["matched"] == 3

      body = search(c, "?q=7")
      assert [%{"name" => "Craft 07", "scid" => 7}] = body["data"]["spacecraft"]

      first = search(c, "?limit=5")
      assert length(first["data"]["spacecraft"]) == 5
      assert first["data"]["matched"] == 12
      cursor = first["meta"]["next_cursor"]
      assert is_binary(cursor)

      second = search(c, "?limit=5&cursor=#{cursor}")
      names = Enum.map(first["data"]["spacecraft"] ++ second["data"]["spacecraft"], & &1["name"])

      assert names ==
               Enum.map(
                 1..10,
                 &"Craft #{&1 |> Integer.to_string() |> String.pad_leading(2, "0")}"
               )

      assert c.user
             |> TestFixtures.member_conn()
             |> get(
               "/api/v1/missions/#{c.mission.mission_id}/dashboards/scope-spacecraft?cursor=%21"
             )
             |> json_response(422)
    end
  end

  test "an unknown, archived or other mission's dashboard is not found", c do
    path = fn mission_id, dashboard_id ->
      "/api/v1/missions/#{mission_id}/dashboards/#{dashboard_id}"
    end

    conn = TestFixtures.member_conn(c.user)

    assert %{"error" => %{"code" => "not_found"}} =
             conn |> get(path.(c.mission.mission_id, "dashboard-nope")) |> json_response(404)

    other = TestFixtures.persist_mission!(c.org)

    assert %{"error" => %{"code" => "not_found"}} =
             conn
             |> get(path.(other.mission_id, c.document.dashboard_id))
             |> json_response(404)

    :ok =
      Documents.archive(
        c.org.organization_id,
        c.mission.mission_id,
        c.document.dashboard_id,
        []
      )

    assert %{"error" => %{"code" => "not_found"}} = c |> show() |> json_response(404)
  end

  test "another organization's member can't read it", c do
    stranger = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(stranger, TestFixtures.persist_org!())

    assert c |> show("", stranger) |> json_response(404)
  end
end
