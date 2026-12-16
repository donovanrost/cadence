defmodule Cadence.Control.BootTest do
  @moduledoc """
  Control boots with Platform, Management and Data, without Reads (S0 design 2.2).

  `mix test` in this app starts only what the app declares: `Application.started_applications/0`
  holds `:cadence_control` with `:cadence_platform`, `:cadence_management` and `:cadence_data`
  below it and none of the apps above, and the processes Control owns are up while no higher
  layer's supervisor is.
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence_reads cadence cadence_web)a

  test "the Control app is started after Platform, Management and Data, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    for app <- ~w(cadence_platform cadence_management cadence_data cadence_control)a,
        do: assert(app in started)

    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_control, :applications)
    for app <- ~w(cadence_platform cadence_management cadence_data)a, do: assert(app in declared)
    assert Enum.filter(@higher_apps, &(&1 in declared)) == []
  end

  test "starts Control with Platform, Management and Data, without Reads" do
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))
    assert is_pid(Process.whereis(Cadence.MissionRuntime.Engine.Supervisor))
    assert is_pid(Process.whereis(Cadence.Control.ApplicationSupervisor))
    assert is_pid(Process.whereis(Cadence.Control.Supervisor))

    NotRunning.assert_not_running([
      "Cadence.Workspace.Supervisor",
      "Cadence.Workspace.Dashboards.Supervisor"
    ])

    assert is_pid(Process.whereis(Cadence.Control.Registry))
    assert is_pid(Process.whereis(Cadence.Control.MissionSupervisor))

    # Control's root is the first child of the application's supervisor, in start order.
    ids =
      Cadence.Control.ApplicationSupervisor
      |> Supervisor.which_children()
      |> Enum.map(&elem(&1, 0))
      |> Enum.reverse()

    assert hd(ids) == Cadence.Control.Supervisor
  end
end
