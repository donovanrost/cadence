defmodule CadenceWeb.Scaling.DirectorySummaryScalingTest do
  @moduledoc """
  QA-4203: the Setup directory's first page counts the craft never heard (`awaiting_first_aos`)
  in one statement, so what it reads must not grow with the craft that have been heard. Here
  every spacecraft but the first has an active alarm summary with a receipt, the part of "heard"
  that lives in the database; the first has none and is the one awaiting its first AOS.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Semantics.Observations.{FleetAlarms, LatestAlarmStateRow}
  alias CadenceWeb.ScalingWorlds

  setup_all do
    %{heard: Scaling.worlds(&heard_world/1, sizes: {12, 40})}
  end

  # One active alarm per craft but the first, and the summary the writer keeps for it.
  defp heard_world(count) do
    world = ScalingWorlds.mission(spacecraft: count)
    now = DateTime.utc_now()
    org = world.org.organization_id
    mission = world.mission.mission_id
    heard = tl(world.spacecraft)

    rows =
      for craft <- heard do
        %{
          organization_id: org,
          mission_id: mission,
          spacecraft_scope_id: craft.spacecraft_id,
          spacecraft_id: craft.spacecraft_id,
          parameter_id: "HK.temp",
          policy_id: "limits",
          evaluation_id: "ev-#{craft.spacecraft_id}",
          effective_state: "warning",
          receipt_time: now,
          state_document: %{"value" => %{}},
          inserted_at: now,
          updated_at: now
        }
      end

    Repo.insert_all(LatestAlarmStateRow, rows)
    FleetAlarms.refresh(Repo, org, mission, Enum.map(heard, & &1.spacecraft_id))
    world
  end

  test "the first page counts the craft awaiting their first AOS", ctx do
    for {world, count} <- [{ctx.heard.small, 12}, {ctx.heard.large, 40}] do
      data =
        world.conn
        |> get(world.base <> "/spacecraft?limit=5")
        |> json_response(200)
        |> Map.fetch!("data")

      assert data["summary"]["total"] == count
      assert data["summary"]["awaiting_first_aos"] == 1
    end
  end

  test "GET /spacecraft [limit=5] scales with the craft heard", ctx do
    Scaling.assert_scales(
      ctx.heard,
      [endpoint: "GET /spacecraft [limit=5]", quantity: :spacecraft],
      fn world -> get(world.conn, world.base <> "/spacecraft?limit=5") end
    )
  end
end
