defmodule CadenceWeb.Console.Fleet.SpacecraftNamesAPITest do
  @moduledoc "#847: spacecraft names and SCIDs, by ids, SCIDs or search, always bounded."
  use CadenceWeb.ConnCase, async: true

  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Platform.Repo
  alias CadenceWeb.TestFixtures

  @fleet 60

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org)
    mission = TestFixtures.persist_mission!(org)
    other = TestFixtures.persist_mission!(org)
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    # 1,000 craft in one insert (the fixture writes one at a time); names out of id order, so the
    # sort is checked. One craft in another mission must never appear.
    rows =
      for n <- 1..@fleet do
        %{
          spacecraft_id: "sc-#{mission.mission_id}-#{n}",
          organization_id: org.organization_id,
          mission_id: mission.mission_id,
          display_name:
            "EARENDIL-#{String.pad_leading(Integer.to_string(@fleet + 1 - n), 4, "0")}",
          scid: n,
          inserted_at: now
        }
      end

    {@fleet, _} = Repo.insert_all("mission_spacecraft", rows, prefix: "fleet")
    TestFixtures.persist_spacecraft!(other, display_name: "ELSEWHERE-1")

    %{
      conn: TestFixtures.member_conn(user),
      base: "/api/v1/missions/#{mission.mission_id}/spacecraft/names",
      mission: mission
    }
  end

  defp names(conn, path), do: conn |> get(path) |> json_response(200)

  test "without q, ids or scids it is a bounded page of 20 with matched, never the mission", c do
    first = names(c.conn, c.base)
    assert length(first["data"]["names"]) == 20
    assert first["data"]["matched"] == @fleet
    assert cursor = first["meta"]["next_cursor"]

    second = names(c.conn, c.base <> "?cursor=" <> cursor)
    all = first["data"]["names"] ++ second["data"]["names"]
    assert length(Enum.uniq_by(all, & &1["id"])) == 40
    assert Enum.map(all, & &1["name"]) == Enum.sort(Enum.map(all, & &1["name"]))
    refute Enum.any?(all, &(&1["name"] == "ELSEWHERE-1"))
    assert %{"id" => _id, "name" => "EARENDIL-0001", "scid" => @fleet} = hd(all)

    # An empty q is the same, and a limit past 50 is the default.
    assert names(c.conn, c.base <> "?q=") == first
    assert length(names(c.conn, c.base <> "?limit=500")["data"]["names"]) == 20
    assert length(names(c.conn, c.base <> "?limit=50")["data"]["names"]) == 50
  end

  test "answers only the given ids, at most 100", c do
    ids = "sc-#{c.mission.mission_id}-1,sc-#{c.mission.mission_id}-2"

    assert %{"data" => %{"names" => named}, "meta" => %{"next_cursor" => nil}} =
             names(c.conn, c.base <> "?ids=" <> ids)

    assert named |> Enum.map(& &1["scid"]) |> Enum.sort() == [1, 2]

    too_many = Enum.map_join(1..101, ",", &"sc-#{c.mission.mission_id}-#{&1}")

    assert %{"error" => %{"code" => "invalid_params"}} =
             c.conn |> get(c.base <> "?ids=" <> too_many) |> json_response(422)
  end

  test "answers the spacecraft that hold the given SCIDs, at most 100, archived ones named", c do
    %{"data" => %{"names" => named}} = names(c.conn, c.base <> "?scids=1,2,5000")
    assert named |> Enum.map(& &1["scid"]) == [1, 2]
    assert Enum.all?(named, &match?(%{"id" => _, "name" => _, "scid" => _}, &1))

    # A saved scope may name an archived spacecraft: it still shows its name.
    id = "sc-#{c.mission.mission_id}-1"

    {:ok, _archived} =
      SpacecraftStore.archive_spacecraft(c.mission.organization_id, c.mission.mission_id, id, %{})

    assert [%{"id" => ^id, "scid" => 1}] = names(c.conn, c.base <> "?scids=1")["data"]["names"]
    assert [%{"id" => ^id}] = names(c.conn, c.base <> "?ids=" <> id)["data"]["names"]

    too_many = Enum.map_join(1..101, ",", & &1)

    assert %{"error" => %{"code" => "invalid_params"}} =
             c.conn |> get(c.base <> "?scids=" <> too_many) |> json_response(422)

    assert %{"error" => %{"code" => "invalid_params"}} =
             c.conn |> get(c.base <> "?scids=1,x") |> json_response(422)
  end

  test "searches by name or by the start of the SCID, with how many match", c do
    by_name = names(c.conn, c.base <> "?q=earendil-000")
    assert by_name["data"]["matched"] == 9
    assert length(by_name["data"]["names"]) == 9
    assert by_name["meta"]["next_cursor"] == nil

    first = names(c.conn, c.base <> "?q=EARENDIL&limit=5")
    assert length(first["data"]["names"]) == 5
    assert first["data"]["matched"] == @fleet
    assert cursor = first["meta"]["next_cursor"]

    second = names(c.conn, c.base <> "?q=EARENDIL&limit=5&cursor=" <> cursor)
    all = first["data"]["names"] ++ second["data"]["names"]
    assert length(Enum.uniq_by(all, & &1["id"])) == 10
    assert Enum.map(all, & &1["name"]) == Enum.sort(Enum.map(all, & &1["name"]))

    # The SCID's start: 12 matches SCID 12 (and the name ending 0012).
    by_scid = names(c.conn, c.base <> "?q=12&limit=50")
    assert Enum.any?(by_scid["data"]["names"], &(&1["scid"] == 12))

    # Nothing from another mission, and the default page is 20.
    assert %{"data" => %{"names" => [], "matched" => 0}} =
             names(c.conn, c.base <> "?q=ELSEWHERE")

    assert length(names(c.conn, c.base <> "?q=")["data"]["names"]) == 20

    assert %{"error" => %{"code" => "invalid_params"}} =
             c.conn |> get(c.base <> "?q=a&cursor=nope") |> json_response(422)
  end

  test "refuses a cursor it didn't make", c do
    assert %{"error" => %{"code" => "invalid_params"}} =
             c.conn |> get(c.base <> "?cursor=not-a-cursor") |> json_response(422)
  end
end
