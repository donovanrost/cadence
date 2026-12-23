defmodule Cadence.Telemetry.BootTest do
  @moduledoc """
  The Telemetry area boots with Platform, the Mission runtime, Models, Fleet, Data connections and
  Attention alone (X0 design 5.4): no area above it and no plane app. Its application starts the two
  read caches under a supervisor of its own; the area's other processes (the telemetry store's
  consumers, the semantics runtime) are its runtime plug-ins' children under the Mission runtime's
  supervisor.
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence cadence_web)a

  test "the Telemetry app is started after the areas below it, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    for app <-
          ~w(cadence_platform cadence_mission_runtime cadence_models cadence_fleet cadence_data_connections cadence_telemetry)a do
      assert app in started
    end

    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_telemetry, :applications)

    for app <- ~w(cadence_platform cadence_mission_runtime cadence_models cadence_fleet)a do
      assert app in declared
    end

    assert Enum.filter(@higher_apps, &(&1 in declared)) == []
    assert {Cadence.Telemetry.Application, []} = Application.spec(:cadence_telemetry, :mod)
  end

  test "the application starts the receipt cache, the packet points and the point parameters, in that order" do
    ids =
      Cadence.Telemetry.ApplicationSupervisor
      |> Supervisor.which_children()
      |> Enum.map(&elem(&1, 0))
      |> Enum.reverse()

    assert ids == [
             Cadence.Telemetry.DurableReceiptCache,
             Cadence.Telemetry.PacketPoints,
             Cadence.Telemetry.PointParameters
           ]
  end

  test "the area's plug-in processes run under the Mission runtime, and no higher supervisor runs" do
    for name <- [
          Cadence.Telemetry.Storage.Runtime.Health,
          Cadence.Telemetry.Storage.FactConsumer
        ] do
      assert is_pid(Process.whereis(name)), "#{inspect(name)} is not running"
    end

    NotRunning.assert_not_running([
      "Cadence.Workspace.Supervisor",
      "Cadence.Workspace.Dashboards.Supervisor"
    ])
  end

  test "the area's registrations are its job handlers and the Fleet ports it implements" do
    assert %{replay_telemetry_scope: {Cadence.Telemetry.ReplayRuns, :execute_enqueued_run}} =
             Application.get_env(:cadence_telemetry, :job_handlers)

    assert Application.get_env(:cadence_fleet, :application_definitions) ==
             [Cadence.Telemetry.TelemetryDecom]

    assert Application.get_env(:cadence_fleet, :application_input_sources) ==
             [Cadence.Telemetry.PacketBindingInputs]

    assert Application.get_env(:cadence_data_connections, :questdb_schema) ==
             Cadence.Telemetry.Probes.QuestDBSchema
  end
end
