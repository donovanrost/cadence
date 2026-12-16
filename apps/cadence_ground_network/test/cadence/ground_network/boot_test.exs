defmodule Cadence.GroundNetwork.BootTest do
  @moduledoc """
  The Ground network area boots with Platform, the Mission runtime, Models and Fleet alone (X0
  design 5.4): no area above it and no plane app. Its application checks the provider outbound
  allowlist and starts the area's supervisor, which runs the provider event ingestion and the two
  maintenance sweepers only when they are enabled (they are not in the test environment).
  """

  use ExUnit.Case, async: false

  alias Cadence.GroundNetwork.Composition
  alias Cadence.GroundNetwork.Supervisor, as: GroundNetworkSupervisor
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

    assert {Cadence.GroundNetwork.Application, []} =
             Application.spec(:cadence_ground_network, :mod)
  end

  test "the application runs the area's supervisor, and its processes only when enabled" do
    assert is_pid(Process.whereis(GroundNetworkSupervisor.name()))

    composition = Composition.from_application()
    assert composition.provider_event_ingestion_config[:enabled] == false
    assert composition.pass_prediction_maintenance_config[:enabled?] == false
    assert composition.ephemeris_upload_retries_config[:enabled?] == false

    assert GroundNetworkSupervisor.name() |> Supervisor.which_children() == []
  end

  test "the area's registrations are its participant and job handlers, and no higher supervisor runs" do
    assert Cadence.GroundNetwork.Comms.ActivationParticipant in Application.get_env(
             :cadence_fleet,
             :activation_participants
           )

    assert %{
             pass_prediction: {_prediction_module, :execute_enqueued_run},
             ephemeris_upload: {_upload_module, :execute_enqueued_run}
           } = Application.get_env(:cadence_ground_network, :job_handlers)

    NotRunning.assert_not_running([
      "Cadence.Control.Supervisor",
      "Cadence.Workspace.Supervisor"
    ])
  end
end
