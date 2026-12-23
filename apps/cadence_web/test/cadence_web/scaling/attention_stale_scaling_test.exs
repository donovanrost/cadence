defmodule CadenceWeb.Scaling.AttentionStaleScalingTest do
  @moduledoc """
  `GET /action-queue` in a fleet whose spacecraft went quiet (QA-6101): the stale ones are grouped
  by plane, counted and paged in SQL, so what the queue reads must not grow with the number of
  stale spacecraft (every one of them but the first is stale here, in one of two planes).

  The node's current-value store runs in memory for this module (`CurrentValueStore.ETS`), so a
  spacecraft can be heard long ago without the packet behind its value. Sync: the worlds are built
  once in a shared sandbox (`CadenceWeb.ScalingCase`), and the store is configured for the node.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Telemetry.Storage.CurrentValueStore
  alias Cadence.Telemetry.Storage.CurrentValueStore.ETS
  alias CadenceWeb.ScalingWorlds

  setup_all do
    saved = Application.get_env(:cadence_telemetry, :telemetry_current_value_store)
    Application.put_env(:cadence_telemetry, :telemetry_current_value_store, module: ETS)

    ExUnit.Callbacks.on_exit(fn ->
      Application.put_env(:cadence_telemetry, :telemetry_current_value_store, saved)
    end)

    start_supervised!(CurrentValueStore.child_spec(CurrentValueStore.policy(module: ETS)))

    # Each plane holds more than `Issue.member_page_size/0` (10) stale spacecraft at N1: an issue
    # names a page of craft, so a smaller fleet would still be growing into it.
    %{
      stale:
        Scaling.worlds(&ScalingWorlds.mission(spacecraft: &1, read_models: true, stale: true),
          sizes: {30, 60}
        )
    }
  end

  test "the queue names the stale spacecraft by plane, as counts and pages", ctx do
    world = ctx.stale.large

    items =
      world.conn
      |> get(world.base <> "/action-queue")
      |> json_response(200)
      |> get_in(["data", "items"])
      |> Enum.filter(&(&1["kind"] == "stale"))
      |> Map.new(&{&1["id"], &1["member_count"]})

    # 60 spacecraft: the first (seeded) has no plane; the rest are spread over planes 1 and 2.
    assert items |> Map.values() |> Enum.sum() == 60
    assert Enum.sort(Map.keys(items)) == ["stale:plane:1", "stale:plane:2", "stale:plane:none"]
  end

  test "GET /action-queue scales with stale spacecraft", ctx do
    Scaling.assert_scales(
      ctx.stale,
      [endpoint: "GET /action-queue [stale]", quantity: :spacecraft],
      fn world -> get(world.conn, world.base <> "/action-queue") end
    )
  end
end
