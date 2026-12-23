defmodule CadenceWeb.Scaling.HistoryDaysTest do
  @moduledoc """
  The second scaling quantity, the mission's age in days (P1 section 5), comes from the shared
  history recipe (`Cadence.History.World`, H1): a world with `days: n` holds n days of command
  history at a fixed fleet, inserted by the same recipe the aged mission loads by COPY. This pins that
  the rows the recipe emits are rows the product reads (the command pipeline summary decodes them),
  and that a longer history means more of them.

  Sync: shared sandbox, as every scaling module (`CadenceWeb.ScalingCase`).
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Commanding.Commands
  alias Cadence.Commanding.Queue
  alias CadenceWeb.ScalingWorlds

  setup_all do
    %{days: Scaling.worlds(&ScalingWorlds.mission(spacecraft: 4, days: &1), sizes: {2, 6})}
  end

  test "the recipe's command history decodes and grows with the days", %{days: days} do
    total = fn world ->
      org = world.org.organization_id
      mission = world.mission.mission_id
      ids = org |> Queue.list_command_requests(mission) |> Enum.map(& &1.command_request_id)

      org
      |> Commands.snapshot_of(mission, ids)
      |> Map.fetch!(:summary)
      |> Map.fetch!(:total_count)
    end

    assert total.(days.small) > 0
    assert total.(days.large) > total.(days.small)
  end
end
