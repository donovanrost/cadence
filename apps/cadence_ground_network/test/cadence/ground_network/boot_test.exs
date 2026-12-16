defmodule Cadence.GroundNetwork.BootTest do
  @moduledoc """
  The Ground network area boots with Platform, the Mission runtime, Models and Fleet alone (X0
  design 5.4): no area above it and no plane app. Until E6b brings the orchestration half it runs
  no process of its own (no application callback): what it holds is the authoring of ground
  stations, providers and their accounts, credentials and grants, comms and link profiles.
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence_data cadence_management cadence_control cadence_reads cadence cadence_web)a

  test "the Ground network app is started after the areas below it, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    for app <- ~w(cadence_platform cadence_models cadence_fleet cadence_ground_network)a do
      assert app in started
    end

    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_ground_network, :applications)

    for app <- ~w(cadence_platform cadence_models cadence_fleet)a do
      assert app in declared
    end

    assert Enum.filter(@higher_apps, &(&1 in declared)) == []

    assert Application.spec(:cadence_ground_network, :mod) in [nil, []]
  end

  test "the area's own registrations are its change-set participant, and no higher supervisor runs" do
    assert Cadence.GroundNetwork.Comms.ActivationParticipant in Application.get_env(
             :cadence_fleet,
             :activation_participants
           )

    NotRunning.assert_not_running([
      "Cadence.Control.Supervisor",
      "Cadence.Reads.Supervisor"
    ])
  end
end
