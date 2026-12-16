defmodule Cadence.DerivedTelemetryContractTest do
  use ExUnit.Case, async: true

  alias Cadence.Telemetry.DerivedTelemetry
  alias Cadence.TestSupport.NotRunning

  test "data-plane evaluation requires an exact definition snapshot" do
    NotRunning.assert_not_running(["Cadence.Control.Supervisor", "Cadence.Platform.Repo"])

    assert {:error, :derived_definition_snapshot_required} =
             DerivedTelemetry.evaluate("mission-data-plane")

    assert {:error, :derived_definition_snapshot_required} =
             DerivedTelemetry.start_evaluate("mission-data-plane")
  end
end
