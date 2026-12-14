defmodule Cadence.Reads.BootTest do
  @moduledoc """
  Reads boots with every layer below it and owns no plane process.

  Runs with the application not started (`mix test.planes`). It starts the layers' supervisors by
  hand, in dependency order, and asserts no layer above started. After extraction the same check is
  `Application.started_applications/0` of the layer's app (S0 design 2.2).
  """

  use ExUnit.Case, async: false

  setup_all do
    for app <-
          Application.spec(:cadence, :applications) --
            [:cadence, :cadence_platform, :cadence_data, :cadence_management, :cadence_control] do
      {:ok, _started} = Application.ensure_all_started(app)
    end

    :ok
  end

  test "starts Reads with every layer below it, and owns no plane's process" do
    # Platform is its own application (AP): started here, stopped with the test.
    {:ok, _started} = Application.ensure_all_started(:cadence_platform)
    on_exit(fn -> Application.stop(:cadence_platform) end)
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))
    # Data is its own application (AD): started here, stopped with the test, before Platform.
    {:ok, _started} = Application.ensure_all_started(:cadence_data)
    on_exit(fn -> Application.stop(:cadence_data) end)
    assert is_pid(Process.whereis(Cadence.Data.Runtime.Supervisor))
    # Control is its own application (AC): started here, stopped with the test, before Data.
    {:ok, _started} = Application.ensure_all_started(:cadence_control)
    on_exit(fn -> Application.stop(:cadence_control) end)
    assert is_pid(Process.whereis(Cadence.Control.Supervisor))
    start_supervised!(Cadence.Reads.Supervisor)
    assert is_pid(Process.whereis(Cadence.Reads.Supervisor))
    start_supervised!(Cadence.Reads.Dashboards.Supervisor)
    assert is_pid(Process.whereis(Cadence.Reads.Dashboards.Supervisor))

    reads_children =
      Cadence.Reads.Supervisor |> Supervisor.which_children() |> Enum.map(&elem(&1, 0))

    for plane_process <- [
          Cadence.Data.Telemetry.RuntimeHealth,
          Cadence.Data.Telemetry.FactConsumer,
          Cadence.Reads.Dashboards.RuntimeCache,
          Cadence.Reads.Dashboards.SourceCircuitBreaker
        ] do
      refute plane_process in reads_children
    end

    # The dashboards' cache and breaker are the sibling supervisor's (DEC-ORCH-11).
    assert is_pid(Process.whereis(Cadence.Reads.Dashboards.RuntimeCache))
  end
end
