defmodule CadenceWeb.Console.Fleet.FleetPageAPITest do
  @moduledoc """
  R50a: `GET /fleet` is the envelope and one worst-first page, `/fleet/layout` the compact whole
  fleet, `/fleet/ids` the ids a filter keeps, `/fleet/spacecraft/:id` one row with its neighbours.
  """
  use CadenceWeb.ConnCase, async: true

  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Semantics.Observations.{FleetAlarms, LatestAlarmStateRow}
  alias CadenceWeb.TestFixtures

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org)
    mission = TestFixtures.persist_mission!(org)

    craft =
      for {name, scid, plane, slot} <- [
            {"ALPHA", 1, 1, 2},
            {"BRAVO", 2, 1, 1},
            {"CHARLIE", 3, 2, 1},
            {"DELTA", 4, nil, nil}
          ] do
        metadata = if plane, do: %{"plane" => plane, "slot" => slot}, else: %{}

        TestFixtures.persist_spacecraft!(mission,
          display_name: name,
          scid: scid,
          metadata: metadata
        )
      end

    # BRAVO and CHARLIE are critical (CHARLIE twice as bad); ALPHA and DELTA never heard.
    [_alpha, bravo, charlie, _delta] = craft
    alarm!(mission, bravo, ["HEALTH.mode"])
    alarm!(mission, charlie, ["HEALTH.mode", "HEALTH.temp"])

    %{
      conn: TestFixtures.member_conn(user),
      base: "/api/v1/missions/#{mission.mission_id}",
      org: org,
      mission: mission,
      craft: craft
    }
  end

  defp alarm!(mission, craft, parameters) do
    at = ~U[2026-11-26 12:00:00.000000Z]

    for parameter <- parameters do
      %{
        organization_id: mission.organization_id,
        mission_id: mission.mission_id,
        spacecraft_id: craft.spacecraft_id,
        parameter_id: parameter,
        policy_id: "policy-1",
        evaluation_id: "eval-#{parameter}",
        transition_id: "tr-#{parameter}",
        effective_state: "critical",
        generation_time: at,
        receipt_time: at
      }
      |> LatestAlarmStateRow.changeset()
      |> Repo.insert!()
    end

    FleetAlarms.refresh(Repo, mission.organization_id, mission.mission_id, [craft.spacecraft_id])
  end

  defp read(c, query \\ ""), do: c.conn |> get(c.base <> "/fleet" <> query) |> json_response(200)
  defp names(body), do: Enum.map(body["data"]["spacecraft"], & &1["name"])

  test "the page is worst first, with the whole mission's envelope", c do
    body = read(c)

    # critical (more violating points first), then never heard by SCID.
    assert names(body) == ~w(CHARLIE BRAVO ALPHA DELTA)
    assert body["data"]["matched"] == 4
    assert body["data"]["planes"] == [1, 2]
    assert %{"total" => 4, "critical" => 2, "never_heard" => 2} = body["data"]["counts"]
    assert %{"queued" => 0} = body["data"]["commands"]
    assert body["meta"]["next_cursor"] == nil
    # The row is the row it was: the console reads these fields.
    assert %{"scid" => 3, "plane" => 2, "slot" => 1, "state" => "critical"} =
             hd(body["data"]["spacecraft"])
  end

  test "a limit pages it, and the counts and matched stay the mission's and the filter's", c do
    first = read(c, "?limit=1")
    assert names(first) == ["CHARLIE"]
    assert first["data"]["counts"]["total"] == 4
    assert first["data"]["matched"] == 4
    assert cursor = first["meta"]["next_cursor"]

    second = read(c, "?limit=2&cursor=" <> cursor)
    assert names(second) == ~w(BRAVO ALPHA)
    assert third = second["meta"]["next_cursor"]
    assert names(read(c, "?limit=2&cursor=" <> third)) == ["DELTA"]
  end

  test "filters by state, plane, text and ids; the envelope stays whole", c do
    critical = read(c, "?state=critical")
    assert names(critical) == ~w(CHARLIE BRAVO)
    assert critical["data"]["matched"] == 2
    assert critical["data"]["counts"]["total"] == 4

    assert names(read(c, "?state=never_heard,critical&plane=1")) == ~w(BRAVO ALPHA)
    assert names(read(c, "?q=del")) == ["DELTA"]
    assert names(read(c, "?q=3")) == ["CHARLIE"]

    [alpha | _rest] = c.craft
    assert names(read(c, "?ids=#{alpha.spacecraft_id},nobody")) == ["ALPHA"]
  end

  test "refuses what it cannot read", c do
    for query <- [
          "?limit=0",
          "?limit=201",
          "?limit=x",
          "?state=mauve",
          "?plane=a",
          "?cursor=nope"
        ] do
      assert %{"error" => %{"code" => "invalid_params"}} =
               c.conn |> get(c.base <> "/fleet" <> query) |> json_response(422)
    end

    too_many = Enum.map_join(1..101, ",", &"sc-#{&1}")

    assert %{"error" => %{"code" => "invalid_params"}} =
             c.conn |> get(c.base <> "/fleet?ids=" <> too_many) |> json_response(422)
  end

  test "layout is the compact row of every spacecraft", c do
    %{"data" => %{"rows" => rows, "observed_at" => _at}} =
      c.conn |> get(c.base <> "/fleet/layout") |> json_response(200)

    assert length(rows) == 4

    assert rows |> hd() |> Map.keys() |> Enum.sort() ==
             ~w(id in_contact last_received_at name phase_deg plane profile_id scid slot state worst_point)

    assert Enum.find(rows, &(&1["name"] == "BRAVO"))
           |> Map.take(["scid", "plane", "slot", "state"]) ==
             %{"scid" => 2, "plane" => 1, "slot" => 1, "state" => "critical"}
  end

  test "a layout row names its profile, when it was heard and its worst point (R66)", c do
    [_alpha, bravo | _rest] = c.craft

    %{"data" => %{"rows" => rows}} =
      c.conn |> get(c.base <> "/fleet/layout") |> json_response(200)

    row = Enum.find(rows, &(&1["id"] == bravo.spacecraft_id))
    assert row["profile_id"] == nil
    assert row["last_received_at"] == "2026-11-26T12:00:00Z"
    assert Enum.find(rows, &(&1["name"] == "DELTA"))["last_received_at"] == nil

    assert %{"point_name" => _name, "source" => "catalog_monitoring", "evaluated_at" => nil} =
             row["worst_point"]

    # A spacecraft with no limit alarm has none.
    assert Enum.find(rows, &(&1["name"] == "DELTA"))["worst_point"] == nil
  end

  test "a filtered page carries the counts of the rows the filter keeps (R66)", c do
    all = read(c)["data"]
    critical = read(c, "?state=critical")["data"]

    assert all["matched_counts"] == Map.drop(all["counts"], ~w(critical_delta_1h passes_next_2h))
    assert all["counts"]["total"] == 4

    assert critical["matched"] == 2
    # The mission-wide counts stay as they were.
    assert critical["counts"] == all["counts"]

    assert %{"total" => 2, "critical" => 2, "caution" => 0, "nominal" => 0, "in_contact" => nil} =
             critical["matched_counts"]

    # A page of one row still counts every row the filter keeps.
    assert read(c, "?plane=1&limit=1")["data"]["matched_counts"]["total"] == 2
    assert read(c, "?plane=9")["data"]["matched_counts"]["total"] == 0
  end

  test "ids are the filtered ids, worst first", c do
    %{"data" => %{"ids" => ids, "truncated" => false}} =
      c.conn |> get(c.base <> "/fleet/ids?state=critical") |> json_response(200)

    assert ids == Enum.map(Enum.reverse(Enum.slice(c.craft, 1, 2)), & &1.spacecraft_id)
  end

  test "one spacecraft is its full row and its neighbours, by id or by SCID", c do
    [alpha, bravo, _charlie, delta] = c.craft

    # Plane 1 by slot: BRAVO (slot 1), ALPHA (slot 2).
    by_id =
      c.conn |> get(c.base <> "/fleet/spacecraft/#{alpha.spacecraft_id}") |> json_response(200)

    assert %{"spacecraft" => %{"name" => "ALPHA", "in_contact" => nil}} = by_id["data"]
    assert by_id["data"]["prev"] == %{"id" => bravo.spacecraft_id, "scid" => 2, "name" => "BRAVO"}
    assert by_id["data"]["next"] == nil

    by_scid = c.conn |> get(c.base <> "/fleet/spacecraft/scid:1") |> json_response(200)
    assert by_scid["data"] == by_id["data"]

    # No plane: the whole fleet by SCID.
    free =
      c.conn |> get(c.base <> "/fleet/spacecraft/#{delta.spacecraft_id}") |> json_response(200)

    assert %{"prev" => %{"scid" => 3}, "next" => nil} = free["data"]

    assert %{"error" => %{"code" => "spacecraft_not_found"}} =
             c.conn |> get(c.base <> "/fleet/spacecraft/scid:99") |> json_response(404)
  end

  test "contact=1 keeps only the spacecraft in contact now (none is tracked here)", c do
    all = c.conn |> get(c.base <> "/fleet") |> json_response(200)
    in_contact = c.conn |> get(c.base <> "/fleet?contact=1") |> json_response(200)
    assert all["data"]["matched"] == 4
    assert in_contact["data"]["matched"] == 0
    assert in_contact["data"]["counts"] == all["data"]["counts"]
  end

  describe "a spacecraft path segment may be scid:<n>" do
    test "resolves to the spacecraft, whatever route reads it", c do
      [alpha | _rest] = c.craft
      by_id = c.conn |> get(c.base <> "/spacecraft/#{alpha.spacecraft_id}") |> json_response(200)
      by_scid = c.conn |> get(c.base <> "/spacecraft/scid:1") |> json_response(200)
      assert by_scid == by_id
      assert by_scid["data"]["spacecraft"]["name"] == "ALPHA"
    end

    test "the spacecraft_id query of a list read may be scid:<n> too (R50c)", c do
      [_alpha, bravo | _rest] = c.craft

      by_id =
        c.conn
        |> get(c.base <> "/alarms?spacecraft_id=#{bravo.spacecraft_id}")
        |> json_response(200)

      by_scid = c.conn |> get(c.base <> "/alarms?spacecraft_id=scid:2") |> json_response(200)
      assert by_scid["data"]["alarms"] == by_id["data"]["alarms"]
      assert by_scid["data"]["alarms"] != []

      assert %{"error" => %{"code" => "spacecraft_not_found"}} =
               c.conn |> get(c.base <> "/alarms?spacecraft_id=scid:99") |> json_response(404)
    end

    test "a SCID nobody holds, or text that is not a number, is spacecraft_not_found", c do
      for ref <- ["scid:99", "scid:", "scid:abc", "scid:-1", "scid:1x"] do
        assert %{"error" => %{"code" => "spacecraft_not_found"}} =
                 c.conn |> get(c.base <> "/spacecraft/#{ref}") |> json_response(404)
      end
    end

    test "another mission's SCID is a miss", c do
      other = TestFixtures.persist_mission!(c.org)
      TestFixtures.persist_spacecraft!(other, display_name: "OTHER", scid: 77)

      assert %{"error" => %{"code" => "spacecraft_not_found"}} =
               c.conn |> get(c.base <> "/spacecraft/scid:77") |> json_response(404)
    end

    test "an id passes through untouched", c do
      assert %{"error" => %{"code" => "spacecraft_not_found"}} =
               c.conn |> get(c.base <> "/spacecraft/spacecraft-nobody") |> json_response(404)
    end
  end
end
