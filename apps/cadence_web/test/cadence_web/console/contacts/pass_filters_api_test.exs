defmodule CadenceWeb.Console.Contacts.PassFiltersAPITest do
  @moduledoc """
  R84 (QA-5201): `GET /passes?attention=open` keeps the passes with an open or acknowledged
  attention item, and `ids` the reservations asked for, both in SQL before the page is cut. Their
  counts and cursor describe the filtered window.
  """
  use CadenceWeb.ConnCase, async: false

  alias Cadence.CommandGroupFixtures
  alias CadenceWeb.TestFixtures

  setup do
    org = TestFixtures.persist_org!()
    admin = TestFixtures.persist_user!(display_name: "Ada Admin")
    member = TestFixtures.persist_user!(display_name: "Mira K.")
    TestFixtures.grant_membership!(admin, org, role: :organization_admin)
    TestFixtures.grant_membership!(member, org, role: :member)
    mission = TestFixtures.persist_mission!(org)
    craft = TestFixtures.persist_spacecraft!(mission, display_name: "EARENDIL-001")
    now = DateTime.utc_now()

    [flagged, clean, other] =
      for hours <- [1, 2, 3] do
        org.organization_id
        |> CommandGroupFixtures.commandable_pass!(
          mission.mission_id,
          craft.spacecraft_id,
          DateTime.add(now, hours * 1_800)
        )
        |> Map.fetch!(:provider_reservation_id)
      end

    base = "/api/v1/missions/#{mission.mission_id}"
    # The fixture's provider isn't reachable: the cancel fails and raises a pass_release item.
    admin
    |> TestFixtures.member_conn()
    |> post(base <> "/passes/#{flagged}/release", %{"expected_provider_revision" => 1})
    |> json_response(502)

    %{
      admin: admin,
      member: member,
      base: base,
      flagged: flagged,
      clean: clean,
      other: other,
      window:
        "from=#{DateTime.to_iso8601(now)}&to=#{DateTime.to_iso8601(DateTime.add(now, 14_400))}"
    }
  end

  defp list(c, user, query) do
    user |> TestFixtures.member_conn() |> get("#{c.base}/passes?#{c.window}&#{query}")
  end

  defp ids(conn), do: for(p <- json_response(conn, 200)["data"]["passes"], do: p["id"])

  test "attention=open keeps the passes with an item, and counts only those", c do
    conn = list(c, c.admin, "attention=open")
    assert ids(conn) == [c.flagged]
    assert %{"counts" => %{"total" => 1, "booked" => 1}} = json_response(conn, 200)["data"]
    assert length(ids(list(c, c.admin, ""))) == 3
  end

  test "ids keeps exactly the reservations asked for", c do
    assert Enum.sort(ids(list(c, c.admin, "ids=#{c.clean},#{c.other}"))) ==
             Enum.sort([c.clean, c.other])

    assert ids(list(c, c.admin, "ids=#{c.clean},missing")) == [c.clean]
  end

  test "a cursor of one filter is refused under another", c do
    cursor =
      c |> list(c.admin, "limit=1") |> json_response(200) |> get_in(["meta", "next_cursor"])

    assert is_binary(cursor)
    conn = list(c, c.admin, "attention=open&cursor=#{cursor}")
    assert %{"error" => %{"details" => %{"cursor" => _}}} = json_response(conn, 422)
  end

  test "bad values are refused with the key named", c do
    assert %{"error" => %{"details" => %{"attention" => _}}} =
             c |> list(c.admin, "attention=all") |> json_response(422)

    too_many = Enum.map_join(1..101, ",", &"r-#{&1}")

    assert %{"error" => %{"details" => %{"ids" => _}}} =
             c |> list(c.admin, "ids=#{too_many}") |> json_response(422)

    assert %{"error" => %{"details" => %{"ids" => _}}} =
             c |> list(c.admin, "attention=open&ids=#{c.clean}") |> json_response(422)

    assert %{"error" => %{"details" => %{"include" => _}}} =
             c |> list(c.admin, "attention=open&include=hand_started") |> json_response(422)
  end
end
