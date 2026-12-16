defmodule Cadence.Workspace.SourceTelemetry.ValueTest do
  use ExUnit.Case, async: true

  alias Cadence.Workspace.SourceTelemetry.Value

  test "not_recorded sums the writer's omissions and is never invented" do
    assert Value.not_recorded(%{"omitted" => %{"coalesced" => 3, "queue_full" => 2}}) == 5
    assert Value.not_recorded(%{"omitted" => %{"write_failed" => 1}}) == 1
    assert Value.not_recorded(%{"omitted" => %{}}) == 0
    assert Value.not_recorded(%{"reason" => "provider_stopped"}) == 0
    assert Value.not_recorded(%{}) == 0
    assert Value.not_recorded(nil) == 0
    # Malformed counts are ignored, never counted.
    assert Value.not_recorded(%{"omitted" => %{"coalesced" => -4, "queue_full" => "many"}}) == 0
  end

  test "a state's latest carries its omissions, a metric's does not" do
    at = ~U[2026-11-20 12:00:00Z]

    assert Value.latest(
             "operational_observable_state_changed",
             at,
             "comms.transport.connection_state",
             %{"connection_state" => "degraded"},
             %{"omitted" => %{"coalesced" => 2}}
           ) == %{at: at, state: "degraded", not_recorded: 2}

    assert Value.latest(
             "operational_observable_metric_sampled",
             at,
             "link.snr_db",
             %{"value" => 7.5},
             %{}
           ) == %{at: at, value: 7.5}
  end
end
