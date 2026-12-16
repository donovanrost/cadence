defmodule Cadence.Reads.BootTest do
  @moduledoc """
  Reads boots with every layer below it and owns no plane process (S0 design 2.2).

  `mix test` in this app starts only what the app declares: `Application.started_applications/0`
  holds `:cadence_reads` with `:cadence_platform`, `:cadence_management`, `:cadence_data` and
  `:cadence_control` below it and none of the apps above, and the processes Reads owns are up while
  none of a plane's own processes is in Reads' supervisors.
  """

  use ExUnit.Case, async: false

  @higher_apps ~w(cadence cadence_web)a

  test "the Reads app is started after every layer below it, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    for app <- ~w(cadence_platform cadence_management cadence_data cadence_control cadence_reads)a,
        do: assert(app in started)

    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_reads, :applications)

    for app <- ~w(cadence_platform cadence_management cadence_data cadence_control)a,
        do: assert(app in declared)

    assert Enum.filter(@higher_apps, &(&1 in declared)) == []
  end

  test "starts Reads with every layer below it, and owns no plane's process" do
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))
    assert is_pid(Process.whereis(Cadence.MissionRuntime.Engine.Supervisor))
    assert is_pid(Process.whereis(Cadence.Control.Supervisor))
    assert is_pid(Process.whereis(Cadence.Reads.ApplicationSupervisor))
    assert is_pid(Process.whereis(Cadence.Workspace.Supervisor))
    assert is_pid(Process.whereis(Cadence.Workspace.Dashboards.Supervisor))

    reads_children =
      Cadence.Workspace.Supervisor |> Supervisor.which_children() |> Enum.map(&elem(&1, 0))

    for plane_process <- [
          Cadence.Telemetry.Storage.RuntimeHealth,
          Cadence.Telemetry.Storage.FactConsumer,
          Cadence.Workspace.Dashboards.RuntimeCache,
          Cadence.Workspace.Dashboards.SourceCircuitBreaker
        ] do
      refute plane_process in reads_children
    end

    # The dashboards' cache and breaker are the sibling supervisor's (DEC-ORCH-11).
    assert is_pid(Process.whereis(Cadence.Workspace.Dashboards.RuntimeCache))

    # The two supervisors, in the order the root used to start them (DEC-AR-1); the caches the
    # screens read are the Telemetry area's (Cadence.Telemetry.Application) and the Models area's.
    ids =
      Cadence.Reads.ApplicationSupervisor
      |> Supervisor.which_children()
      |> Enum.map(&elem(&1, 0))
      |> Enum.reverse()

    # The per-revision plan cache is the Models area's (Cadence.Models.Application).
    assert is_pid(Process.whereis(Cadence.Models.RevisionPlans))

    assert ids == [Cadence.Workspace.Supervisor, Cadence.Workspace.Dashboards.Supervisor]

    assert is_pid(Process.whereis(Cadence.Telemetry.DurableReceiptCache))
    assert is_pid(Process.whereis(Cadence.Telemetry.PointParameters))
  end
end
