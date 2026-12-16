defmodule Cadence.Contacts.BootTest do
  @moduledoc """
  The Contacts area boots with Platform, the Mission runtime, Models, Fleet, Data connections and
  Ground network alone (X0 design 5.4): no area above it and no plane app. Its application starts
  the area's supervisor under a supervisor of its own; the contact scheduler's global safety
  process and the provider reservation reconciler run only when enabled (they are not in the test
  environment), so the area's processes are the settler supervisor and the pass-results close-out.
  """

  use ExUnit.Case, async: false

  alias Cadence.Contacts.Application, as: ContactsApplication
  alias Cadence.Contacts.Composition
  alias Cadence.Contacts.Supervisor, as: ContactsSupervisor
  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence_data cadence_management cadence_control cadence_reads cadence cadence_web)a

  test "the Contacts app is started after the areas below it, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    for app <- ~w(cadence_platform cadence_fleet cadence_ground_network cadence_contacts)a do
      assert app in started
    end

    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_contacts, :applications)

    for app <- ~w(cadence_platform cadence_fleet cadence_ground_network)a do
      assert app in declared
    end

    assert Enum.filter(@higher_apps, &(&1 in declared)) == []
    assert {Cadence.Contacts.Application, []} = Application.spec(:cadence_contacts, :mod)
  end

  test "the application runs the area's supervisor under its own, and the area's processes only when enabled" do
    assert [{ContactsSupervisor, pid, :supervisor, _modules}] =
             Supervisor.which_children(ContactsApplication.supervisor_name())

    assert is_pid(pid)

    composition = Composition.from_application()
    assert composition.contact_scheduler_global_safety_config[:enabled] == false
    assert composition.provider_reservation_reconciler_config[:enabled] == false

    assert [
             Cadence.Contacts.PassResultsCloseOut,
             {Cadence.Control.Registry, :contact_settler_supervisor}
           ] ==
             pid |> Supervisor.which_children() |> Enum.map(&elem(&1, 0)) |> Enum.sort()
  end

  test "the area's registrations are its mission process, listeners and job handler, and no higher supervisor runs" do
    assert Cadence.Contacts.Schedule.MissionProcess in Application.get_env(
             :cadence_fleet,
             :mission_processes
           )

    assert Cadence.Contacts.Execution.ActivationParticipant in Application.get_env(
             :cadence_fleet,
             :activation_participants
           )

    assert Application.get_env(:cadence_ground_network, :reservation_listener) ==
             Cadence.Contacts.Bookings.ProviderEvents

    assert %{contact_schedule_operation: {_operations_module, :execute_enqueued_run}} =
             Application.get_env(:cadence_contacts, :job_handlers)

    NotRunning.assert_not_running([
      "Cadence.Control.Supervisor",
      "Cadence.Reads.Supervisor"
    ])
  end
end
