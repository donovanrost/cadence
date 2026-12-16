defmodule Cadence.Fleet.BootTest do
  @moduledoc """
  The Fleet area boots with Platform, the Mission runtime, Attention and Models alone (X0 design
  5.4): no other area and no plane app. Its application starts the registry every per-mission
  process registers in and the mission supervisor, and nothing else: mission recovery is the root's.
  """

  use ExUnit.Case, async: false

  alias Cadence.Fleet.Composition
  alias Cadence.Fleet.Supervisor, as: FleetSupervisor
  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence_data cadence_management cadence_control cadence_reads cadence cadence_web)a

  test "the Fleet app is started after the areas below it, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    for app <-
          ~w(cadence_platform cadence_mission_runtime cadence_attention cadence_models cadence_fleet)a do
      assert app in started
    end

    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_fleet, :applications)

    for app <- ~w(cadence_platform cadence_mission_runtime cadence_attention cadence_models)a do
      assert app in declared
    end

    assert Enum.filter(@higher_apps, &(&1 in declared)) == []
    assert {Cadence.Fleet.Application, []} = Application.spec(:cadence_fleet, :mod)
  end

  test "the Fleet application runs the registry and the mission supervisor, and no mission recovery" do
    namespace = Composition.from_application().process_namespace

    assert is_pid(Process.whereis(FleetSupervisor.name()))
    assert is_pid(Process.whereis(namespace.registry))
    assert is_pid(Process.whereis(namespace.mission_supervisor))

    children =
      FleetSupervisor.name()
      |> Supervisor.which_children()
      |> Map.new(fn {id, pid, _type, _modules} -> {id, pid} end)

    assert children[FleetSupervisor.mission_supervisor_id()] ==
             Process.whereis(namespace.mission_supervisor)

    assert children[namespace.registry] == Process.whereis(namespace.registry)

    refute Process.whereis(namespace.mission_recovery)
  end

  test "the area's own registrations are its change-set participant, and no higher supervisor runs" do
    assert Application.get_env(:cadence_fleet, :activation_participants) == [
             Cadence.Fleet.ChangeSets.FleetParticipant
           ]

    NotRunning.assert_not_running([
      "Cadence.Control.Supervisor",
      "Cadence.Workspace.Supervisor"
    ])
  end
end
