# planes:home reads
# Pinned: it restarts Control's and Workspace's supervisors in one run, so it needs both apps
# (E12 homes it in the root integration tests).
defmodule Cadence.Platform.Architecture.PlaneSupervisionTest do
  use Cadence.UnitCase, async: false

  # Every layer is its own application (Cadence.Platform.Application, Cadence.MissionRuntime.Application,
  # Cadence.Control.Application, Cadence.Workspace.Application), so no layer's supervisor is a child of
  # another's. Data's runtime root is a child of Data's own supervisor, Control's root of the
  # Control application's, Workspace's two supervisors of the Workspace application's.
  @root_supervisors [
    Cadence.Workspace.Supervisor,
    Cadence.Workspace.Dashboards.Supervisor
  ]

  setup do
    on_exit(fn ->
      Enum.each(
        @root_supervisors,
        &ensure_child_started!(Cadence.Workspace.ApplicationSupervisor, &1)
      )

      ensure_child_started!(Cadence.Control.ApplicationSupervisor, Cadence.Control.Supervisor)

      ensure_child_started!(
        Cadence.MissionRuntime.Supervisor,
        Cadence.MissionRuntime.Engine.Supervisor
      )
    end)

    :ok
  end

  test "root supervision exposes the ADR-015 plane restart domains" do
    child_ids =
      Cadence.Workspace.ApplicationSupervisor
      |> Supervisor.which_children()
      |> Enum.map(fn {id, _pid, _type, _modules} -> id end)

    data_child_ids =
      Cadence.MissionRuntime.Supervisor
      |> Supervisor.which_children()
      |> Enum.map(fn {id, _pid, _type, _modules} -> id end)

    control_child_ids =
      Cadence.Control.ApplicationSupervisor
      |> Supervisor.which_children()
      |> Enum.map(fn {id, _pid, _type, _modules} -> id end)

    assert Enum.all?(@root_supervisors, &(&1 in child_ids))
    assert Cadence.MissionRuntime.Engine.Supervisor in data_child_ids
    assert Cadence.Control.Supervisor in control_child_ids
    refute Cadence.Control.Supervisor in child_ids
    refute Cadence.Platform.Supervisor in child_ids
    refute Cadence.MissionRuntime.Supervisor in child_ids
    refute Cadence.MissionRuntime.Engine.Supervisor in child_ids
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))
    assert is_pid(Process.whereis(Cadence.MissionRuntime.Supervisor))
  end

  test "control and data supervisors restart independently" do
    runtime_pid = Process.whereis(Cadence.MissionRuntime.Engine.Supervisor)
    control_pid = Process.whereis(Cadence.Control.Supervisor)
    platform_pid = Process.whereis(Cadence.Platform.Supervisor)
    projections_pid = Process.whereis(Cadence.Workspace.Supervisor)

    assert is_pid(runtime_pid)
    assert is_pid(control_pid)

    assert :ok =
             Supervisor.terminate_child(
               Cadence.Control.ApplicationSupervisor,
               Cadence.Control.Supervisor
             )

    assert Process.whereis(Cadence.Control.Supervisor) == nil
    assert Process.whereis(Cadence.MissionRuntime.Engine.Supervisor) == runtime_pid
    assert Process.whereis(Cadence.Platform.Supervisor) == platform_pid
    assert Process.whereis(Cadence.Workspace.Supervisor) == projections_pid

    restarted_control_pid =
      restart_child!(Cadence.Control.ApplicationSupervisor, Cadence.Control.Supervisor)

    assert restarted_control_pid != control_pid

    assert :ok =
             Supervisor.terminate_child(
               Cadence.MissionRuntime.Supervisor,
               Cadence.MissionRuntime.Engine.Supervisor
             )

    assert Process.whereis(Cadence.MissionRuntime.Engine.Supervisor) == nil
    assert Process.whereis(Cadence.Control.Supervisor) == restarted_control_pid
    assert Process.whereis(Cadence.Platform.Supervisor) == platform_pid
    assert Process.whereis(Cadence.Workspace.Supervisor) == projections_pid

    restarted_runtime_pid =
      restart_child!(Cadence.MissionRuntime.Supervisor, Cadence.MissionRuntime.Engine.Supervisor)

    assert restarted_runtime_pid != runtime_pid
  end

  defp ensure_child_started!(parent, child_id) do
    if is_nil(Process.whereis(child_id)) do
      restart_child!(parent, child_id)
    end

    :ok
  end

  defp restart_child!(parent, child_id) do
    case Supervisor.restart_child(parent, child_id) do
      {:ok, pid} -> pid
      {:ok, pid, _info} -> pid
      {:error, :running} -> Process.whereis(child_id)
    end
  end
end
