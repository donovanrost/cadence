defmodule Cadence.Workspace.Dashboards.EngineWatermarkScansTest do
  @moduledoc """
  QA-2308: a dashboard load reads each point's watermark once per source request. The cache lookup
  reads it (the facts), and a miss resolves the same request with the facts it just read instead of
  scanning the store again.
  """
  use Cadence.UnitCase, async: false

  import Cadence.Workspace.Dashboards.EngineFixtures

  alias Cadence.TestSupport.TelemetryStub
  alias Cadence.Workspace.DashboardDefinitions.Contracts.Document
  alias Cadence.Workspace.Dashboards.{Engine, RuntimeCache}

  defp resolve(cache, parent) do
    document =
      "value_tile_latest.v1.json"
      |> load_fixture_map!()
      |> put_in(["placements", Access.at(0), "content", "widget_def", "binding", "overlays"], [])
      |> Document.from_map()

    latest_fun = fn _org, mission_id, point_id, _opts ->
      send(parent, {:latest, point_id})
      telemetry_sample(mission_id, point_id)
    end

    watermark_fun = fn _org, _mission_id, point_id, _opts ->
      send(parent, {:watermark, point_id})
      best_effort_watermark(~U[2026-06-17 12:00:01Z])
    end

    Engine.resolve(resolve_request(document),
      runtime_cache: cache,
      source_result_cache?: true,
      freshness_now: ~U[2026-06-17 12:00:02Z],
      source_opts: %{
        telemetry: TelemetryStub.source_opts(latest_fun: latest_fun, watermark_fun: watermark_fun)
      }
    )
  end

  defp scans(acc \\ 0) do
    receive do
      {:watermark, _point_id} -> scans(acc + 1)
    after
      20 -> acc
    end
  end

  test "a cache miss scans each point's watermark once, a hit once" do
    cache = start_supervised!({RuntimeCache, name: nil})

    assert source_cache_statuses(resolve(cache, self())) == [:miss]
    assert_receive {:latest, _point_id}
    assert scans() == 1

    assert source_cache_statuses(resolve(cache, self())) == [:hit]
    assert scans() == 1
  end
end
