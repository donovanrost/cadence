defmodule Cadence.Data.BootIsolationTest do
  use ExUnit.Case, async: false

  alias Cadence.BootIsolation

  setup_all do
    BootIsolation.boot_dependencies!()
  end

  test "starts Data with Platform, without Management, Control or Reads" do
    BootIsolation.start_layers!([:platform, :data])

    BootIsolation.assert_running([:platform, :data])
    BootIsolation.assert_not_running([:management, :control, :reads])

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
