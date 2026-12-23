defmodule CadenceWeb.Scaling.CommandFailedCountsScalingTest do
  @moduledoc """
  R144 (QA-14102): `GET /counts` and `Commands.open_counts/3` read every failed command of the
  mission, because a failed request (its verification timed out) never leaves the open set. What
  the read costs must follow the commands that need an operator now, not the failures behind them:
  rows equal at 4 and 40 failed requests. Registered as a known finding until R144 lands, so the
  gate stays green; the entry in `Scaling` is removed with the fix.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Commanding.Commands
  alias CadenceWeb.ScalingCommandWorlds

  setup_all do
    %{
      failed:
        Scaling.worlds(
          &ScalingCommandWorlds.mission(open: 4, failed: &1, attempts: 2, verifiers: 2)
        )
    }
  end

  test "the open summary scales with the failed commands", ctx do
    Scaling.assert_scales(
      ctx.failed,
      [endpoint: "Commands.open_counts", quantity: :failed, class: :constant],
      fn world ->
        org = world.org.organization_id
        mission = world.mission.mission_id

        Scaling.block(fn ->
          assert %{in_flight_count: open} = Commands.open_counts(org, mission)
          assert open == world.open_count
        end)
      end
    )
  end

  test "GET /counts scales with the failed commands", ctx do
    Scaling.assert_scales(
      ctx.failed,
      [endpoint: "GET /counts", quantity: :failed, class: :constant],
      fn world -> get(world.conn, world.base <> "/counts") end
    )
  end
end
