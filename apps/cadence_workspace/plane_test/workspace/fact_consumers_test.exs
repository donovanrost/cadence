defmodule Cadence.Workspace.FactConsumersTest do
  use ExUnit.Case, async: false

  alias Cadence.Fleet.ActivationGenerations.Contracts.BindingSetActivation
  alias Cadence.MissionRuntime.Engine.Contracts.Facts
  alias Cadence.Platform.EventBus
  alias Cadence.TestSupport.NotRunning
  alias Cadence.Workspace.FactConsumers.{Domain, Runtime}

  alias Cadence.Telemetry.Storage.Contracts.ObservationIdentitySelectionChanged

  alias Cadence.MissionRuntime.Engine.Contracts.{
    DownlinkRecordsPersisted,
    ManagedRecordsPersisted
  }

  test "projects committed facts without starting authoritative plane services" do
    assert Process.whereis(Cadence.MissionRuntime.Engine.Supervisor) == nil
    assert Process.whereis(Cadence.Platform.Repo) == nil
    NotRunning.assert_not_running(["Cadence.Control.Supervisor"])

    start_supervised!(EventBus)
    test_pid = self()

    start_supervised!({Runtime, project_records: &send(test_pid, {:runtime_records, &1})})

    start_supervised!({Domain, project_fact: &send(test_pid, {:domain_fact, &1})})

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

    assert :ok = Cadence.Fleet.ActivationGenerations.Contracts.Facts.publish(activation)
    assert_receive {:domain_fact, ^activation}

    assert Process.whereis(Cadence.MissionRuntime.Engine.Supervisor) == nil
    assert Process.whereis(Cadence.Platform.Repo) == nil
    NotRunning.assert_not_running(["Cadence.Control.Supervisor"])
  end
end
