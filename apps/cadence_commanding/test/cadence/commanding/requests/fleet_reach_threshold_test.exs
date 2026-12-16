defmodule Cadence.Commanding.Requests.FleetReachThresholdTest do
  use ExUnit.Case, async: false

  alias Cadence.Commanding.Requests

  test "the default threshold is 10 (DECISIONS #31)" do
    assert Requests.fleet_reach_threshold() == 10
  end

  test "the configured threshold wins" do
    previous = Application.fetch_env(:cadence_commanding, :command_group_fleet_reach_threshold)
    Application.put_env(:cadence_commanding, :command_group_fleet_reach_threshold, 25)

    on_exit(fn ->
      case previous do
        {:ok, value} ->
          Application.put_env(:cadence_commanding, :command_group_fleet_reach_threshold, value)

        :error ->
          Application.delete_env(:cadence_commanding, :command_group_fleet_reach_threshold)
      end
    end)

    assert Requests.fleet_reach_threshold() == 25
  end
end
