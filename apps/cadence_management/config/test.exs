import Config

# Ports a layer reads but a higher layer implements (DEC-SP-4): this app's tests name test doubles.
# The root's config names the real catalog and the full vocabulary list after this one.
config :cadence_platform, :extension_ports, Cadence.Management.TestPorts

# Management's own operational event vocabularies (Cadence.Platform.OperationalEvents.Contracts.Vocabulary).
config :cadence_platform,
  operational_event_vocabularies: [
    Cadence.Workspace.DashboardDefinitions.Contracts.OperationalEvents,
    Cadence.Models.Catalog.Contracts.OperationalEvents,
    Cadence.DataConnections.DataSources.Contracts.OperationalEvents,
    Cadence.GroundNetwork.ProviderAudit.Contracts.OperationalEvents
  ]
