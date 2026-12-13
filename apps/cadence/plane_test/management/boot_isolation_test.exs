defmodule Cadence.Management.BootIsolationTest do
  use ExUnit.Case, async: false

  alias Cadence.BootIsolation

  setup_all do
    BootIsolation.boot_dependencies!()
  end

  test "starts Management with Platform, without Data, Control or Reads" do
    BootIsolation.start_layers!([:platform, :management])

    BootIsolation.assert_running([:platform, :management])
    BootIsolation.assert_not_running([:data, :control, :reads])

    # Management starts nothing of its own: the throttle and the cache are Platform's.
    assert BootIsolation.supervisors(:management) == []
  end
end
