import Config

# The runtime plug-ins this app's tests run with (Cadence.MissionRuntime.Engine.Contracts.Plugin): the
# Mission runtime brings the built-in families; the plug-ins of this area and Data connections follow,
# in sink order. The root's config names the same list, with Commanding's plug-in, for the node (a
# registration that names a downstream module).
config :cadence_mission_runtime, :runtime_plugins, [
  Cadence.MissionRuntime.Capabilities.BuiltIns,
  Cadence.Telemetry.Storage.Runtime.Plugin,
  Cadence.DataConnections.SourceWatermarks.Runtime.Plugin,
  Cadence.Telemetry.Semantics.Runtime.Plugin
]

config :cadence_telemetry,
  telemetry_current_value_store: [module: Cadence.Telemetry.Storage.CurrentValueStore.Postgres]

config :cadence_telemetry,
  telemetry_storage: [
    # The Postgres read model, except while a test turns on an outage (DECISIONS #71).
    writer: Cadence.OutageTelemetryWriter,
    organization_id: "org-test",
    realm: :flight,
    data_source_id: "managed_questdb_primary",
    binding_id: "default_flight_telemetry"
  ]

config :cadence_telemetry,
  telemetry_history_store: [module: Cadence.Telemetry.Storage.HistoryStore.Postgres]

# The fleet read asks the durable history store every time in tests (the cache is tested on its own).
config :cadence_telemetry, durable_receipts_ttl_ms: 0

# No QuestDB in tests: the retention job is exercised with an injected `exec_fun`.
config :cadence_telemetry, :telemetry_observation_retention, enabled?: false

# Ports a layer reads but a higher layer implements (DEC-SP-4): this app's tests name test doubles.
# The root's config names the real catalog and the full vocabulary list after this one.
config :cadence_platform, :extension_ports, Cadence.Platform.TestPorts

# The operational event vocabularies this app's tests register with the store
# (Cadence.Platform.OperationalEvents.Contracts.Vocabulary): the areas below and this area's own.
config :cadence_platform,
  operational_event_vocabularies: [
    Cadence.MissionRuntime.Engine.Contracts.OperationalEvents,
    Cadence.MissionRuntime.Engine.Contracts.ManagedOperationalEvents,
    Cadence.DataConnections.SourceState.Contracts.SourceStateEvents,
    Cadence.MissionRuntime.Engine.Contracts.ObservableOperationalEvents,
    Cadence.Fleet.ActivationGenerations.Contracts.OperationalEvents,
    Cadence.Models.Catalog.Contracts.OperationalEvents,
    Cadence.DataConnections.DataSources.Contracts.OperationalEvents,
    Cadence.Telemetry.Limits.Contracts.OperationalEvents,
    Cadence.Telemetry.Storage.Contracts.OperationalEvents
  ]

# What takes part in a mission's activation and what hears its generations, as the root composes
# them (apps/cadence/config/config.exs) without the other areas' parts: this app's tests drive
# the monitoring and derived-telemetry kinds through Fleet's change sets.
config :cadence_fleet,
  activation_participants: [
    Cadence.Fleet.ChangeSets.FleetParticipant,
    Cadence.Telemetry.Monitoring.ActivationParticipant
  ],
  generation_observers: [Cadence.Telemetry.AlarmActions.GenerationObserver],
  application_status_providers: %{
    "cadence.telemetry_decom.status" => Cadence.Telemetry.TelemetryDecomViews.Status
  }

# The attention sources this area owns, as the root composes them without the other areas'.
config :cadence_attention,
  attention_sources: [
    Cadence.Telemetry.RelayRefusalAttention,
    Cadence.Telemetry.AlarmEpisodes.QueueSource,
    Cadence.Telemetry.MonitoredParameters.QueueSource
  ]
