defmodule Cadence.Models.BootTest do
  @moduledoc """
  The Models area boots with Platform alone (X0 design 5.4): no other area and no plane app. Its
  application starts the per-revision plan cache and nothing else.
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence_mission_runtime cadence_attention cadence_data cadence_management cadence_control cadence_reads cadence cadence_web)a

  test "the Models app is started after Platform, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    assert :cadence_platform in started
    assert :cadence_models in started
    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_models, :applications)
    assert :cadence_platform in declared
    assert Enum.filter(@higher_apps, &(&1 in declared)) == []
  end

  test "the Models application runs the plan cache and no higher supervisor runs" do
    assert is_pid(Process.whereis(Cadence.Models.RevisionPlans))

    assert [{Cadence.Models.RevisionPlans, _pid, :worker, _modules}] =
             Supervisor.which_children(Cadence.Models.ApplicationSupervisor)

    NotRunning.assert_not_running([
      "Cadence.MissionRuntime.Supervisor",
      "Cadence.Control.Supervisor",
      "Cadence.Workspace.Supervisor"
    ])
  end
end
