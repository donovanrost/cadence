defmodule Cadence.Reads.FactConsumersTest do
  use ExUnit.Case, async: false

  alias Cadence.Control.ActivationGenerations.Contracts.BindingSetActivation
  alias Cadence.Data.Runtime.Facts
  alias Cadence.Data.Telemetry.FactConsumer
  alias Cadence.Platform.EventBus
  alias Cadence.Reads.FactConsumers.{Domain, Runtime}

  alias Cadence.Data.Runtime.{DownlinkRecordsPersisted, ManagedRecordsPersisted}
  alias Cadence.Data.Telemetry.Contracts.ObservationIdentitySelectionChanged

  test "projects committed facts without starting authoritative plane services" do
    assert Process.whereis(Cadence.Management.Supervisor) == nil
    assert Process.whereis(Cadence.Control.Supervisor) == nil
    assert Process.whereis(Cadence.Data.Runtime.Supervisor) == nil
    assert Process.whereis(Cadence.Platform.Repo) == nil

    start_supervised!(EventBus)
    test_pid = self()

    start_supervised!({Runtime, project_records: &send(test_pid, {:runtime_records, &1})})

    start_supervised!({Domain, project_fact: &send(test_pid, {:domain_fact, &1})})

    start_supervised!(
      {FactConsumer,
       refresh_point: fn mission_id, point_id, opts ->
         send(test_pid, {:refresh_point, mission_id, point_id, opts})
         {:ok, nil}
       end}
    )

    now = DateTime.utc_now()
    action_requests = [%{request_id: "action-1"}]

    assert :ok =
             Facts.publish(%ManagedRecordsPersisted{
               capability_records: [],
               action_requests: action_requests,
               timer_events: [],
               persisted_at: now
             })

    assert_receive {:runtime_records, ^action_requests}

    combined_records = [%{record_id: "combined-1"}]
    diagnostics = [%{diagnostic_id: "diagnostic-1"}]

    assert :ok =
             Facts.publish(%DownlinkRecordsPersisted{
               observations: [],
               combined_records: combined_records,
               diagnostics: diagnostics,
               persisted_at: now
             })

    assert_receive {:runtime_records, records}
    assert records == combined_records ++ diagnostics

    activation =
      BindingSetActivation.new(%{
        mission_id: "mission-1",
        binding_set_id: "binding-set-1",
        binding_set_version: 1
      })

    assert :ok = Cadence.Control.ActivationGenerations.Contracts.Facts.publish(activation)
    assert_receive {:domain_fact, ^activation}

    telemetry_fact = %ObservationIdentitySelectionChanged{
      observation_identity_id: "observation-alpha",
      organization_id: "org-alpha",
      mission_id: "mission-alpha",
      point_id: "HK.counter",
      spacecraft_id: "spacecraft-alpha",
      realm: :replay,
      replay_run_id: "replay-alpha",
      data_source_id: "source-alpha",
      binding_id: "binding-alpha",
      committed_at: now
    }

    assert :ok = Cadence.Data.Telemetry.Contracts.Facts.publish(telemetry_fact)

    assert_receive {:refresh_point, "mission-alpha", "HK.counter", opts}
    assert opts[:organization_id] == "org-alpha"
    assert opts[:spacecraft_id] == "spacecraft-alpha"
    assert opts[:realm] == :replay
    assert opts[:replay_run_id] == "replay-alpha"
    assert opts[:data_source_id] == "source-alpha"
    assert opts[:binding_id] == "binding-alpha"

    assert Process.whereis(Cadence.Management.Supervisor) == nil
    assert Process.whereis(Cadence.Control.Supervisor) == nil
    assert Process.whereis(Cadence.Data.Runtime.Supervisor) == nil
    assert Process.whereis(Cadence.Platform.Repo) == nil
  end
end
