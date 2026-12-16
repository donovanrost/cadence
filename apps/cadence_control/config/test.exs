import Config

config :cadence_control,
       :opportunity_capability_secret,
       "cadence-test-opportunity-capability-secret-2026"

config :cadence_control, contact_scheduler: [enabled: false]
config :cadence_control, contact_scheduler_global_safety: [enabled: false]
config :cadence_control, provider_reservation_reconciler: [enabled: false]
config :cadence_control, command_dispatcher: [enabled: false]
config :cadence_control, command_verifier_scheduler: [enabled: false]

# Ports and composition values a layer reads but a higher layer implements (DEC-SP-4): this app's
# tests name Control's modules or a test double (Data's registries behind Platform's). The root's config names the real catalog and the
# full vocabulary list after this one.
config :cadence_platform, :extension_ports, Cadence.MissionRuntime.TestPorts

# The runtime plug-ins the Mission runtime runs with (Cadence.MissionRuntime.Engine.Contracts.Plugin), in
# sink order: this layer's tests run a real runtime, so they name the same list as the root's config.
config :cadence_mission_runtime, :runtime_plugins, [
  Cadence.MissionRuntime.Capabilities.BuiltIns,
  Cadence.Data.Telemetry.Runtime.Plugin,
  Cadence.DataConnections.SourceWatermarks.Runtime.Plugin,
  Cadence.Data.Semantics.Runtime.Plugin,
  Cadence.Data.Commanding.Runtime.Plugin
]

# What the mission reconciler tells when a generation is applied, in order
# (Cadence.Fleet.MissionControl.GenerationObservers); the root's config names the same list.
config :cadence_fleet, :generation_observers, [Cadence.Control.Alarms.GenerationObserver]

# The processes other areas run inside each mission's control tree, in start order
# (Cadence.Fleet.MissionControl.Contracts.MissionProcess): the delivery listeners, then the contact
# scheduler. Fleet's mission supervisor names neither; the root's config names the same list.
config :cadence_fleet, :mission_processes, [
  Cadence.GroundNetwork.DeliveryListeners.MissionProcess,
  Cadence.Contacts.Schedule.MissionProcess
]

# The application status providers (Cadence.Fleet.ApplicationViews.StatusProvider), by the
# `status_query_id` of the application definition that declares them: Telemetry's.
config :cadence_fleet,
  application_status_providers: %{
    "cadence.telemetry_decom.status" => Cadence.Reads.TelemetryDecom.Status
  }

# The Mission runtime reads the session policy and Management reads five values whose modules Control owns.
config :cadence_mission_runtime,
       :uplink_session_policy,
       Cadence.Contacts.UplinkQualification.Session

config :cadence_models, :withdrawn_decisions, Cadence.Fleet.ModelPromotion.WithdrawnPins

# Contacts announces a settled or lost booking to the listeners registered here.
config :cadence_control,
  booking_outcome_listeners: [
    Cadence.Contacts.Execution.LostBookingContacts,
    Cadence.Control.ContactPlanning.BookingOutcomeListener
  ],
  contact_reconciler: Cadence.Contacts.Execution

# Ground network's three listener ports (grant revocation, provider events, mission provider
# archive) are implemented by Contacts, which owns the reservations they touch; the calls fail
# loudly when one is missing.
config :cadence_ground_network,
  grant_revocation_listener: Cadence.Contacts.Bookings.ProviderGrants,
  reservation_listener: Cadence.Contacts.Bookings.ProviderEvents,
  archive_listener: Cadence.Contacts.Execution.ProviderArchiveReservations

# The activation participants, in registration order (each lists its change-set kinds).
config :cadence_fleet,
  activation_participants: [
    Cadence.GroundNetwork.Comms.ActivationParticipant,
    Cadence.Fleet.ChangeSets.FleetParticipant,
    Cadence.Contacts.Execution.ActivationParticipant,
    Cadence.Control.Commanding.ActivationParticipant,
    Cadence.Control.Monitoring.ActivationParticipant
  ]

# The operational event vocabularies of Platform's three layers below Reads
# (Cadence.Platform.OperationalEvents.Contracts.Vocabulary).
config :cadence_platform,
  operational_event_vocabularies: [
    Cadence.MissionRuntime.Engine.Contracts.OperationalEvents,
    Cadence.MissionRuntime.Engine.Contracts.ManagedOperationalEvents,
    Cadence.DataConnections.SourceState.Contracts.SourceStateEvents,
    Cadence.Management.Dashboards.Contracts.OperationalEvents,
    Cadence.MissionRuntime.Engine.Contracts.ObservableOperationalEvents,
    Cadence.Fleet.ActivationGenerations.Contracts.OperationalEvents,
    Cadence.Models.Catalog.Contracts.OperationalEvents,
    Cadence.Contacts.Schedule.Contracts.OperationalEvents,
    Cadence.DataConnections.DataSources.Contracts.OperationalEvents,
    Cadence.GroundNetwork.ProviderAudit.Contracts.OperationalEvents,
    Cadence.Data.Limits.Contracts.OperationalEvents,
    Cadence.Data.Telemetry.Contracts.OperationalEvents
  ]
