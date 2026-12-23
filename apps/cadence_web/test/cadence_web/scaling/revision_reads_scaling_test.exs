defmodule CadenceWeb.Scaling.RevisionReadsScalingTest do
  @moduledoc """
  R91 (QA-2106): a revision's detail, a comparison and an entity's history are pages of the ledger,
  not every entry. A world holds one revision of N distinct entities and one entity edited in N
  revisions (8 vs 40, past the page sizes of 5 and 3); at a fixed page size the cost does not grow with N.
  """
  use CadenceWeb.ScalingCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Cadence.Fleet.ChangeSets.RevisionEntryRow
  alias Cadence.Platform.Repo
  alias CadenceWeb.ScalingWorlds

  @limit 5

  setup_all do
    %{worlds: Scaling.worlds(&ScalingWorlds.revision_world/1, sizes: {8, 40})}
  end

  test "the worlds hold the entries the test claims", %{worlds: worlds} do
    for world <- [worlds.small, worlds.large] do
      mission = world.mission.mission_id

      assert Repo.aggregate(
               from(e in RevisionEntryRow,
                 where: e.mission_id == ^mission and e.revision_number == 2
               ),
               :count
             ) == world.entries

      assert Repo.aggregate(
               from(e in RevisionEntryRow,
                 where: e.mission_id == ^mission and e.entity_id == "r91-history"
               ),
               :count
             ) == world.entries
    end
  end

  test "GET /config/revisions/:n reads a page of its entries", ctx do
    Scaling.assert_scales(
      ctx.worlds,
      [endpoint: "GET /config/revisions/:revision [limit=#{@limit}]", quantity: :entries],
      fn world ->
        conn = get(world.conn, "#{world.base}/config/revisions/2?limit=#{@limit}")
        assert conn.status == 200, "answered #{conn.status}"
        assert length(json_response(conn, 200)["data"]["entries"]) == min(@limit, world.entries)
        conn
      end
    )
  end

  test "GET /config/compare reads a page of its entities", ctx do
    Scaling.assert_scales(
      ctx.worlds,
      [endpoint: "GET /config/compare [limit=#{@limit}]", quantity: :entries],
      fn world ->
        conn = get(world.conn, "#{world.base}/config/compare?from=1&to=2&limit=#{@limit}")
        assert conn.status == 200, "answered #{conn.status}"
        assert length(json_response(conn, 200)["data"]["entries"]) == min(@limit, world.entries)
        conn
      end
    )
  end

  test "GET /config/revisions?entity_kind= reads a page of the entity's revisions", ctx do
    Scaling.assert_scales(
      ctx.worlds,
      [endpoint: "GET /config/revisions?entity_id= [limit=3]", quantity: :entries],
      fn world ->
        path =
          "#{world.base}/config/revisions?entity_kind=spacecraft_profile" <>
            "&entity_id=#{world.history_entity}&limit=3"

        conn = get(world.conn, path)
        assert conn.status == 200, "answered #{conn.status}"
        assert length(json_response(conn, 200)["data"]["revisions"]) == min(3, world.entries)
        conn
      end
    )
  end
end
