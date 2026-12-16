defmodule Cadence.Integration.RootConfigEnvironmentsTest do
  @moduledoc """
  The root's config registers the ports a lower layer reads but a higher layer implements
  (DEC-SP-4). The test environment also loads each layer's `test.exs`, which can register a double
  or the real module, so a test that reads the running application's env cannot see a registration
  that is missing in dev or prod (BUG-X0-1: the booking-outcome listener was set only in Control's
  `test.exs`). This test evaluates the root's config files the way a release or a dev run does and
  reads the result.
  """
  use ExUnit.Case, async: true

  @config Path.expand("../../../../config/config.exs", __DIR__)

  # {app, key} => the value a dev or prod node must have.
  @registrations [
    {{:cadence_contacts, :booking_outcome_listeners},
     [
       Cadence.Contacts.Execution.LostBookingContacts,
       Cadence.ContactPlanning.Planner.BookingOutcomeListener
     ]},
    {{:cadence_contacts, :contact_reconciler}, Cadence.Contacts.Execution},
    {{:cadence_ground_network, :grant_revocation_listener},
     Cadence.Contacts.Bookings.ProviderGrants},
    {{:cadence_ground_network, :reservation_listener}, Cadence.Contacts.Bookings.ProviderEvents},
    {{:cadence_ground_network, :archive_listener},
     Cadence.Contacts.Execution.ProviderArchiveReservations},
    {{:cadence_fleet, :mission_processes},
     [
       Cadence.GroundNetwork.DeliveryListeners.MissionProcess,
       Cadence.Contacts.Schedule.MissionProcess
     ]},
    {{:cadence_data_connections, :questdb_schema}, Cadence.Telemetry.Probes.QuestDBSchema},
    {{:cadence_models, :withdrawn_decisions}, Cadence.Fleet.ModelPromotion.WithdrawnPins},
    {{:cadence_attention, :attention_directory}, Cadence.Workspace.FleetStatus.Members},
    {{:cadence_data_connections, :switch_guard}, Cadence.Workspace.PlatformBindings},
    {{:cadence_mission_runtime, :uplink_session_policy},
     Cadence.Contacts.UplinkQualification.Session},
    {{:cadence_mission_runtime, :runtime_plugins},
     [
       Cadence.MissionRuntime.Capabilities.BuiltIns,
       Cadence.Telemetry.Storage.Runtime.Plugin,
       Cadence.DataConnections.SourceWatermarks.Runtime.Plugin,
       Cadence.Telemetry.Semantics.Runtime.Plugin,
       Cadence.Commanding.Uplink.Runtime.Plugin
     ]},
    {{:cadence_mission_runtime, :runtime_activity_outcomes},
     Cadence.Commanding.CommandObservables.RuntimeActivityOutcomes},
    {{:cadence_fleet, :generation_observers},
     [Cadence.Telemetry.AlarmActions.GenerationObserver]},
    {{:cadence_ground_network, :ephemeris_pairs}, Cadence.GroundNetwork.EphemerisViews.Pairs},
    {{:cadence_ground_network, :provider_delivery_generations},
     Cadence.GroundNetwork.ProviderDeliveryGenerations},
    {{:cadence_fleet, :activation_participants},
     [
       Cadence.GroundNetwork.Comms.ActivationParticipant,
       Cadence.Fleet.ChangeSets.FleetParticipant,
       Cadence.Contacts.Execution.ActivationParticipant,
       Cadence.Commanding.Queue.ActivationParticipant,
       Cadence.Telemetry.Monitoring.ActivationParticipant
     ]},
    {{:cadence_fleet, :approval_tightening},
     Cadence.ContactPlanning.PlanningPolicies.GrantSuspension},
    {{:cadence_fleet, :spacecraft_archive_listeners},
     [Cadence.GroundNetwork.PassPredictionJobs.SpacecraftArchiveListener]},
    {{:cadence_telemetry, :derived_point_catalog}, Cadence.Telemetry.PointCatalog},
    {{:cadence_fleet, :application_definitions}, [Cadence.Telemetry.TelemetryDecom]},
    {{:cadence_fleet, :application_input_sources}, [Cadence.Telemetry.PacketBindingInputs]},
    {{:cadence_contacts, :pass_contributions},
     [Cadence.Commanding.PassUplink.Contribution, Cadence.ContactPlanning.PassBooking]},
    {{:cadence_fleet, :application_status_providers},
     %{"cadence.telemetry_decom.status" => Cadence.Telemetry.TelemetryDecomViews.Status}}
  ]

  for env <- [:dev, :prod] do
    test "#{env}: the root config registers every composition port" do
      config = read(unquote(env))

      for {{app, key}, expected} <- @registrations do
        assert get_in(config, [app, key]) == expected,
               "#{inspect(app)} #{inspect(key)} is not registered in the #{unquote(env)} config"
      end
    end

    test "#{env}: the participants, attention sources and actors and vocabularies are registered" do
      config = read(unquote(env))

      assert [_ | _] = get_in(config, [:cadence_fleet, :activation_participants])
      assert [_ | _] = get_in(config, [:cadence_attention, :attention_actors])
      assert [_ | _] = get_in(config, [:cadence_attention, :attention_sources])
      assert [_ | _] = get_in(config, [:cadence_platform, :operational_event_vocabularies])
      assert get_in(config, [:cadence_platform, :extension_ports]) == Cadence.ExtensionCatalog
    end

    test "#{env}: Commanding's attention sources and actor and its dispatcher settings are set" do
      config = read(unquote(env))

      for source <- [
            Cadence.Commanding.UplinkBlockedAttention,
            Cadence.Commanding.ExpiredGroupAttention,
            Cadence.Commanding.Commands.QueueSource
          ] do
        assert source in get_in(config, [:cadence_attention, :attention_sources])
      end

      assert Cadence.Commanding.CommandGroups.AttentionActions in get_in(config, [
               :cadence_attention,
               :attention_actors
             ])

      assert get_in(config, [:cadence_commanding, :command_dispatcher, :enabled]) == true
      assert get_in(config, [:cadence_commanding, :command_verifier_scheduler, :enabled]) == true
    end
  end

  for env <- [:dev, :prod] do
    test "#{env}: the Workspace area's job handlers, source adapters and observable kinds are set" do
      config = read(unquote(env))

      assert %{mission_event_rebuild: _} = get_in(config, [:cadence_workspace, :job_handlers])

      adapters = get_in(config, [:cadence_workspace, :data_source_adapters])
      assert Keyword.keys(adapters) == [:telemetry, :limits, :operational_observables, :events]

      assert Cadence.Commanding.CommandObservables.CommandQueueDepth in get_in(config, [
               :cadence_workspace,
               :operational_observable_kinds
             ])

      assert [_ | _] = get_in(config, [:cadence_workspace, :dashboard_source_execution])
      assert [_ | _] = get_in(config, [:cadence_workspace, :dashboard_source_readiness_policy])
    end

    test "#{env}: the organization audit's sources are the registered list, in merge order" do
      sources = get_in(read(unquote(env)), [:cadence_workspace, :organization_audit_sources])

      assert length(sources) == 15
      assert hd(sources) == Cadence.Fleet.AuditSources.RevisionEvents
      assert List.last(sources) == Cadence.Workspace.OrganizationAudit.PlatformEvents
      assert Cadence.Commanding.AuditSources.CommandEvents in sources
      assert Cadence.Fleet.AuditSources.ModelEvents in sources
    end

    test "#{env}: the settings sections the areas register are set" do
      assert [
               Cadence.Fleet.ActivationPolicy.SettingsSections,
               Cadence.Contacts.PassReviewSettings.SettingsSections,
               Cadence.Fleet.ConfigurationSettings.SettingsSections
             ] == get_in(read(unquote(env)), [:cadence_workspace, :settings_sections])
    end
  end

  test "every registration a layer's test config makes for a port is also made outside the test environment" do
    for {{app, key}, _} <- @registrations do
      refute get_in(read(:prod), [app, key]) in [nil, []],
             "#{inspect(app)} #{inspect(key)} is set only under test"
    end
  end

  defp read(env) do
    @config
    |> Config.Reader.read!(env: env, target: :host)
    |> Map.new(fn {app, opts} -> {app, opts} end)
  end
end
