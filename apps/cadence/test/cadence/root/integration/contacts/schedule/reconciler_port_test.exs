# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.Contacts.Schedule.ReconcilerPortTest do
  @moduledoc """
  The scheduler reconciles through the module registered as `:contact_reconciler`
  (`Cadence.Contacts.Schedule.Contracts.Reconciler`); with none registered the call fails loudly.
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  alias Cadence.Contacts.Schedule.Scheduler

  defmodule Stub do
    @moduledoc false
    @behaviour Cadence.Contacts.Schedule.Contracts.Reconciler

    alias Cadence.Contacts.Schedule.ReconcilerPortTest

    @impl true
    def reconcile(reference_time) do
      send(
        Application.fetch_env!(:cadence_contacts, :reconciler_stub_pid),
        {:reconciled, nil, reference_time}
      )

      {:ok, ReconcilerPortTest.summary()}
    end

    @impl true
    def reconcile(mission_id, reference_time) do
      send(
        Application.fetch_env!(:cadence_contacts, :reconciler_stub_pid),
        {:reconciled, mission_id, reference_time}
      )

      {:ok, ReconcilerPortTest.summary()}
    end
  end

  def summary do
    %{
      completed_realized_contact_ids: [],
      completed_scheduled_contact_ids: [],
      errors: [],
      expired_scheduled_contact_ids: [],
      realized_scheduled_contact_ids: [],
      restarted_realized_contact_ids: []
    }
  end

  setup do
    registered = Application.fetch_env!(:cadence_contacts, :contact_reconciler)

    on_exit(fn ->
      Application.put_env(:cadence_contacts, :contact_reconciler, registered)
      Application.delete_env(:cadence_contacts, :reconciler_stub_pid)
    end)

    Application.put_env(:cadence_contacts, :reconciler_stub_pid, self())
    :ok
  end

  test "execution is the registered reconciler" do
    assert Cadence.Contacts.Execution ==
             Application.fetch_env!(:cadence_contacts, :contact_reconciler)
  end

  test "the scheduler calls the registered module for its mission" do
    Application.put_env(:cadence_contacts, :contact_reconciler, Stub)
    name = :"reconciler-port-#{System.unique_integer([:positive])}"
    mission_id = "mission-reconciler-port-#{System.unique_integer([:positive])}"

    start_supervised!(
      {Scheduler, name: name, mission_id: mission_id, auto_schedule?: false, run_on_boot?: false}
    )

    reference_time = DateTime.utc_now()
    assert {:ok, _summary} = Scheduler.reconcile_now(name, reference_time)
    assert_received {:reconciled, ^mission_id, ^reference_time}
  end

  test "without a registered reconciler the call raises" do
    Application.delete_env(:cadence_contacts, :contact_reconciler)

    assert_raise ArgumentError, ~r/contact_reconciler/, fn ->
      Application.fetch_env!(:cadence_contacts, :contact_reconciler)
    end
  end
end
