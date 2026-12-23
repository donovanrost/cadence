defmodule Cadence.Workspace.BootTest do
  @moduledoc """
  The Workspace area boots with Platform and the areas below it alone (X0 design 5.4): no plane app and
  nothing above it. Its application starts the readiness queue cache, the projection supervisor and the
  dashboards' supervisor under a supervisor of its own, in that order, and none of another area's processes is among them.
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  @higher_apps ~w(cadence cadence_web)a

  test "the Workspace app is started after the areas below it, with no app above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    for app <-
          ~w(cadence_platform cadence_mission_runtime cadence_fleet cadence_telemetry cadence_commanding cadence_workspace)a do
      assert app in started
    end

    assert Enum.filter(@higher_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_workspace, :applications)

    for app <- ~w(cadence_platform cadence_fleet cadence_telemetry cadence_commanding)a do
      assert app in declared
    end

    assert Enum.filter(@higher_apps, &(&1 in declared)) == []
    assert {Cadence.Workspace.Application, []} = Application.spec(:cadence_workspace, :mod)
  end

  test "starts Workspace with the areas below it, and owns no other area's process" do
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))
    assert is_pid(Process.whereis(Cadence.MissionRuntime.Engine.Supervisor))
    assert is_pid(Process.whereis(Cadence.Workspace.ApplicationSupervisor))
    assert is_pid(Process.whereis(Cadence.Workspace.Supervisor))
    assert is_pid(Process.whereis(Cadence.Workspace.Dashboards.Supervisor))
    assert is_pid(Process.whereis(Cadence.Workspace.OrganizationAudit.Refresher))
    assert is_pid(Process.whereis(Cadence.Workspace.OrganizationAudit.Trigger))

    workspace_children =
      Cadence.Workspace.Supervisor |> Supervisor.which_children() |> Enum.map(&elem(&1, 0))

    for other_process <- [
          Cadence.Telemetry.Storage.Runtime.Health,
          Cadence.Telemetry.Storage.FactConsumer,
          Cadence.Workspace.Dashboards.RuntimeCache,
          Cadence.Workspace.Dashboards.SourceCircuitBreaker
        ] do
      refute other_process in workspace_children
    end

    # The dashboards' cache and breaker are the sibling supervisor's (DEC-ORCH-11).
    assert is_pid(Process.whereis(Cadence.Workspace.Dashboards.RuntimeCache))

    # The two supervisors, in the order the root used to start them (DEC-AR-1); the caches the
    # screens read are the Telemetry area's (Cadence.Telemetry.Application) and the Models area's.
    ids =
      Cadence.Workspace.ApplicationSupervisor
      |> Supervisor.which_children()
      |> Enum.map(&elem(&1, 0))
      |> Enum.reverse()

    assert is_pid(Process.whereis(Cadence.Models.RevisionPlans))
    # The readiness cache of the operator's queue (R49a) is a per-node singleton: the area's
    # application starts it first, so two composed roots do not each start one.
    assert ids == [
             Cadence.Workspace.Readiness.QueueCache,
             Cadence.Workspace.OrganizationAudit.Refresher.Tasks,
             Cadence.Workspace.OrganizationAudit.Refresher,
             Cadence.Workspace.OrganizationAudit.Trigger,
             Cadence.Workspace.Supervisor,
             Cadence.Workspace.Dashboards.Supervisor
           ]

    assert is_pid(Process.whereis(Cadence.Telemetry.DurableReceiptCache))
    assert is_pid(Process.whereis(Cadence.Telemetry.PointParameters))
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
