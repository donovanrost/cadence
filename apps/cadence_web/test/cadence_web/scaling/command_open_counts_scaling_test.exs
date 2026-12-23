defmodule CadenceWeb.Scaling.CommandOpenCountsScalingTest do
  @moduledoc """
  R62: `GET /counts`, `GET /fleet`'s command tile and the fleet push count the open commands
  (`Commands.open_counts/3`). What that read costs follows the open requests and nothing behind
  them: not the settled requests, not the release attempts or verifier instances of an open request.
  Statements are equal and rows independent of the history; with more open requests the statements
  stay equal (the rows follow them, which is the `:output` class).
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Commanding.Commands
  alias CadenceWeb.ScalingCommandWorlds

  setup_all do
    %{
      settled:
        Scaling.worlds(
          &ScalingCommandWorlds.mission(open: 4, settled: &1, attempts: 2, verifiers: 2)
        ),
      attempts:
        Scaling.worlds(&ScalingCommandWorlds.mission(open: 4, attempts: &1, verifiers: 2)),
      verifiers:
        Scaling.worlds(&ScalingCommandWorlds.mission(open: 4, attempts: 2, verifiers: &1)),
      open:
        Scaling.worlds(&ScalingCommandWorlds.mission(open: &1, attempts: 2, verifiers: 2),
          sizes: {4, 40}
        )
    }
  end

  for {quantity, class} <- [
        settled: :constant,
        attempts: :constant,
        verifiers: :constant,
        open: :output
      ] do
    test "the open summary scales with the #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "Commands.open_counts", quantity: unquote(quantity), class: unquote(class)],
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

    test "GET /counts scales with the #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "GET /counts", quantity: unquote(quantity), class: unquote(class)],
        fn world -> get(world.conn, world.base <> "/counts") end
      )
    end
  end
end
