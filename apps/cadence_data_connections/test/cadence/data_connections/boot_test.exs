defmodule Cadence.DataConnections.BootTest do
  @moduledoc """
  The Data connections area boots with Platform and the Mission runtime alone (X0 design 5.4): no
  other area and no plane app. Its application starts the area's supervisor, which runs the data
  source probe scheduler only when it is enabled (it is not in the test environment).
  """

  use ExUnit.Case, async: false

  alias Cadence.DataConnections.Composition
  alias Cadence.DataConnections.Supervisor, as: DataConnectionsSupervisor
  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence_data cadence_management cadence_control cadence_reads cadence cadence_web)a

  test "the Data connections app is started after the areas below it, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    for app <- ~w(cadence_platform cadence_mission_runtime cadence_data_connections)a do
      assert app in started
    end

    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_data_connections, :applications)

    for app <- ~w(cadence_platform cadence_mission_runtime)a do
      assert app in declared
    end

    assert Enum.filter(@higher_apps, &(&1 in declared)) == []

    assert {Cadence.DataConnections.Application, []} =
             Application.spec(:cadence_data_connections, :mod)
  end

  test "the application runs the area's supervisor, and the probe scheduler only when enabled" do
    assert is_pid(Process.whereis(DataConnectionsSupervisor.name()))
    assert Composition.from_application().data_source_probe_scheduler_config[:enabled?] == false

    assert DataConnectionsSupervisor.name()
           |> Supervisor.which_children()
           |> Enum.filter(fn {id, _pid, _type, _modules} ->
             id == DataConnectionsSupervisor.probe_scheduler_id()
           end) == []
  end

  test "the area's job handlers are registered, and no higher supervisor runs" do
    assert %{
             managed_questdb_provisioning: {_provisioning_module, :execute_enqueued_run},
             tsdb_backend_lifecycle: {_lifecycle_module, :execute_enqueued_run}
           } = Application.get_env(:cadence_data_connections, :job_handlers)

    NotRunning.assert_not_running([
      "Cadence.Control.Supervisor",
      "Cadence.Workspace.Supervisor"
    ])
  end
end
