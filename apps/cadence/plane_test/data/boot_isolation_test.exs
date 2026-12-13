defmodule Cadence.Data.Runtime.BootIsolationTest do
  use ExUnit.Case, async: false

  test "starts the data plane without management or control services" do
    assert_unstarted(Cadence.Management.Supervisor)
    assert_unstarted(Cadence.Control.Supervisor)
    assert_unstarted(Cadence.Reads.Supervisor)
    assert_unstarted(Cadence.Platform.Repo)

    supervisor = start_supervised!(Cadence.Data.Runtime.Supervisor)

    assert Process.whereis(Cadence.Data.Runtime.Supervisor) == supervisor
    assert is_pid(Process.whereis(Cadence.Data.Runtime.CapabilityRegistry))
    assert is_pid(Process.whereis(Cadence.Data.Runtime.Registry))
    assert is_pid(Process.whereis(Cadence.Data.Runtime.MissionSupervisor))
    assert is_pid(Process.whereis(Cadence.Data.Telemetry.RuntimeHealth))
    assert_unstarted(Cadence.Management.Supervisor)
    assert_unstarted(Cadence.Control.Supervisor)
    assert_unstarted(Cadence.Platform.Repo)
  end

  defp assert_unstarted(name), do: assert(Process.whereis(name) == nil)
end
