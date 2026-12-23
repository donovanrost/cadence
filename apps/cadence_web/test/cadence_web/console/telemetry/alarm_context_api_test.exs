defmodule CadenceWeb.Console.Telemetry.AlarmContextAPITest do
  @moduledoc """
  QA-9401: `GET /spacecraft/:id/alarm-context` is the alarm screens' reads after the point is
  known, in one request. Every section equals the body of the read it stands in for.
  """
  use CadenceWeb.ConnCase, async: false

  import Ecto.Query

  alias Cadence.MonitoringPlanFixtures
  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Alarms.{EpisodeEventRow, EpisodeRow}
  alias CadenceWeb.MissionReadModelFixtures
  alias CadenceWeb.TestFixtures

  @sc "spacecraft-001"
  @point "HK.counter"
  # seed_mission_read_models ingests one HK packet received at this instant.
  @received ~U[2023-11-15 23:15:00Z]

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org)
    mission = TestFixtures.persist_mission!(org)
    MissionReadModelFixtures.seed_mission_read_models(org.organization_id, mission.mission_id)

    MonitoringPlanFixtures.alarm_state!(
      org.organization_id,
      mission.mission_id,
      @sc,
      @point,
      "warning"
    )

    {1, _} =
      Repo.update_all(
        from(e in EpisodeRow, where: e.mission_id == ^mission.mission_id),
        set: [opened_at: DateTime.add(DateTime.utc_now(), -3_600)]
      )

    %{user: user, org: org, mission: mission}
  end

  defp base(c), do: "/api/v1/missions/#{c.mission.mission_id}"

  defp get_json(c, path, status \\ 200),
    do: c.user |> TestFixtures.member_conn() |> get(base(c) <> path) |> json_response(status)

  defp window do
    from = @received |> DateTime.add(-1_800) |> DateTime.to_iso8601() |> URI.encode_www_form()
    to = @received |> DateTime.add(1_800) |> DateTime.to_iso8601() |> URI.encode_www_form()
    "from=#{from}&to=#{to}&max_points=60"
  end

  defp context(c, query \\ ""),
    do: get_json(c, "/spacecraft/#{@sc}/alarm-context?#{window()}#{query}")["data"]

  defp open_id(c), do: hd(get_json(c, "/alarm-episodes")["data"]["episodes"])["id"]

  # `AlarmPage` composes the contact facts of the craft; Telemetry's context sends them null.
  defp without_contact(%{"spacecraft" => craft} = episode),
    do: %{episode | "spacecraft" => Map.drop(craft, ["in_contact", "next_aos_at"])}

  test "an active alarm: its row, open episode, history and intervals equal the individual reads",
       c do
    data = context(c)
    id = open_id(c)

    assert [alarm] = get_json(c, "/alarms?spacecraft_id=#{@sc}")["data"]["alarms"]
    assert data["alarm"] == alarm
    assert data["point"] == %{"id" => @point, "name" => @point, "unit" => "count"}
    assert data["resolved"] == nil
    assert data["sisters"] == nil

    episode = get_json(c, "/alarm-episodes/#{id}")["data"]
    assert without_contact(data["episode"]) == without_contact(episode)
    assert data["episode"]["spacecraft"]["in_contact"] == nil
    assert data["episode"]["spacecraft"]["next_aos_at"] == nil

    history =
      get_json(c, "/telemetry/points/#{@point}/history?#{window()}&spacecraft_id=#{@sc}")["data"]

    intervals =
      get_json(c, "/limits/points/#{@point}/intervals?#{window()}&spacecraft_id=#{@sc}")["data"]

    assert data["trend"]["history"] == history
    assert data["trend"]["intervals"] == intervals
    assert data["trend"]["unavailable"] == []
    assert [%{"count" => 1}] = history["buckets"]
  end

  test "with two open episodes on the point it is the one the console's own pick finds", c do
    # The list's order is critical first, then unacknowledged, then newest: a critical episode that
    # opened EARLIER than the seeded one still comes first.
    opened = DateTime.add(DateTime.utc_now(), -7_200)

    Repo.insert!(%EpisodeRow{
      episode_id: "alarm_episode_critical_older",
      organization_id: c.org.organization_id,
      mission_id: c.mission.mission_id,
      spacecraft_id: @sc,
      spacecraft_scope_id: @sc,
      source: "catalog_monitoring",
      subject_key: @point,
      parameter_ref: @point,
      point_name: @point,
      severity: "critical",
      peak_severity: "critical",
      source_state: "critical",
      state: "active",
      opened_at: opened,
      last_observed_at: opened,
      last_evaluated_at: opened
    })

    [first | _] = get_json(c, "/alarm-episodes?spacecraft_id=#{@sc}")["data"]["episodes"]
    assert first["id"] == "alarm_episode_critical_older"
    assert context(c)["episode"]["id"] == first["id"]
  end

  test "the hints pick the alarm: ?point= and ?alarm= name one, a miss falls to the worst", c do
    MonitoringPlanFixtures.alarm_state!(
      c.org.organization_id,
      c.mission.mission_id,
      @sc,
      "HK.voltage",
      "critical"
    )

    [worst | rest] = get_json(c, "/alarms?spacecraft_id=#{@sc}")["data"]["alarms"]
    assert worst["point"]["id"] == "HK.voltage"
    [counter] = rest

    assert context(c)["alarm"] == worst
    assert context(c, "&point=#{@point}")["alarm"] == counter
    assert context(c, "&alarm=#{counter["id"]}")["alarm"] == counter
    assert context(c, "&alarm=nope&point=nope")["alarm"] == worst
  end

  test "with no active alarm it reads the newest cleared episode, without events", c do
    cleared = DateTime.add(DateTime.utc_now(), -600)

    {1, _} =
      Repo.update_all(from(e in EpisodeRow, where: e.mission_id == ^c.mission.mission_id),
        set: [state: "cleared", cleared_at: cleared]
      )

    Repo.delete_all(from(s in Cadence.Telemetry.Semantics.Observations.LatestAlarmStateRow))

    data = context(c)
    assert data["alarm"] == nil
    assert data["episode"] == nil
    assert %{"status" => "cleared", "point" => %{"id" => @point}} = data["resolved"]
    refute Map.has_key?(data["resolved"], "events")
    assert data["point"]["id"] == @point
    assert data["trend"]["history"]["point_id"] == @point
  end

  test "a spacecraft with no alarm and no episode has nothing to say", c do
    craft = TestFixtures.persist_spacecraft!(c.mission, scid: 7)

    data =
      get_json(c, "/spacecraft/scid:7/alarm-context?#{window()}")["data"]

    assert data["spacecraft_id"] == craft.spacecraft_id

    assert %{"alarm" => nil, "episode" => nil, "resolved" => nil, "point" => nil, "trend" => nil} =
             data
  end

  test "an SCID the mission does not hold is spacecraft_not_found", c do
    assert %{"error" => %{"code" => "spacecraft_not_found"}} =
             get_json(c, "/spacecraft/scid:99/alarm-context?#{window()}", 404)

    assert %{"error" => %{"code" => "spacecraft_not_found"}} =
             get_json(c, "/spacecraft/scid:x/alarm-context?#{window()}", 404)
  end

  test "sisters=1 counts the plane's other craft alarming on the point", c do
    [me, b, other_plane, quiet] =
      for {scid, plane} <- [{11, 1}, {12, 1}, {13, 2}, {14, 1}] do
        TestFixtures.persist_spacecraft!(c.mission, scid: scid, metadata: %{"plane" => plane})
      end

    for craft <- [me, b, other_plane] do
      MonitoringPlanFixtures.alarm_state!(
        c.org.organization_id,
        c.mission.mission_id,
        craft.spacecraft_id,
        @point,
        "warning"
      )
    end

    path = "/spacecraft/#{me.spacecraft_id}/alarm-context?#{window()}&sisters=1"
    assert %{"plane" => 1, "total" => 1} = get_json(c, path)["data"]["sisters"]

    # What the phone read before: the list, same plane, same point, other craft.
    listed =
      get_json(
        c,
        "/alarms?point_id=#{@point}&plane=1&exclude_spacecraft_id=#{me.spacecraft_id}&limit=1"
      )

    assert listed["data"]["total"] == 1
    refute quiet.spacecraft_id == me.spacecraft_id
  end

  describe "the sisters panel at setup (plane_of, sisters_of, sisters=panel)" do
    setup c do
      [me, b, other_plane] =
        for {scid, plane} <- [{11, 1}, {12, 1}, {13, 2}] do
          TestFixtures.persist_spacecraft!(c.mission, scid: scid, metadata: %{"plane" => plane})
        end

      for craft <- [me, b, other_plane] do
        MonitoringPlanFixtures.alarm_state!(
          c.org.organization_id,
          c.mission.mission_id,
          craft.spacecraft_id,
          @point,
          "warning"
        )
      end

      %{me: me, b: b}
    end

    test "/alarms?sisters_of= is the list the panel read with its plane and point", c do
      explicit =
        get_json(
          c,
          "/alarms?point_id=#{@point}&plane=1&exclude_spacecraft_id=#{c.me.spacecraft_id}&limit=200"
        )["data"]

      assert [%{"spacecraft_id" => id}] = explicit["alarms"]
      assert id == c.b.spacecraft_id

      by_scid = get_json(c, "/alarms?sisters_of=scid:11&limit=200")["data"]
      assert Enum.map(by_scid["alarms"], & &1["id"]) == Enum.map(explicit["alarms"], & &1["id"])
      assert by_scid["total"] == 1
      # The point it took is named, so a screen on another point reads by its own.
      assert by_scid["scoped_point_id"] == @point
      assert get_json(c, "/alarms?plane=1")["data"]["scoped_point_id"] == nil
    end

    test "a craft with no alarm or no plane has no sisters", c do
      quiet = TestFixtures.persist_spacecraft!(c.mission, scid: 20, metadata: %{"plane" => 1})
      none = get_json(c, "/alarms?sisters_of=scid:20&limit=200")["data"]
      assert none["alarms"] == [] and none["total"] == 0
      assert none["scoped_point_id"] == ""
      refute quiet.spacecraft_id == c.me.spacecraft_id
    end

    test "/fleet?plane_of= is the craft's plane page", c do
      by_plane = get_json(c, "/fleet?plane=1&limit=200")["data"]["spacecraft"]
      of = get_json(c, "/fleet?plane_of=scid:11&limit=200")["data"]["spacecraft"]
      assert Enum.sort(Enum.map(of, & &1["id"])) == Enum.sort(Enum.map(by_plane, & &1["id"]))
      assert length(of) == 2

      lonely = TestFixtures.persist_spacecraft!(c.mission, scid: 21)
      assert get_json(c, "/fleet?plane_of=#{lonely.spacecraft_id}")["data"]["spacecraft"] == []
    end

    test "sisters=panel adds the sparklines of the sisters, the histories body", c do
      path = "/spacecraft/scid:11/alarm-context?#{window()}&sisters=panel"
      %{"total" => 1, "sparks" => sparks} = get_json(c, path)["data"]["sisters"]
      assert sparks["point_id"] == @point
      assert [%{"spacecraft_id" => id}] = sparks["series"]
      assert id == c.b.spacecraft_id

      counted = get_json(c, "/spacecraft/scid:11/alarm-context?#{window()}&sisters=1")["data"]
      assert counted["sisters"]["sparks"] == nil
    end
  end

  test "a bad window or subject is invalid_params", c do
    assert %{"error" => %{"code" => "invalid_params"}} =
             get_json(c, "/spacecraft/#{@sc}/alarm-context?from=nope", 422)

    assert %{"error" => %{"code" => "invalid_params"}} =
             get_json(c, "/spacecraft/#{@sc}/alarm-context?subject=x", 422)

    assert %{"error" => %{"code" => "invalid_params"}} =
             get_json(c, "/spacecraft/#{@sc}/alarm-context?subject=episode&max_points=0", 422)
  end

  describe "subject=episode (History)" do
    setup c do
      opened = DateTime.add(DateTime.utc_now(), -3 * 86_400)
      cleared = DateTime.add(opened, 600)

      Repo.insert!(%EpisodeRow{
        episode_id: "alarm_episode_past",
        organization_id: c.org.organization_id,
        mission_id: c.mission.mission_id,
        spacecraft_id: @sc,
        spacecraft_scope_id: @sc,
        source: "ground_limit",
        subject_key: @point,
        parameter_ref: @point,
        point_name: @point,
        severity: "critical",
        peak_severity: "critical",
        source_state: "red_low",
        state: "cleared",
        opened_at: opened,
        last_observed_at: cleared,
        last_evaluated_at: cleared,
        cleared_at: cleared
      })

      Repo.insert!(%EpisodeEventRow{
        event_id: "alarm_event_past",
        episode_id: "alarm_episode_past",
        organization_id: c.org.organization_id,
        mission_id: c.mission.mission_id,
        kind: "cleared",
        at: cleared,
        payload: %{"cause" => "in_limits"}
      })

      %{opened: opened, cleared: cleared}
    end

    defp episode_context(c, query \\ ""),
      do: get_json(c, "/spacecraft/#{@sc}/alarm-context?subject=episode#{query}")["data"]

    test "opens on the open episode, with the occurrences the history read gives", c do
      id = open_id(c)
      data = episode_context(c)

      assert data["episode_id"] == id

      assert data["occurrences"] ==
               get_json(c, "/alarm-episodes/#{id}/history?scope=alarm&limit=200")["data"]

      assert data["trend"]["history"]["point_id"] == @point
      assert data["trend"]["history"]["from"] == data["window"]["from"]
      assert data["trend"]["intervals"]["point_id"] == @point
    end

    test "?episode= names one of the craft's; an unknown one falls to the default", c do
      id = open_id(c)

      assert episode_context(c, "&episode=alarm_episode_past")["episode_id"] ==
               "alarm_episode_past"

      assert episode_context(c, "&episode=alarm_episode_nope")["episode_id"] == id
    end

    test "the window is two hours either side, never past now", c do
      data = episode_context(c, "&episode=alarm_episode_past")
      from = DateTime.add(c.opened, -7_200)
      to = DateTime.add(c.cleared, 7_200)

      assert {:ok, got_from, _} = DateTime.from_iso8601(data["window"]["from"])
      assert {:ok, got_to, _} = DateTime.from_iso8601(data["window"]["to"])
      assert abs(DateTime.diff(got_from, from, :millisecond)) <= 1
      assert abs(DateTime.diff(got_to, to, :millisecond)) <= 1

      open = episode_context(c)
      assert {:ok, open_to, _} = DateTime.from_iso8601(open["window"]["to"])
      assert DateTime.compare(open_to, DateTime.utc_now()) in [:lt, :eq]
    end

    test "a craft with no episodes has no pick" do
      org = TestFixtures.persist_org!()
      user = TestFixtures.persist_user!()
      TestFixtures.grant_membership!(user, org)
      mission = TestFixtures.persist_mission!(org)
      craft = TestFixtures.persist_spacecraft!(mission, scid: 5)

      data =
        user
        |> TestFixtures.member_conn()
        |> get(
          "/api/v1/missions/#{mission.mission_id}/spacecraft/#{craft.spacecraft_id}/alarm-context?subject=episode"
        )
        |> json_response(200)
        |> Map.fetch!("data")

      assert %{"episode_id" => nil, "window" => nil, "trend" => nil, "occurrences" => nil} = data
    end
  end
end
