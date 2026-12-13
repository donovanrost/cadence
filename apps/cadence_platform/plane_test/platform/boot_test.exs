defmodule Cadence.Platform.BootTest do
  @moduledoc """
  Platform boots alone.

  Runs with the application not started (`mix test.planes`). It starts the layers' supervisors by
  hand, in dependency order, and asserts no layer above started. After extraction the same check is
  `Application.started_applications/0` of the layer's app (S0 design 2.2).
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  setup_all do
    for app <- Application.spec(:cadence, :applications) -- [:cadence] do
      {:ok, _started} = Application.ensure_all_started(app)
    end

    :ok
  end

  test "starts Platform alone, with no other layer" do
    start_supervised!(Cadence.Platform.Supervisor)
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))
    NotRunning.assert_not_running(["Cadence.Data.Runtime.Supervisor", "Cadence.Control.Supervisor", "Cadence.Reads.Supervisor", "Cadence.Reads.Dashboards.Supervisor"])

    # What Platform owns: the repo, the bus, the throttle and the confirmed-pair cache.
    for name <- [
          Cadence.Platform.Repo,
          Cadence.PubSub,
          Cadence.Platform.Accounts.AttemptLimit,
          Cadence.Platform.Auth.MissionOrganizationCache
        ] do
      assert is_pid(Process.whereis(name)), "#{inspect(name)} is not running"
    end
  end
end
