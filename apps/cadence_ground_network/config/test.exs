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

# The delivery listener's generations check is one statement over several features' tables, owned by
# Reads, which this app cannot see: its tests name a double. The root's config names the real one.
config :cadence_ground_network,
       :provider_delivery_generations,
       Cadence.TestSupport.ProviderDeliveryGenerationsDouble

# The activation participants (Cadence.Fleet.ActivationParticipants.Contracts.ActivationParticipant)
# this app's tests run with: the transports' own and Fleet's, in the root's order. The root's
# config names the full list (a registration that names downstream modules).
config :cadence_fleet,
  activation_participants: [
    Cadence.GroundNetwork.Comms.ActivationParticipant,
    Cadence.Fleet.ChangeSets.FleetParticipant
  ]
