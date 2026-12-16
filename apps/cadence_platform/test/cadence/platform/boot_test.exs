defmodule Cadence.Platform.BootTest do
  @moduledoc """
  Platform boots alone (S0 design 2.2).

  `mix test` in this app starts only what the app declares: `Application.started_applications/0`
  holds `:cadence_platform` and none of the apps above it, and the processes Platform owns are up
  while no higher layer's supervisor is.
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence_management cadence_data cadence_control cadence_reads cadence cadence_web)a

  test "the Platform app is started, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    assert :cadence_platform in started
    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    assert Enum.filter(@higher_apps, &(&1 in Application.spec(:cadence_platform, :applications))) ==
             []
  end

  test "starts Platform alone, with no other layer" do
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))

    NotRunning.assert_not_running([
      "Cadence.MissionRuntime.Engine.Supervisor",
      "Cadence.Control.Supervisor",
      "Cadence.Workspace.Supervisor",
      "Cadence.Workspace.Dashboards.Supervisor"
    ])

    # What Platform owns: the repo, the bus, the throttle and the confirmed-pair cache.
    for name <- [
          Cadence.Platform.Repo,
          Cadence.PubSub,
          Cadence.Platform.Accounts.AttemptLimit,
          Cadence.Platform.Auth.MissionOrganizationCache
        ] do
      assert is_pid(Process.whereis(name)), "#{inspect(name)} is not running"
    end
  end
end
