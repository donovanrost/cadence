defmodule Cadence.MissionRuntime.BootTest do
  @moduledoc """
  The Mission runtime boots with Platform alone (X0 design 5.4): no other area and no plane app.

  `mix test` in this app starts only what the app declares: `Application.started_applications/0`
  holds `:cadence_mission_runtime` with `:cadence_platform` below it and none of the apps above, and
  the runtime's own processes are up while no higher layer's supervisor is. Plug-ins add their
  processes in front (`config :cadence_mission_runtime, :runtime_plugins`); this app's tests run
  with the built-in capability families only.
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence_data cadence_management cadence_control cadence_reads cadence cadence_web)a

  test "the Mission runtime app is started after Platform, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    assert :cadence_platform in started
    assert :cadence_mission_runtime in started
    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_mission_runtime, :applications)
    assert :cadence_platform in declared
    assert Enum.filter(@higher_apps, &(&1 in declared)) == []
  end

  test "starts the Mission runtime with Platform, without any layer above it" do
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))
    assert is_pid(Process.whereis(Cadence.MissionRuntime.Supervisor))
    assert is_pid(Process.whereis(Cadence.MissionRuntime.Engine.Supervisor))

    NotRunning.assert_not_running([
      "Cadence.Control.Supervisor",
      "Cadence.Workspace.Supervisor",
      "Cadence.Workspace.Dashboards.Supervisor"
    ])

    # The tree, in start order (DEC-AD-2): the node-wide processes, then the runtime root.
    ids =
      Cadence.MissionRuntime.Supervisor
      |> Supervisor.which_children()
      |> Enum.map(&elem(&1, 0))
      |> Enum.reverse()

    assert Enum.take(ids, 3) == [
             Cadence.MissionRuntime.Engine.SemanticSnapshotNotifier,
             Cadence.MissionRuntime.ProviderAdapters.TCPSocket.ConnectionStateSupervisor,
             Cadence.MissionRuntime.Engine.Supervisor
           ]

    for name <- [
          Cadence.MissionRuntime.Engine.CapabilityRegistry,
          Cadence.MissionRuntime.Engine.Registry,
          Cadence.MissionRuntime.Engine.MissionSupervisor
        ] do
      assert is_pid(Process.whereis(name)), "#{inspect(name)} is not running"
    end
  end
end
