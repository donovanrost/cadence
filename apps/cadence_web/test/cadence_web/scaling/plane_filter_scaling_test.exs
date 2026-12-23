defmodule CadenceWeb.Scaling.PlaneFilterScalingTest do
  @moduledoc """
  R77 (QA-2318, QA-4501): `?plane=` finds its spacecraft in one roster statement, so a plane filter
  on `GET /alarms` and `GET /events` costs the page, not the fleet. A world is a mission of
  `spacecraft` craft in two planes (12 vs 40); the alarm totals world holds 3 craft and 40 vs 400
  resolved alarm states.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.MonitoringPlanFixtures
  alias CadenceWeb.ScalingWorlds

  @limit 5

  setup_all do
    %{
      fleet: Scaling.worlds(&ScalingWorlds.mission(spacecraft: &1), sizes: {12, 40}),
      states: Scaling.worlds(&states_world/1, sizes: {40, 400})
    }
  end

  # Three craft (the first two in plane 1) and `n` alarm states, all back in normal.
  defp states_world(n) do
    world = ScalingWorlds.mission(spacecraft: 3)
    org = world.org.organization_id
    mission = world.mission.mission_id
    craft = Enum.map(world.spacecraft, & &1.spacecraft_id)

    for i <- 1..n do
      MonitoringPlanFixtures.alarm_state!(
        org,
        mission,
        Enum.at(craft, rem(i, 3)),
        "P.#{i}",
        "normal",
        seconds_ago: 30 + i
      )
    end

    world
  end

  for {name, path} <- [{"alarms", "/alarms"}, {"events", "/events"}] do
    test "GET #{path}?plane=1 reads the plane in SQL, not the roster", ctx do
      Scaling.assert_scales(
        ctx.fleet,
        [endpoint: "GET #{unquote(path)} [plane=1 limit=#{@limit}]", class: :constant],
        fn world ->
          conn = get(world.conn, world.base <> unquote(path) <> "?plane=1&limit=#{@limit}")
          assert conn.status == 200, "#{unquote(name)} answered #{conn.status}"
          conn
        end
      )
    end
  end

  test "GET /alarms?plane=1 costs the same however many alarm states are resolved", ctx do
    Scaling.assert_scales(
      ctx.states,
      [endpoint: "GET /alarms [plane=1 limit=#{@limit} resolved]", quantity: :states],
      fn world ->
        conn = get(world.conn, world.base <> "/alarms?plane=1&limit=#{@limit}&state=all")
        assert conn.status == 200
        conn
      end
    )
  end
end
