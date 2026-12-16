defmodule Cadence.Contacts.Schedule.SchedulerBootPolicyTest do
  use Cadence.ConfigCase, async: false, support: Cadence.ControlRuntimeTestSupport

  @moduletag :runtime

  alias Cadence.Contacts.Composition, as: ContactsComposition
  alias Cadence.Contacts.Schedule
  alias Cadence.Contacts.Schedule.Contracts.ScheduledContact
  alias Cadence.Contacts.Schedule.Scheduler
  alias Cadence.Contacts.Supervisor, as: ContactsSupervisor
  alias Cadence.Control.Supervisor, as: ControlSupervisor
  alias Cadence.Fleet.Composition, as: FleetComposition
  alias Cadence.Fleet.MissionControl, as: ControlMissions
  alias Cadence.Fleet.ProcessNamespace, as: ControlProcessNamespace
  alias Cadence.Fleet.Supervisor, as: FleetSupervisor
  alias Cadence.GroundNetwork.LinkProfiles.Contracts.{Path, TransportBinding}
  alias Cadence.MissionRuntime.Engine

  setup do
    mission_id =
      "mission-contact-scheduler-" <> Integer.to_string(System.unique_integer([:positive]))

    %{mission_id: mission_id}
  end

  test "legacy control startup captures scheduler config before mission children start", %{
    mission_id: mission_id
  } do
    previous_contact_scheduler_config =
      Application.fetch_env(:cadence_contacts, :contact_scheduler)

    reference_time = DateTime.utc_now()

    Application.put_env(:cadence_contacts, :contact_scheduler,
      enabled: true,
      auto_schedule?: false,
      run_on_boot?: false,
      safety_poll_interval_ms: :timer.hours(1),
      reference_time_fun: fn -> reference_time end
    )

    on_exit(fn ->
      restore_application_env(:contact_scheduler, previous_contact_scheduler_config)
    end)

    process_namespace = legacy_control_process_namespace()

    fleet = FleetComposition.new!(fleet_process_namespace: process_namespace)
    contacts = ContactsComposition.from_application(mission_process_namespace: process_namespace)

    # Scheduler settings are captured when the tree starts: the contacts composition's values
    # reach the mission processes through the mission supervisor's options.
    start_supervised!(
      {FleetSupervisor,
       composition: fleet,
       name: nil,
       mission_runtime_opts:
         [reconciler_opts: [reconcile_on_start?: false, safety_poll?: false]] ++
           ContactsComposition.mission_process_opts(contacts)}
    )

    start_supervised!(
      {ContactsSupervisor, composition: contacts, start_shared_resources?: false}
    )

    start_supervised!(
      {ControlSupervisor,
       fleet: fleet, start_fact_consumers?: false, start_shared_resources?: false}
    )

    Application.put_env(:cadence_contacts, :contact_scheduler, enabled: false)

    assert {:ok, _mission_control} = ControlMissions.ensure_started(process_namespace, mission_id)

    scheduler = Schedule.scheduler_name(process_namespace, mission_id)
    assert is_pid(GenServer.whereis(scheduler))
    refute GenServer.whereis(Scheduler)

    scheduled_contact =
      ScheduledContact.new(%{
        scheduled_contact_id: "mission-runtime-due-contact",
        mission_id: mission_id,
        source_endpoint_refs: ["source-endpoint-alpha"],
        starts_at: DateTime.add(reference_time, -15, :second),
        ends_at: DateTime.add(reference_time, 300, :second),
        paths: contact_paths()
      })

    assert {:ok, _scheduled_contact} =
             Schedule.persist_scheduled_contact(scheduled_contact)

    Scheduler.notify_contact_changed(scheduler, mission_id)

    assert {:ok, %{status: :settled}} = Scheduler.await_settled(scheduler)

    assert {:ok, _summary} = Scheduler.reconcile_now(scheduler, reference_time)

    assert {:ok,
            %{
              status: :settled,
              reconciler: %{status: :settled},
              contact_scheduler: %{status: :settled}
            }} = ControlMissions.await_settled(process_namespace, mission_id)

    assert :ok = Engine.stop_mission(mission_id)
    assert is_pid(GenServer.whereis(scheduler))

    assert :ok = ControlMissions.stop(process_namespace, mission_id)
    refute GenServer.whereis(scheduler)

    assert :ok = ControlMissions.stop(mission_id)
  end

  defp legacy_control_process_namespace do
    ControlProcessNamespace.new!(
      root_supervisor: __MODULE__.LegacyControlSupervisor,
      registry: __MODULE__.LegacyControlRegistry,
      mission_supervisor: __MODULE__.LegacyControlMissionSupervisor,
      mission_recovery: __MODULE__.LegacyMissionRecovery
    )
  end

  defp restore_application_env(key, {:ok, value}),
    do: Application.put_env(:cadence_contacts, key, value)

  defp restore_application_env(key, :error), do: Application.delete_env(:cadence_contacts, key)

  defp contact_paths do
    [
      Path.new(%{
        path_id: "uplink-path-alpha",
        direction: :uplink,
        selection_role: :selected,
        source_endpoint_ref: "source-endpoint-alpha",
        transport_bindings: [
          TransportBinding.new(%{
            transport_binding_id: "uplink-heartbeat",
            family_key: :heartbeat_monitor,
            target_scope: :path,
            configuration: %{"heartbeat_interval_ms" => 25}
          })
        ]
      }),
      Path.new(%{
        path_id: "downlink-path-alpha",
        direction: :downlink,
        selection_role: :selected,
        source_endpoint_ref: "source-endpoint-alpha",
        transport_bindings: [
          TransportBinding.new(%{
            transport_binding_id: "downlink-heartbeat",
            family_key: :heartbeat_monitor,
            target_scope: :transport,
            configuration: %{"heartbeat_interval_ms" => 25}
          })
        ]
      })
    ]
  end
end
