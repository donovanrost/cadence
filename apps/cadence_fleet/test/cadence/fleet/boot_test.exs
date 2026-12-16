defmodule Cadence.Fleet.BootTest do
  @moduledoc """
  The Fleet area boots with Platform and Models alone (X0 design 5.4): no other area and no plane
  app. Until E4b brings the orchestration half it runs no process of its own (no application
  callback): what it holds is the authoring of spacecraft, types, change sets and activation.
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence_mission_runtime cadence_attention cadence_data cadence_management cadence_control cadence_reads cadence cadence_web)a

  test "the Fleet app is started after Platform and Models, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    assert :cadence_platform in started
    assert :cadence_models in started
    assert :cadence_fleet in started
    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_fleet, :applications)
    assert :cadence_platform in declared
    assert :cadence_models in declared
    assert Enum.filter(@higher_apps, &(&1 in declared)) == []

    assert Application.spec(:cadence_fleet, :mod) in [nil, []]
  end

  test "the area's own registrations are its change-set participant, and no higher supervisor runs" do
    assert Application.get_env(:cadence_fleet, :activation_participants) == [
             Cadence.Fleet.ChangeSets.FleetParticipant
           ]

    NotRunning.assert_not_running([
      "Cadence.MissionRuntime.Supervisor",
      "Cadence.Control.Supervisor",
      "Cadence.Reads.Supervisor"
    ])
  end
end
