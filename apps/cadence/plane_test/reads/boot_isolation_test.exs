defmodule Cadence.Reads.BootIsolationTest do
  use ExUnit.Case, async: false

  alias Cadence.BootIsolation

  setup_all do
    BootIsolation.boot_dependencies!()
  end

  test "starts Reads with every layer below it, and owns no plane's process" do
    BootIsolation.start_layers!(BootIsolation.layers())

    BootIsolation.assert_running(BootIsolation.layers())

    reads_children = BootIsolation.child_ids(Cadence.Reads.Supervisor)

    for plane_process <- [
          Cadence.Data.Telemetry.RuntimeHealth,
          Cadence.Data.Telemetry.FactConsumer,
          Cadence.Reads.Dashboards.RuntimeCache,
          Cadence.Reads.Dashboards.SourceCircuitBreaker
        ] do
      refute plane_process in reads_children
    end

    # The dashboards' cache and breaker are the sibling supervisor's (DEC-ORCH-11).
    assert is_pid(Process.whereis(Cadence.Reads.Dashboards.RuntimeCache))
  end
end
