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
    {{:cadence_control, :booking_outcome_listeners},
     [
       Cadence.Control.Execution.LostBookingContacts,
       Cadence.Control.ContactPlanning.BookingOutcomeListener
     ]},
    {{:cadence_control, :contact_reconciler}, Cadence.Control.Execution},
    {{:cadence_control, :grant_revocation_listener}, Cadence.Control.Bookings.ProviderGrants},
    {{:cadence_control, :reservation_listener}, Cadence.Control.Bookings.ProviderEvents},
    {{:cadence_control, :archive_listener},
     Cadence.Control.Execution.ProviderArchiveReservations},
    {{:cadence_control, :mission_processes},
     [
       Cadence.Control.DeliveryListeners.MissionProcess,
       Cadence.Control.Schedule.MissionProcess
     ]},
    {{:cadence_control, :questdb_schema}, Cadence.Control.TelemetryProbes.QuestDBSchema},
    {{:cadence_models, :withdrawn_decisions}, Cadence.Control.ModelPromotion.WithdrawnPins},
    {{:cadence_attention, :attention_directory}, Cadence.Reads.FleetStatus.Members},
    {{:cadence_control, :switch_guard}, Cadence.Control.PlatformBindings},
    {{:cadence_mission_runtime, :uplink_session_policy},
     Cadence.Control.UplinkQualification.Session},
    {{:cadence_mission_runtime, :runtime_plugins},
     [
       Cadence.MissionRuntime.Capabilities.BuiltIns,
       Cadence.Data.Telemetry.Runtime.Plugin,
       Cadence.Data.SourceWatermarks.Runtime.Plugin,
       Cadence.Data.Semantics.Runtime.Plugin,
       Cadence.Data.Commanding.Runtime.Plugin
     ]},
    {{:cadence_mission_runtime, :runtime_activity_outcomes},
     Cadence.Reads.CommandObservables.RuntimeActivityOutcomes},
    {{:cadence_control, :generation_observers}, [Cadence.Control.Alarms.GenerationObserver]},
    {{:cadence_control, :ephemeris_pairs}, Cadence.Reads.Ephemeris.Pairs},
    {{:cadence_management, :provider_delivery_generations},
     Cadence.Reads.ProviderDeliveryGenerations},
    {{:cadence_fleet, :configuration_generation}, Cadence.Control.Configuration.Generation},
    {{:cadence_fleet, :activation_participants},
     [
       Cadence.Management.Comms.ActivationParticipant,
       Cadence.Fleet.ChangeSets.FleetParticipant,
       Cadence.Control.Execution.ActivationParticipant,
       Cadence.Control.Commanding.ActivationParticipant,
       Cadence.Control.Monitoring.ActivationParticipant
     ]},
    {{:cadence_fleet, :approval_tightening}, Cadence.Management.PlanningPolicies.GrantSuspension},
    {{:cadence_fleet, :spacecraft_archive_listeners},
     [Cadence.Management.PassPredictionJobs.SpacecraftArchiveListener]},
    {{:cadence_fleet, :application_definitions}, [Cadence.Management.TelemetryDecom]},
    {{:cadence_fleet, :application_input_sources}, [Cadence.Management.PacketBindingInputs]},
    {{:cadence_reads, :pass_contributions},
     [Cadence.Reads.PassUplink.Contribution, Cadence.Reads.PassBooking]},
    {{:cadence_reads, :application_status_providers},
     %{"cadence.telemetry_decom.status" => Cadence.Reads.TelemetryDecom.Status}}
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
