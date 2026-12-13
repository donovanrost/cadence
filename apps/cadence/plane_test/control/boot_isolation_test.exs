defmodule Cadence.Control.BootIsolationTest do
  use ExUnit.Case, async: false

  alias Cadence.BootIsolation

  setup_all do
    BootIsolation.boot_dependencies!()
  end

  test "starts Control with Platform, Management and Data, without Reads" do
    BootIsolation.start_layers!([:platform, :management, :data, :control])

    BootIsolation.assert_running([:platform, :management, :data, :control])
    BootIsolation.assert_not_running([:reads])

    assert is_pid(Process.whereis(Cadence.Control.Registry))
    assert is_pid(Process.whereis(Cadence.Control.MissionSupervisor))
  end
end
