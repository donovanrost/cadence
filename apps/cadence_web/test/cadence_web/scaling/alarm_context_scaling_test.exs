defmodule CadenceWeb.Scaling.AlarmContextScalingTest do
  @moduledoc """
  QA-9401: `GET /spacecraft/:id/alarm-context` reads one craft's alarm, its open episode, the
  point's history and intervals (and, for History, the occurrences). Its statements and rows do
  not grow with the fleet: the same at a mission of 4 craft and of 40, with the craft's own data
  unchanged, for an active alarm, a craft with nothing to show (addressed by `scid:`), the History
  pick, and the phone's sister count.
  """
  use CadenceWeb.ScalingCase, async: false

  import Ecto.Query

  alias Cadence.MonitoringPlanFixtures
  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Alarms.EpisodeRow
  alias CadenceWeb.{ScalingWorlds, TestFixtures}

  @quiet_scid 901

  # seed_mission_read_models ingests one HK packet received at this instant.
  @received ~U[2023-11-15 23:15:00Z]

  setup_all do
    %{fleet: Scaling.worlds(&world/1, sizes: {4, 40})}
  end

  # The seeded craft has an open episode, one HK sample and an active alarm; the other craft of the
  # world are the fleet that must not matter.
  defp world(n) do
    world = ScalingWorlds.mission(spacecraft: n, read_models: true)
    [alarming | _others] = world.spacecraft

    MonitoringPlanFixtures.alarm_state!(
      world.org.organization_id,
      world.mission.mission_id,
      alarming.spacecraft_id,
      "HK.counter",
      "warning"
    )

    # The fixture's episode is dated by its 2023 sample; History reads the last 90 days.
    {1, _} =
      Repo.update_all(
        from(e in EpisodeRow, where: e.mission_id == ^world.mission.mission_id),
        set: [opened_at: DateTime.add(DateTime.utc_now(), -3_600)]
      )

    # A craft with a known SCID and nothing to say.
    TestFixtures.persist_spacecraft!(world.mission, scid: @quiet_scid)

    Map.put(world, :alarming, alarming)
  end

  defp window do
    from = @received |> DateTime.add(-1_800) |> DateTime.to_iso8601() |> URI.encode_www_form()
    to = @received |> DateTime.add(1_800) |> DateTime.to_iso8601() |> URI.encode_www_form()
    "from=#{from}&to=#{to}&max_points=60"
  end

  test "an active alarm: alarm, open episode, history and intervals in one read", ctx do
    Scaling.assert_scales(
      ctx.fleet,
      [endpoint: "GET /spacecraft/:id/alarm-context [alarm]", class: :constant],
      fn world ->
        path = "/spacecraft/#{world.alarming.spacecraft_id}/alarm-context?#{window()}"
        conn = get(world.conn, world.base <> path)
        data = json_response(conn, 200)["data"]
        assert data["alarm"]["point"]["id"] == "HK.counter"
        assert data["episode"]["point"]["id"] == "HK.counter"
        assert [_bucket] = data["trend"]["history"]["buckets"]
        conn
      end
    )
  end

  test "a craft addressed by scid: with nothing to show", ctx do
    Scaling.assert_scales(
      ctx.fleet,
      [endpoint: "GET /spacecraft/scid:N/alarm-context [none]", class: :constant],
      fn world ->
        path = "/spacecraft/scid:#{@quiet_scid}/alarm-context?#{window()}"
        conn = get(world.conn, world.base <> path)
        assert %{"alarm" => nil, "resolved" => nil} = json_response(conn, 200)["data"]
        conn
      end
    )
  end

  test "History's pick: the open episode, its history and its occurrences", ctx do
    Scaling.assert_scales(
      ctx.fleet,
      [endpoint: "GET /spacecraft/:id/alarm-context [episode]", class: :constant],
      fn world ->
        path = "/spacecraft/#{world.alarming.spacecraft_id}/alarm-context?subject=episode"
        conn = get(world.conn, world.base <> path)
        data = json_response(conn, 200)["data"]
        assert is_binary(data["episode_id"])
        assert data["occurrences"]["counts"]["d90"] == 1
        conn
      end
    )
  end

  test "the sisters panel's reads by SCID are the same at either size", ctx do
    for {name, path} <- [
          {"plane_of", "/fleet?plane_of=scid:#{@quiet_scid}&limit=200"},
          {"sisters_of", "/alarms?sisters_of=scid:#{@quiet_scid}&limit=200"}
        ] do
      Scaling.assert_scales(
        ctx.fleet,
        [
          endpoint: "GET #{String.replace(path, "scid:#{@quiet_scid}", "scid:N")} [#{name}]",
          class: :constant
        ],
        fn world ->
          conn = get(world.conn, world.base <> path)
          assert json_response(conn, 200)
          conn
        end
      )
    end
  end

  test "the sister count does not read the plane's craft", ctx do
    Scaling.assert_scales(
      ctx.fleet,
      [endpoint: "GET /spacecraft/:id/alarm-context [sisters]", class: :constant],
      fn world ->
        path =
          "/spacecraft/#{world.alarming.spacecraft_id}/alarm-context?#{window()}&sisters=panel"

        conn = get(world.conn, world.base <> path)
        assert %{"total" => 0} = json_response(conn, 200)["data"]["sisters"]
        conn
      end
    )
  end
end
