import Config

# A transport or profile names a provider adapter and a transport family; the real registries are
# not this app's to see, so the tests name a double that answers with the first-party keys.
config :cadence_platform, :extension_ports, Cadence.GroundNetwork.TestPorts

# The area's own operational event vocabularies (Cadence.Platform.OperationalEvents.Contracts.Vocabulary),
# after the ones the areas below it register.
config :cadence_platform,
  operational_event_vocabularies: [
    Cadence.Models.Catalog.Contracts.OperationalEvents,
    Cadence.Fleet.ActivationGenerations.Contracts.OperationalEvents,
    Cadence.GroundNetwork.ProviderAudit.Contracts.OperationalEvents
  ]

config :cadence_ground_network, provider_event_ingestion: [enabled: false]

# Contacts owns the reservations booked through a provider and implements the three listeners the
# area calls (grant revocation, provider events, archive); this app cannot see it, so its tests
# name a double for a mission with nothing booked. The root's config names the real modules, and
# Control's `test.exs` after this one.
config :cadence_ground_network,
  grant_revocation_listener: Cadence.GroundNetwork.TestListeners,
  reservation_listener: Cadence.GroundNetwork.TestListeners,
  archive_listener: Cadence.GroundNetwork.TestListeners

# Provider HTTP calls refuse private and reserved networks (OutboundGuard, api-ops 11-15); this
# environment allows loopback only, for the local simulator. Production allows nothing extra.
config :cadence_ground_network, :provider_outbound,
  allow: ["127.0.0.1/32", "::1/128"],
  # The suite's fake provider hosts (*.test) resolve to loopback; answers are still checked.
  resolver: {Cadence.TestSupport.ProviderHosts, :resolve}

# The daily predicted-pass runs are exercised directly (PassPrediction.daily/1).
config :cadence_ground_network, :pass_prediction_maintenance, enabled?: false
config :cadence_ground_network, :ephemeris_upload_retries, enabled?: false

# The activation participants (Cadence.Fleet.ActivationParticipants.Contracts.ActivationParticipant)
# this app's tests run with: the transports' own and Fleet's, in the root's order. The root's
# config names the full list (a registration that names downstream modules).
config :cadence_fleet,
  activation_participants: [
    Cadence.GroundNetwork.Comms.ActivationParticipant,
    Cadence.Fleet.ChangeSets.FleetParticipant
  ]

# Fleet tells these when a spacecraft is archived (Cadence.Fleet.Spacecraft.Contracts.ArchiveListener):
# the area's pass prediction stages its removal of the spacecraft's predicted passes.
config :cadence_fleet,
  spacecraft_archive_listeners: [
    Cadence.GroundNetwork.PassPredictionJobs.SpacecraftArchiveListener
  ]
