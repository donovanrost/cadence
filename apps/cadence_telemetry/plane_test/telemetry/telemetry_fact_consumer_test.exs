defmodule Cadence.Telemetry.TelemetryFactConsumerTest do
  use ExUnit.Case, async: false

  alias Cadence.Platform.EventBus
  alias Cadence.Telemetry.Storage.Contracts.{Facts, ObservationIdentitySelectionChanged}
  alias Cadence.Telemetry.Storage.FactConsumer

  test "refreshes the latest value of the point whose identity selection changed" do
    assert Process.whereis(Cadence.MissionRuntime.Engine.Supervisor) == nil
    assert Process.whereis(Cadence.Platform.Repo) == nil

    start_supervised!(EventBus)
    test_pid = self()

    start_supervised!(
      {FactConsumer,
       refresh_point: fn mission_id, point_id, opts ->
         send(test_pid, {:refresh_point, mission_id, point_id, opts})
         {:ok, nil}
       end}
    )

    assert :ok =
             Facts.publish(%ObservationIdentitySelectionChanged{
               observation_identity_id: "observation-alpha",
               organization_id: "org-alpha",
               mission_id: "mission-alpha",
               point_id: "HK.counter",
               spacecraft_id: "spacecraft-alpha",
               realm: :replay,
               replay_run_id: "replay-alpha",
               data_source_id: "source-alpha",
               binding_id: "binding-alpha",
               committed_at: DateTime.utc_now()
             })

    assert_receive {:refresh_point, "mission-alpha", "HK.counter", opts}
    assert opts[:organization_id] == "org-alpha"
    assert opts[:spacecraft_id] == "spacecraft-alpha"
    assert opts[:realm] == :replay
    assert opts[:replay_run_id] == "replay-alpha"
    assert opts[:data_source_id] == "source-alpha"
    assert opts[:binding_id] == "binding-alpha"
  end
end
