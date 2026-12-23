defmodule CadenceWeb.Scaling.DashboardScalingTest do
  @moduledoc """
  `GET /dashboards/:id` for a dashboard of time-series widgets with the limits, events and quality
  overlays, over a relative window (so no source result is served from cache) and the persisted
  source registry a deployment runs. Scales with the fleet (4 vs 40 spacecraft) and with the
  dashboard's widgets (2 vs 8). Ports the #1058 ceiling test (P1 section 7); the 500-craft world
  and the ceiling are gone, a cliff above 40 is the time sweep's.

  Each run shows a fresh dashboard: the first show of a dashboard records what it observed of the
  mission's sources, and the cost that matters is the first show once they are recorded (the
  warm-up run records them).
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.DataConnections.DataSources
  alias CadenceWeb.ScalingWorlds

  # A running deployment resolves its sources from the persisted registry (`persisted?: true`).
  setup_all do
    previous = Application.get_env(:cadence_data_connections, :data_sources)
    Application.put_env(:cadence_data_connections, :data_sources, persisted?: true)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cadence_data_connections, :data_sources, previous),
        else: Application.delete_env(:cadence_data_connections, :data_sources)
    end)

    # The registry as a running deployment has it: the managed sources and their bindings persisted.
    DataSources.ensure_default_managed_sources!()

    %{
      fleet: Scaling.worlds(&(ScalingWorlds.mission(spacecraft: &1) |> Map.put(:widgets, 8))),
      widgets:
        Scaling.worlds(
          &(ScalingWorlds.mission(spacecraft: 4) |> Map.put(:widgets, &1)),
          sizes: {2, 8}
        )
    }
  end

  defp show(world) do
    document = ScalingWorlds.dashboard(world)
    path = "#{world.base}/dashboards/#{document.dashboard_id}?from=now-6h&to=now"
    conn = get(world.conn, path)
    assert json_response(conn, 200)
    conn
  end

  for {quantity, key} <- [spacecraft: :fleet, widgets: :widgets] do
    test "GET /dashboards/:id scales with #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(key)],
        [endpoint: "GET /dashboards/:id", quantity: unquote(quantity)],
        &show/1
      )
    end
  end
end
