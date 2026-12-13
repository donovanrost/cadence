import Config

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
config :cadence_platform, :extension_ports, Cadence.Data.TestPorts

# Data reads the session policy and Management reads five values whose modules Control owns.
config :cadence_data, :uplink_session_policy, Cadence.Control.UplinkQualification.Session
config :cadence_management, :spacecraft_traffic, Cadence.Control.Configuration.SpacecraftTraffic
config :cadence_management, :scid_sharing, Cadence.Control.Configuration.ScidSharing
config :cadence_management, :config_users, Cadence.Control.Configuration.ConfigUsers
config :cadence_management, :withdrawn_decisions, Cadence.Control.ModelPromotion.WithdrawnPins
config :cadence_management, :configuration_generation, Cadence.Control.Configuration.Generation

# Management's change-set kinds with Control's two among them, in application order.
config :cadence_management,
  configuration_kinds: [
    Cadence.Management.GroundStations.ConfigKinds.GroundStation,
    Cadence.Management.Comms.ConfigKinds.Transport,
    Cadence.Management.SourceEndpoints.ConfigKind,
    Cadence.Management.Spacecraft.ConfigKinds.Spacecraft,
    Cadence.Management.Spacecraft.ConfigKinds.SpacecraftProfile,
    Cadence.Management.Spacecraft.ConfigKinds.SpacecraftOverride,
    Cadence.Management.Governance.DerivedTelemetryKind,
    Cadence.Control.Configuration.LimitDefinitionKind,
    Cadence.Control.Configuration.MonitoringPolicyKind,
    Cadence.Management.Comms.ConfigKinds.SpacecraftRoute,
    Cadence.Management.Comms.ConfigKinds.SpacecraftRoutes,
    Cadence.Management.Comms.ConfigKinds.FramingCompatibility,
    Cadence.Management.Spacecraft.ConfigKinds.CatalogCompatibility,
    Cadence.Management.Spacecraft.ConfigKinds.SwitchCompatibility,
    Cadence.Management.Spacecraft.ConfigKinds.ApidCompatibility
  ]

# The operational event vocabularies of Platform's three layers below Reads
# (Cadence.Platform.OperationalEvents.Contracts.Vocabulary).
config :cadence_platform,
  operational_event_vocabularies: [
    Cadence.Data.Runtime.Contracts.OperationalEvents,
    Cadence.Data.Runtime.Contracts.ManagedOperationalEvents,
    Cadence.Data.SourceState.Contracts.SourceStateEvents,
    Cadence.Management.Dashboards.Contracts.OperationalEvents,
    Cadence.Data.Runtime.Contracts.ObservableOperationalEvents,
    Cadence.Control.ActivationGenerations.Contracts.OperationalEvents,
    Cadence.Management.Catalog.Contracts.OperationalEvents,
    Cadence.Control.Contacts.Contracts.OperationalEvents,
    Cadence.Management.DataSources.Contracts.OperationalEvents,
    Cadence.Management.ProviderAudit.Contracts.OperationalEvents,
    Cadence.Data.Limits.Contracts.OperationalEvents,
    Cadence.Data.Telemetry.Contracts.OperationalEvents
  ]
