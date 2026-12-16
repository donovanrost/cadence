defmodule Cadence.Reads.BootTest do
  @moduledoc """
  What is left of Reads starts nothing (E11b): the Workspace app owns the projection and dashboard
  supervisors Reads used to start, so Reads boots on top of it with no application of its own, until
  E12 deletes the app.
  """

  use ExUnit.Case, async: false

  @higher_apps ~w(cadence cadence_web)a

  test "the Reads app has no application, and no app above it is started" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    for app <- ~w(cadence_platform cadence_control cadence_workspace)a, do: assert(app in started)
    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    assert Application.spec(:cadence_reads, :mod) in [nil, []]
    assert :cadence_workspace in Application.spec(:cadence_reads, :applications)
  end

  test "the processes it used to start are the Workspace application's" do
    assert is_pid(Process.whereis(Cadence.Workspace.ApplicationSupervisor))
    assert is_pid(Process.whereis(Cadence.Workspace.Supervisor))
    assert is_pid(Process.whereis(Cadence.Workspace.Dashboards.Supervisor))
    assert Process.whereis(Cadence.Reads.ApplicationSupervisor) == nil
  end
end
