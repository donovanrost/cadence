import Config

config :cadence_control,
       :opportunity_capability_secret,
       "cadence-test-opportunity-capability-secret-2026"

config :cadence_control, control_supervisor: [start_mission_recovery?: false]

config :cadence_control, contact_scheduler: [enabled: false]
config :cadence_control, contact_scheduler_global_safety: [enabled: false]
config :cadence_control, provider_reservation_reconciler: [enabled: false]
config :cadence_control, provider_event_ingestion: [enabled: false]
config :cadence_control, command_dispatcher: [enabled: false]
config :cadence_control, command_verifier_scheduler: [enabled: false]
config :cadence_control, data_source_probe_scheduler: [enabled?: false]

# Provider HTTP calls refuse private and reserved networks (OutboundGuard, api-ops 11-15); this
# environment allows loopback only, for the local simulator. Production allows nothing extra.
config :cadence_control, :provider_outbound,
  allow: ["127.0.0.1/32", "::1/128"],
  # The suite's fake provider hosts (*.test) resolve to loopback; answers are still checked.
  resolver: {Cadence.TestSupport.ProviderHosts, :resolve}

# The daily predicted-pass runs are exercised directly (PredictedPasses.daily/1).
config :cadence_control, :pass_prediction_maintenance, enabled?: false
config :cadence_control, :ephemeris_upload_retries, enabled?: false

# Ports and composition values a layer reads but a higher layer implements (DEC-SP-4): this app's
# tests name Control's modules or a test double (Data's registries behind Platform's). The root's config names the real catalog and the
# full vocabulary list after this one.
config :cadence_platform, :extension_ports, Cadence.MissionRuntime.TestPorts

# Data reads the session policy and Management reads five values whose modules Control owns.
config :cadence_data, :uplink_session_policy, Cadence.Control.UplinkQualification.Session
config :cadence_management, :withdrawn_decisions, Cadence.Control.ModelPromotion.WithdrawnPins
config :cadence_management, :configuration_generation, Cadence.Control.Configuration.Generation

# Contacts announces a settled or lost booking to the listeners registered here.
config :cadence_control,
  booking_outcome_listeners: [
    Cadence.Control.Execution.LostBookingContacts,
    Cadence.Control.ContactPlanning.BookingOutcomeListener
  ],
  contact_reconciler: Cadence.Control.Execution,
  grant_revocation_listener: Cadence.Control.Bookings.ProviderGrants,
  reservation_listener: Cadence.Control.Bookings.ProviderEvents,
  archive_listener: Cadence.Control.Execution.ProviderArchiveReservations

# The activation participants, in registration order (each lists its change-set kinds).
config :cadence_management,
  activation_participants: [
    Cadence.Management.Comms.ActivationParticipant,
    Cadence.Management.Configuration.FleetParticipant,
    Cadence.Control.Execution.ActivationParticipant,
    Cadence.Control.Commanding.ActivationParticipant,
    Cadence.Control.Monitoring.ActivationParticipant
  ]

# The operational event vocabularies of Platform's three layers below Reads
# (Cadence.Platform.OperationalEvents.Contracts.Vocabulary).
config :cadence_platform,
  operational_event_vocabularies: [
    Cadence.MissionRuntime.Engine.Contracts.OperationalEvents,
    Cadence.MissionRuntime.Engine.Contracts.ManagedOperationalEvents,
    Cadence.Data.SourceState.Contracts.SourceStateEvents,
    Cadence.Management.Dashboards.Contracts.OperationalEvents,
    Cadence.MissionRuntime.Engine.Contracts.ObservableOperationalEvents,
    Cadence.Control.ActivationGenerations.Contracts.OperationalEvents,
    Cadence.Management.Catalog.Contracts.OperationalEvents,
    Cadence.Control.Schedule.Contracts.OperationalEvents,
    Cadence.Management.DataSources.Contracts.OperationalEvents,
    Cadence.Management.ProviderAudit.Contracts.OperationalEvents,
    Cadence.Data.Limits.Contracts.OperationalEvents,
    Cadence.Data.Telemetry.Contracts.OperationalEvents
  ]
