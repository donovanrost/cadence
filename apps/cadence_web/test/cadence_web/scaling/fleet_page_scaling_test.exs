defmodule CadenceWeb.Scaling.FleetPageScalingTest do
  @moduledoc """
  R73 (QA-5001): `GET /fleet` reads the roster for the page, not for the fleet. In a fleet whose
  spacecraft were all heard (a receipt two hours old each, so the live facts name every one of
  them, in one of two planes), at 12 and at 40 spacecraft:

  - every page and filter runs the same statements and returns the same rows;
  - the roster is one statement that returns the page and its counts;
  - `GET /fleet/layout`, which draws the whole fleet, is one roster statement with a row per
    spacecraft and no other read of the roster.

  The node's current-value store runs in memory for this module (`CurrentValueStore.ETS`), as in
  `attention_stale_scaling_test.exs`, so a spacecraft can be heard long ago without a packet.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Telemetry.Storage.CurrentValueStore
  alias Cadence.Telemetry.Storage.CurrentValueStore.ETS
  alias CadenceWeb.ScalingWorlds

  @limit 5

  setup_all do
    saved = Application.get_env(:cadence_telemetry, :telemetry_current_value_store)
    Application.put_env(:cadence_telemetry, :telemetry_current_value_store, module: ETS)

    ExUnit.Callbacks.on_exit(fn ->
      Application.put_env(:cadence_telemetry, :telemetry_current_value_store, saved)
    end)

    start_supervised!(CurrentValueStore.child_spec(CurrentValueStore.policy(module: ETS)))

    %{
      heard: Scaling.worlds(&ScalingWorlds.mission(spacecraft: &1, stale: true), sizes: {12, 40})
    }
  end

  # The statements on the roster of one request: `{sql, runs, rows returned}`.
  defp roster(world, path) do
    conn = get(world.conn, world.base <> path)
    assert conn.status == 200
    cost = conn.private.cadence_request_cost

    for {sql, runs} <- cost.statements, String.contains?(sql, "fleet.mission_spacecraft") do
      {sql, runs, cost.statement_rows[sql]}
    end
  end

  for {label, query} <- [
        {"a page", ""},
        {"a state filter", "&state=stale"},
        {"a plane filter", "&plane=1"},
        {"a text filter", "&q=sc"},
        {"ids", "&ids=none-1,none-2"}
      ] do
    test "GET /fleet?limit=5 with #{label} costs the same at 12 and at 40 spacecraft", ctx do
      Scaling.assert_scales(
        ctx.heard,
        [endpoint: "GET /fleet [limit=5 #{unquote(label)}]", class: :constant],
        fn world -> get(world.conn, world.base <> "/fleet?limit=#{@limit}" <> unquote(query)) end
      )
    end
  end

  test "GET /fleet reads the roster in one statement that returns the page and its counts", ctx do
    for {world, n} <- [{ctx.heard.small, 12}, {ctx.heard.large, 40}] do
      assert [{_sql, 1, rows}] = roster(world, "/fleet?limit=#{@limit}")
      # The page and the row that says there is a next page.
      assert rows == @limit + 1, "#{n} spacecraft: the statement returned #{rows} rows"
    end
  end

  test "GET /fleet/ids reads the roster in one statement that returns the ids", ctx do
    for {world, n} <- [{ctx.heard.small, 12}, {ctx.heard.large, 40}] do
      assert [{_sql, 1, ^n}] = roster(world, "/fleet/ids")
    end
  end

  test "GET /fleet/layout reads the whole fleet in one roster statement, a row per spacecraft",
       ctx do
    for {world, n} <- [{ctx.heard.small, 12}, {ctx.heard.large, 40}] do
      assert [{_sql, 1, ^n}] = roster(world, "/fleet/layout")
    end
  end
end
