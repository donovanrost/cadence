defmodule CadenceWeb.Console.Fleet.ProfileOverridesAPITest do
  @moduledoc """
  R95 (QA-2518): `GET /profiles/:profile_id/overrides` pages the profile's overrides by spacecraft
  name, id and path with the whole count in `meta.total`; the profile detail sends the counts only.
  """
  use CadenceWeb.ConnCase, async: false

  alias CadenceWeb.TestFixtures

  setup do
    user = TestFixtures.persist_user!()
    org = TestFixtures.persist_org!()
    TestFixtures.grant_membership!(user, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)
    profile = TestFixtures.persist_spacecraft_profile!(mission)

    crafts =
      for i <- 1..5 do
        sc =
          TestFixtures.persist_spacecraft!(mission,
            display_name: "SC-#{i}",
            spacecraft_type_id: profile.spacecraft_type_id,
            spacecraft_type_version: profile.version
          )

        TestFixtures.persist_override!(mission, sc, "frame_parameters.frame_size", 1000 + i)
        sc
      end

    TestFixtures.persist_override!(mission, hd(crafts), "catalog_revision_id", "rev-x")

    base = "/api/v1/missions/#{mission.mission_id}/profiles/#{profile.spacecraft_type_id}"
    %{conn: TestFixtures.member_conn(user), base: base, crafts: crafts}
  end

  test "pages by name then path, counts the whole, and ends with no cursor", c do
    page1 = c.conn |> get(c.base <> "/overrides?limit=4") |> json_response(200)
    assert page1["meta"]["total"] == 6
    assert %{"next_cursor" => cursor} = page1["meta"]
    assert is_binary(cursor)

    names1 = Enum.map(page1["data"]["overrides"], &{&1["spacecraft"]["name"], &1["path"]})

    assert names1 == [
             {"SC-1", "catalog_revision_id"},
             {"SC-1", "frame_parameters.frame_size"},
             {"SC-2", "frame_parameters.frame_size"},
             {"SC-3", "frame_parameters.frame_size"}
           ]

    page2 = c.conn |> get(c.base <> "/overrides?limit=4&cursor=#{cursor}") |> json_response(200)
    assert page2["meta"]["next_cursor"] == nil
    assert Enum.map(page2["data"]["overrides"], & &1["spacecraft"]["name"]) == ["SC-4", "SC-5"]
  end

  test "one spacecraft's own overrides, and a bad cursor is refused", c do
    sc = hd(c.crafts)

    body =
      c.conn
      |> get(c.base <> "/overrides?spacecraft_id=#{sc.spacecraft_id}")
      |> json_response(200)

    assert length(body["data"]["overrides"]) == 2
    assert body["meta"]["total"] == 2

    assert %{"error" => %{"code" => "invalid_params"}} =
             c.conn |> get(c.base <> "/overrides?cursor=nope") |> json_response(422)
  end

  test "the profile detail carries the counts, not the overrides", c do
    data = c.conn |> get(c.base) |> json_response(200) |> Map.fetch!("data")
    assert data["override_count"] == 6
    refute Map.has_key?(data, "overrides")

    framing = Enum.find(data["sections"], &(&1["key"] == "framing"))
    frame_size = Enum.find(framing["fields"], &(&1["path"] == "frame_parameters.frame_size"))
    assert frame_size["overridden_by"] == 5
  end

  test "an unknown profile is not found", c do
    path = "/api/v1/missions/#{c.base |> String.split("/") |> Enum.at(4)}/profiles/nope/overrides"
    assert c.conn |> get(path) |> json_response(404)
  end
end
