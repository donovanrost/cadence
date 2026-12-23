defmodule CadenceWeb.Console.Commanding.CommandGroupListAPITest do
  @moduledoc "U69 A5: the list's params and envelope (the search read's own test covers rows)."
  use CadenceWeb.ConnCase, async: false

  alias CadenceWeb.TestFixtures

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!(display_name: "Operator")
    TestFixtures.grant_membership!(user, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)
    craft = TestFixtures.persist_spacecraft!(mission, display_name: "Scid Seven", scid: 7)

    %{user: user, craft: craft, base: "/api/v1/missions/#{mission.mission_id}/command-groups"}
  end

  defp get_json(c, query), do: c.user |> TestFixtures.member_conn() |> get(c.base <> query)

  test "rows come with meta.next_cursor; filters are accepted", c do
    body =
      c
      |> get_json("?q=load&target=sc-1&stage=queued_for_contact,in_flight&mine=true&limit=50")
      |> json_response(200)

    assert body["data"]["groups"] == []
    assert body["meta"] == %{"next_cursor" => nil, "counts" => nil}
  end

  test "a tab's first page carries the tab counts (R55)", c do
    body = c |> get_json("?tab=awaiting") |> json_response(200)

    assert body["meta"]["counts"] == %{
             "awaiting" => 0,
             "pending" => 0,
             "queued" => 0,
             "closed" => 0
           }
  end

  test "bad params are 422 with the field named", c do
    for {query, field} <- [
          {"?stage=lost", "stage"},
          {"?state=done", "state"},
          {"?limit=0", "limit"},
          {"?tab=all", "tab"},
          {"?q=" <> String.duplicate("x", 101), "q"},
          {"?cursor=nope", "cursor"}
        ] do
      body = c |> get_json(query) |> json_response(422)
      assert Map.has_key?(body["error"]["details"], field), query
    end
  end

  # QA-MS302 (R117): `target` is a spacecraft id or `scid:<n>`; the SpacecraftRef plug resolves it.
  test "target takes scid:<n> and the read runs on the spacecraft's id", c do
    conn =
      c.user |> TestFixtures.member_conn() |> get(c.base <> "?awaiting_me=true&target=scid:7")

    assert json_response(conn, 200)["data"]["groups"] == []
    assert conn.params["target"] == c.craft.spacecraft_id
  end

  test "target passes a spacecraft id through untouched", c do
    conn =
      c.user |> TestFixtures.member_conn() |> get(c.base <> "?target=" <> c.craft.spacecraft_id)

    assert json_response(conn, 200)["data"]["groups"] == []
    assert conn.params["target"] == c.craft.spacecraft_id
  end

  test "an unknown or malformed SCID in target is spacecraft_not_found", c do
    for query <- ["?target=scid:99", "?target=scid:abc", "?target=scid:"] do
      body = c |> get_json(query) |> json_response(404)
      assert body["error"]["code"] == "spacecraft_not_found", query
    end
  end
end
