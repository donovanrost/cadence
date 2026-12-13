defmodule Cadence.Platform.BootIsolationTest do
  use ExUnit.Case, async: false

  alias Cadence.BootIsolation

  setup_all do
    BootIsolation.boot_dependencies!()
  end

  test "starts Platform alone, with no other layer" do
    BootIsolation.start_layers!([:platform])

    BootIsolation.assert_running([:platform])
    BootIsolation.assert_not_running([:management, :data, :control, :reads])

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
