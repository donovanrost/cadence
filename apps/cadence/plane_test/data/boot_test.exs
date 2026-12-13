defmodule Cadence.Data.BootTest do
  @moduledoc """
  Data boots with Platform, without Management, Control or Reads.

  Runs with the application not started (`mix test.planes`). It starts the layers' supervisors by
  hand, in dependency order, and asserts no layer above started. After extraction the same check is
  `Application.started_applications/0` of the layer's app (S0 design 2.2).
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  setup_all do
    for app <- Application.spec(:cadence, :applications) -- [:cadence, :cadence_platform] do
      {:ok, _started} = Application.ensure_all_started(app)
    end

    :ok
  end

  test "starts Data with Platform, without Management, Control or Reads" do
    # Platform is its own application (AP): started here, stopped with the test.
    {:ok, _started} = Application.ensure_all_started(:cadence_platform)
    on_exit(fn -> Application.stop(:cadence_platform) end)
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))
    start_supervised!(Cadence.Data.Runtime.Supervisor)
    assert is_pid(Process.whereis(Cadence.Data.Runtime.Supervisor))
    NotRunning.assert_not_running(["Cadence.Control.Supervisor", "Cadence.Reads.Supervisor", "Cadence.Reads.Dashboards.Supervisor"])

    for name <- [
          Cadence.Data.Runtime.CapabilityRegistry,
          Cadence.Data.Runtime.Registry,
          Cadence.Data.Runtime.MissionSupervisor,
          Cadence.Data.Telemetry.RuntimeHealth,
          Cadence.Data.Telemetry.FactConsumer
        ] do
      assert is_pid(Process.whereis(name)), "#{inspect(name)} is not running"
    end
  end
end
