defmodule Cadence.Control.BootTest do
  @moduledoc """
  Control boots with Platform, Management and Data, without Reads.

  Runs with the application not started (`mix test.planes`). It starts the layers' supervisors by
  hand, in dependency order, and asserts no layer above started. After extraction the same check is
  `Application.started_applications/0` of the layer's app (S0 design 2.2).
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  setup_all do
    for app <-
          Application.spec(:cadence, :applications) --
            [:cadence, :cadence_platform, :cadence_data, :cadence_management] do
      {:ok, _started} = Application.ensure_all_started(app)
    end

    :ok
  end

  test "starts Control with Platform, Management and Data, without Reads" do
    # Platform is its own application (AP): started here, stopped with the test.
    {:ok, _started} = Application.ensure_all_started(:cadence_platform)
    on_exit(fn -> Application.stop(:cadence_platform) end)
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))
    # Data is its own application (AD): started here, stopped with the test, before Platform.
    {:ok, _started} = Application.ensure_all_started(:cadence_data)
    on_exit(fn -> Application.stop(:cadence_data) end)
    assert is_pid(Process.whereis(Cadence.Data.Runtime.Supervisor))
    start_supervised!(Cadence.Control.Supervisor)
    assert is_pid(Process.whereis(Cadence.Control.Supervisor))

    NotRunning.assert_not_running([
      "Cadence.Reads.Supervisor",
      "Cadence.Reads.Dashboards.Supervisor"
    ])

    assert is_pid(Process.whereis(Cadence.Control.Registry))
    assert is_pid(Process.whereis(Cadence.Control.MissionSupervisor))
  end
end
