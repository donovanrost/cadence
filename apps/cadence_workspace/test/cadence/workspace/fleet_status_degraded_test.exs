defmodule Cadence.Workspace.FleetStatusDegradedTest do
  @moduledoc "fe-ops: a slow durable history store degrades the fleet read instead of holding it."
  use Cadence.DataCase, async: false

  alias Cadence.CommandReviewFixtures
  alias Cadence.Telemetry.TelemetryReceipts
  alias Cadence.Workspace.FleetStatus

  setup do
    previous = Application.get_env(:cadence_telemetry, :durable_receipts_timeout_ms)
    # Unset it again when it wasn't set: put_env(..., nil) would leave nil, and the read would
    # get nil instead of its default (an order-dependent Task.yield/2 failure elsewhere).
    on_exit(fn ->
      if previous == nil,
        do: Application.delete_env(:cadence_telemetry, :durable_receipts_timeout_ms),
        else: Application.put_env(:cadence_telemetry, :durable_receipts_timeout_ms, previous)
    end)

    CommandReviewFixtures.scope!()
  end

  test "the read still answers, flagged degraded, when the durable store doesn't answer in time",
       c do
    Application.put_env(:cadence_telemetry, :durable_receipts_timeout_ms, 0)
    assert %{telemetry: :degraded, spacecraft: _} = FleetStatus.load(c.org, c.mission)
    assert TelemetryReceipts.last_received_by_spacecraft(c.org, c.mission) == %{}
    assert TelemetryReceipts.last_received_with_status(c.org, c.mission) == {%{}, :degraded}
  end

  test "a store that answers gives telemetry ok", c do
    Application.put_env(:cadence_telemetry, :durable_receipts_timeout_ms, 5_000)
    assert %{telemetry: :ok} = FleetStatus.load(c.org, c.mission)
    assert {%{}, :ok} = TelemetryReceipts.last_received_with_status(c.org, c.mission)
  end
end
