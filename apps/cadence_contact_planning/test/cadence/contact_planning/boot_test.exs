defmodule Cadence.ContactPlanning.BootTest do
  @moduledoc """
  The Contact planning area boots with Platform, the Mission runtime, Models, Fleet, Ground network
  and Contacts alone (X0 design 5.4): no area above it and no plane app. The area runs no
  processes, so the app has no application module; what it holds is its registrations.
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence_data cadence_management cadence_control cadence_reads cadence cadence_web)a

  test "the Contact planning app is started after the areas below it, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    for app <-
          ~w(cadence_platform cadence_fleet cadence_ground_network cadence_contacts cadence_contact_planning)a do
      assert app in started
    end

    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_contact_planning, :applications)

    for app <- ~w(cadence_platform cadence_fleet cadence_ground_network cadence_contacts)a do
      assert app in declared
    end

    assert Enum.filter(@higher_apps, &(&1 in declared)) == []
    assert Application.spec(:cadence_contact_planning, :mod) == []
  end

  test "the area's registrations are its grant suspension, booking listener and attention source" do
    assert Application.get_env(:cadence_fleet, :approval_tightening) ==
             Cadence.ContactPlanning.PlanningPolicies.GrantSuspension

    assert Cadence.ContactPlanning.Planner.BookingOutcomeListener in Application.get_env(
             :cadence_contacts,
             :booking_outcome_listeners
           )

    assert Cadence.ContactPlanning.PlanCoverageAttention in Application.get_env(
             :cadence_attention,
             :attention_sources
           )

    NotRunning.assert_not_running(["Cadence.Control.Supervisor", "Cadence.Workspace.Supervisor"])
  end
end
