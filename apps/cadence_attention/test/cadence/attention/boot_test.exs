defmodule Cadence.Attention.BootTest do
  @moduledoc """
  The Attention area boots with Platform alone (X0 design 5.4): no other area and no plane app.
  It runs no process of its own (no application callback): what it holds is the contract, the
  merge and the registry of what the areas register.
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence_mission_runtime cadence_data cadence_management cadence_control cadence_reads cadence cadence_web)a

  test "the Attention app is started after Platform, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    assert :cadence_platform in started
    assert :cadence_attention in started
    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_attention, :applications)
    assert :cadence_platform in declared
    assert Enum.filter(@higher_apps, &(&1 in declared)) == []

    assert Application.spec(:cadence_attention, :mod) == nil or
             Application.spec(:cadence_attention, :mod) == []
  end

  test "nothing is registered without the composition, and no higher supervisor runs" do
    assert Cadence.Attention.Issues.Registry.sources() == []
    assert Cadence.Attention.Issues.Registry.actors() == []
    assert Cadence.Attention.Issues.Registry.directory() == nil

    NotRunning.assert_not_running([
      "Cadence.MissionRuntime.Supervisor",
      "Cadence.Control.Supervisor",
      "Cadence.Workspace.Supervisor"
    ])
  end
end
