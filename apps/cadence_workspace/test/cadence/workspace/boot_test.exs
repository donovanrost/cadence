defmodule Cadence.Workspace.BootTest do
  @moduledoc """
  The Workspace area boots with Platform and the areas below it alone (X0 design 5.4): no plane app and
  nothing above it. It has no application of its own until E11b (DEC-E11a-2): the dashboards'
  processes are started by `Cadence.Workspace.Application`, so none runs here.
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning
  alias Cadence.Workspace.Dashboards.{RuntimeCache, Supervisor}

  @higher_apps ~w(cadence_data cadence_management cadence_control cadence_reads cadence cadence_web)a

  test "the Workspace app is loaded after the areas below it, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    for app <-
          ~w(cadence_platform cadence_mission_runtime cadence_fleet cadence_telemetry cadence_commanding)a do
      assert app in started
    end

    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_workspace, :applications)

    for app <- ~w(cadence_platform cadence_fleet cadence_telemetry cadence_commanding)a do
      assert app in declared
    end

    assert Enum.filter(@higher_apps, &(&1 in declared)) == []
    assert Application.spec(:cadence_workspace, :mod) in [nil, []]
  end

  test "no Workspace process or plane supervisor runs" do
    NotRunning.assert_not_running([
      inspect(Supervisor),
      inspect(RuntimeCache),
      "Cadence.Control.Supervisor",
      "Cadence.Workspace.Supervisor"
    ])
  end

  test "the area's registrations are its own configuration" do
    assert Map.has_key?(
             Application.fetch_env!(:cadence_workspace, :job_handlers),
             :mission_event_rebuild
           )

    assert [_ | _] = Application.fetch_env!(:cadence_workspace, :operational_observable_kinds)

    assert Keyword.has_key?(
             Application.fetch_env!(:cadence_workspace, :data_source_adapters),
             :events
           )
  end
end
