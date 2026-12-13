# planes:home management
defmodule Cadence.Management.BootTest do
  @moduledoc """
  Management boots with Platform and owns no process.

  Runs with the application not started (`mix test.planes`). It starts the layers' supervisors by
  hand, in dependency order, and asserts no layer above started. After extraction the same check is
  `Application.started_applications/0` of the layer's app (S0 design 2.2).
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  setup_all do
    for app <-
          Application.spec(:cadence, :applications) --
            [:cadence, :cadence_platform, :cadence_data] do
      {:ok, _started} = Application.ensure_all_started(app)
    end

    :ok
  end

  test "starts Management with Platform, without Data, Control or Reads" do
    # Platform is its own application (AP): started here, stopped with the test.
    {:ok, _started} = Application.ensure_all_started(:cadence_platform)
    on_exit(fn -> Application.stop(:cadence_platform) end)
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))

    # Management starts nothing of its own (DEC-ORCH-25.5): the throttle and the cache are Platform's.
    NotRunning.assert_not_running([
      "Cadence.Data.Runtime.Supervisor",
      "Cadence.Control.Supervisor",
      "Cadence.Reads.Supervisor",
      "Cadence.Reads.Dashboards.Supervisor"
    ])
  end
end
