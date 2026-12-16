import Config

config :cadence_contacts,
       :opportunity_capability_secret,
       "cadence-test-opportunity-capability-secret-2026"

config :cadence_contacts, contact_scheduler: [enabled: false]
config :cadence_contacts, contact_scheduler_global_safety: [enabled: false]
config :cadence_contacts, provider_reservation_reconciler: [enabled: false]

# The area's own operational event vocabularies (Cadence.Platform.OperationalEvents.Contracts.Vocabulary),
# after the ones the areas below it register.
config :cadence_platform,
  operational_event_vocabularies: [
    Cadence.MissionRuntime.Engine.Contracts.OperationalEvents,
    Cadence.MissionRuntime.Engine.Contracts.ManagedOperationalEvents,
    Cadence.DataConnections.SourceState.Contracts.SourceStateEvents,
    Cadence.MissionRuntime.Engine.Contracts.ObservableOperationalEvents,
    Cadence.Fleet.ActivationGenerations.Contracts.OperationalEvents,
    Cadence.Models.Catalog.Contracts.OperationalEvents,
    Cadence.Contacts.Schedule.Contracts.OperationalEvents,
    Cadence.DataConnections.DataSources.Contracts.OperationalEvents,
    Cadence.GroundNetwork.ProviderAudit.Contracts.OperationalEvents
  ]

# The attention sources this area owns and the actors that perform their operator actions, as the
# root composes them (apps/cadence/config/config.exs) without the other areas' sources: this app's
# tests drive them through Cadence.Attention.Issues.
config :cadence_attention,
  attention_sources: [
    Cadence.Contacts.PassResolutionAttention,
    Cadence.Contacts.PassReleaseAttention,
    Cadence.Contacts.ContactSettlementAttention,
    Cadence.Contacts.ContactStartAttention,
    Cadence.Contacts.MissionRuntimeAttention,
    Cadence.Contacts.ProviderChangeAttention,
    Cadence.Contacts.IngressBackpressureAttention,
    Cadence.Contacts.ArchiveQuarantineAttention,
    Cadence.Contacts.JobOutcomeUnknownAttention,
    Cadence.Contacts.ListenerRefusalAttention,
    Cadence.Contacts.ScidMismatchAttention,
    Cadence.Contacts.ProviderArchiveAttention,
    Cadence.Contacts.ContactStations.QueueSource
  ],
  attention_actors: [
    Cadence.Contacts.Settlement.AttentionActions,
    Cadence.Contacts.Execution.RuntimeAttentionActions
  ]

# Contacts announces a settled or lost booking to the listeners registered here. Contact planning's
# listener is registered where that feature is (the root's config, and Control's `test.exs` until
# it is an app), so this app's tests name Execution's alone, and Execution is the scheduler's
# reconciler.
config :cadence_contacts,
  booking_outcome_listeners: [Cadence.Contacts.Execution.LostBookingContacts],
  contact_reconciler: Cadence.Contacts.Execution

# The three listener ports of Ground network are implemented here, by the feature that owns the
# reservations they touch.
config :cadence_ground_network,
  grant_revocation_listener: Cadence.Contacts.Bookings.ProviderGrants,
  reservation_listener: Cadence.Contacts.Bookings.ProviderEvents,
  archive_listener: Cadence.Contacts.Execution.ProviderArchiveReservations

# The processes other areas run inside each mission's control tree, in start order
# (Cadence.Fleet.MissionControl.Contracts.MissionProcess): the delivery listeners, then the contact
# scheduler.
config :cadence_fleet, :mission_processes, [
  Cadence.GroundNetwork.DeliveryListeners.MissionProcess,
  Cadence.Contacts.Schedule.MissionProcess
]

# The activation participants, in registration order, as far as this app's tests see them.
config :cadence_fleet,
  activation_participants: [
    Cadence.GroundNetwork.Comms.ActivationParticipant,
    Cadence.Fleet.ChangeSets.FleetParticipant,
    Cadence.Contacts.Execution.ActivationParticipant
  ]
