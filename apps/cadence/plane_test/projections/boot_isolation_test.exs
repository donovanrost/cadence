defmodule Cadence.Projections.BootIsolationTest do
  use ExUnit.Case, async: false

  test "starts projections without authoritative plane services" do
    assert_unstarted(Cadence.Management.Supervisor)
    assert_unstarted(Cadence.Control.Supervisor)
    assert_unstarted(Cadence.Data.Runtime.Supervisor)
    assert_unstarted(Cadence.Platform.Repo)

    supervisor = start_supervised!(Cadence.Reads.Supervisor)

    assert Process.whereis(Cadence.Reads.Supervisor) == supervisor
    assert Process.whereis(Cadence.Data.Telemetry.RuntimeHealth) == nil
    assert is_pid(Process.whereis(Cadence.Reads.Dashboards.RuntimeCache))
    assert_unstarted(Cadence.Management.Supervisor)
    assert_unstarted(Cadence.Control.Supervisor)
    assert_unstarted(Cadence.Data.Runtime.Supervisor)
  end

  defp assert_unstarted(name), do: assert(Process.whereis(name) == nil)
end
