# planes:home root
# Drives several areas under the root's composed test configuration: an integration test (DEC-ORCH-29).
defmodule Cadence.Platform.Architecture.PlaneSupervisionTest do
  use Cadence.UnitCase, async: false

  # Every area is its own application (Cadence.Platform.Application, Cadence.MissionRuntime.Application,
  # Cadence.Workspace.Application, ...), so no area's supervisor is a child of another's. The runtime
  # root is a child of the Mission runtime's own supervisor, Workspace's two supervisors of the
  # Workspace application's.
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

    assert Enum.all?(@root_supervisors, &(&1 in child_ids))
    assert Cadence.MissionRuntime.Engine.Supervisor in data_child_ids
    refute Cadence.Fleet.Supervisor in child_ids
    refute Cadence.Platform.Supervisor in child_ids
    refute Cadence.MissionRuntime.Supervisor in child_ids
    refute Cadence.MissionRuntime.Engine.Supervisor in child_ids
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))
    assert is_pid(Process.whereis(Cadence.MissionRuntime.Supervisor))
  end

  test "runtime and mission runtime supervisors restart independently" do
    runtime_pid = Process.whereis(Cadence.MissionRuntime.Engine.Supervisor)
    fleet_pid = Process.whereis(Cadence.Fleet.Supervisor)
    platform_pid = Process.whereis(Cadence.Platform.Supervisor)
    projections_pid = Process.whereis(Cadence.Workspace.Supervisor)

    assert is_pid(runtime_pid)
    assert is_pid(fleet_pid)

    assert :ok =
             Supervisor.terminate_child(
               Cadence.MissionRuntime.Supervisor,
               Cadence.MissionRuntime.Engine.Supervisor
             )

    assert Process.whereis(Cadence.MissionRuntime.Engine.Supervisor) == nil
    assert Process.whereis(Cadence.Fleet.Supervisor) == fleet_pid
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
