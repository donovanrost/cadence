defmodule Cadence.Data.BootTest do
  @moduledoc """
  Data boots with Platform and the Mission runtime, without Management, Control or Reads (S0 design
  2.2, X0 design 5.4).

  `mix test` in this app starts only what the app declares: `Application.started_applications/0`
  holds `:cadence_data` with `:cadence_platform` and `:cadence_mission_runtime` below it and none of
  the apps above, and the processes Data's plug-ins run under the Mission runtime's supervisor are up
  while no higher layer's supervisor is.
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence_management cadence_control cadence_reads cadence cadence_web)a

  test "the Data app is started after Platform, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    assert :cadence_platform in started
    assert :cadence_mission_runtime in started
    assert :cadence_data in started
    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_data, :applications)
    assert :cadence_platform in declared
    assert :cadence_mission_runtime in declared
    assert Enum.filter(@higher_apps, &(&1 in declared)) == []
  end

  test "starts Data with Platform, without Management, Control or Reads" do
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))
    assert is_pid(Process.whereis(Cadence.MissionRuntime.Supervisor))
    assert is_pid(Process.whereis(Cadence.MissionRuntime.Engine.Supervisor))

    NotRunning.assert_not_running([
      "Cadence.Control.Supervisor",
      "Cadence.Reads.Supervisor",
      "Cadence.Reads.Dashboards.Supervisor"
    ])

    # The runtime's tree, in start order (DEC-AD-2): the plug-ins' node-wide processes, then the runtime root.
    ids =
      Cadence.MissionRuntime.Supervisor
      |> Supervisor.which_children()
      |> Enum.map(&elem(&1, 0))
      |> Enum.reverse()

    assert Enum.take(ids, 4) == [
             Cadence.DataConnections.SourceWatermarks.WatermarkCoalescer,
             Cadence.MissionRuntime.Engine.SemanticSnapshotNotifier,
             Cadence.MissionRuntime.ProviderAdapters.TCPSocket.ConnectionStateSupervisor,
             Cadence.MissionRuntime.Engine.Supervisor
           ]

    for name <- [
          Cadence.DataConnections.SourceWatermarks.WatermarkCoalescer,
          Cadence.MissionRuntime.Engine.CapabilityRegistry,
          Cadence.MissionRuntime.Engine.Registry,
          Cadence.MissionRuntime.Engine.MissionSupervisor,
          Cadence.Telemetry.Storage.RuntimeHealth,
          Cadence.Telemetry.Storage.FactConsumer
        ] do
      assert is_pid(Process.whereis(name)), "#{inspect(name)} is not running"
    end
  end
end
