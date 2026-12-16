defmodule Cadence.Commanding.BootTest do
  @moduledoc """
  The Commanding area boots with Platform, the Mission runtime, Models, Fleet, Ground network,
  Contacts, Telemetry and Attention alone (X0 design 5.4): no app above it and no plane app. Its
  application starts the area's supervisor under a supervisor of its own; in the test environment
  the command dispatcher and the verifier scheduler are disabled, so the area's processes are the
  two fact consumers that feed command verification.
  """

  use ExUnit.Case, async: false

  alias Cadence.Commanding.Application, as: CommandingApplication
  alias Cadence.Commanding.Composition
  alias Cadence.Commanding.Supervisor, as: CommandingSupervisor
  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence_data cadence_management cadence_control cadence_reads cadence cadence_web)a

  test "the Commanding app is started after the areas below it, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    for app <-
          ~w(cadence_platform cadence_mission_runtime cadence_fleet cadence_ground_network cadence_contacts cadence_telemetry cadence_commanding)a do
      assert app in started
    end

    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_commanding, :applications)

    for app <- ~w(cadence_platform cadence_fleet cadence_contacts cadence_telemetry)a do
      assert app in declared
    end

    assert Enum.filter(@higher_apps, &(&1 in declared)) == []
    assert {Cadence.Commanding.Application, []} = Application.spec(:cadence_commanding, :mod)
  end

  test "the application runs the area's supervisor under its own, with the two fact consumers" do
    assert [{CommandingSupervisor, pid, :supervisor, _modules}] =
             Supervisor.which_children(CommandingApplication.supervisor_name())

    assert is_pid(pid)

    composition = Composition.from_application()
    assert composition.command_dispatch_supervisor_enabled? == false
    assert composition.command_verifier_scheduler_enabled? == false

    ids = pid |> Supervisor.which_children() |> Enum.map(&elem(&1, 0)) |> Enum.reverse()

    assert ids == [
             Cadence.Commanding.Queue.ContactFactConsumer,
             Cadence.Commanding.RuntimeFactConsumer
           ]
  end

  test "the area's registrations are its plug-in, participant and attention sources, and no higher supervisor runs" do
    assert Cadence.Commanding.Uplink.Runtime.Plugin in Application.get_env(
             :cadence_mission_runtime,
             :runtime_plugins
           )

    assert Cadence.Commanding.Queue.ActivationParticipant in Application.get_env(
             :cadence_fleet,
             :activation_participants
           )

    assert Cadence.Commanding.PassUplink.Contribution in Application.get_env(
             :cadence_contacts,
             :pass_contributions
           )

    NotRunning.assert_not_running([
      "Cadence.Control.Supervisor",
      "Cadence.Workspace.Supervisor"
    ])
  end
end
