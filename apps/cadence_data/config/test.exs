import Config

# The runtime plug-ins this app's tests run with (Cadence.MissionRuntime.Engine.Contracts.Plugin): the
# Mission runtime brings the built-in families; the plug-ins of this layer follow, in sink order. The
# root's config names the same list for the node (a registration that names a downstream module).
config :cadence_mission_runtime, :runtime_plugins, [
  Cadence.MissionRuntime.Capabilities.BuiltIns,
  Cadence.Data.Telemetry.Runtime.Plugin,
  Cadence.DataConnections.SourceWatermarks.Runtime.Plugin,
  Cadence.Data.Semantics.Runtime.Plugin,
  Cadence.Data.Commanding.Runtime.Plugin
]

config :cadence_data,
  telemetry_current_value_store: [module: Cadence.Data.Telemetry.CurrentValueStore.Postgres]

config :cadence_data,
  telemetry_storage: [
    # The Postgres read model, except while a test turns on an outage (DECISIONS #71).
    writer: Cadence.OutageTelemetryWriter,
    organization_id: "org-test",
    realm: :flight,
    data_source_id: "managed_questdb_primary",
    binding_id: "default_flight_telemetry"
  ]

config :cadence_data,
  telemetry_history_store: [module: Cadence.Data.Telemetry.HistoryStore.Postgres]

config :cadence_data, data_source_health_events: [enabled?: false]
config :cadence_data, data_source_watermark_events: [enabled?: false]

# No QuestDB in tests: the retention job is exercised with an injected `exec_fun`.
config :cadence_data, :telemetry_observation_retention, enabled?: false

# The watermark coalescer's own timer cannot use a test's sandbox connection: tests flush through
# a watermark read or `WatermarkCoalescer.flush/0`.
config :cadence_data, :source_watermark_coalescing, interval_ms: :infinity

# Ports a layer reads but a higher layer implements (DEC-SP-4): this app's tests name test doubles.
# The root's config names the real catalog and the full vocabulary list after this one.
config :cadence_platform, :extension_ports, Cadence.Platform.TestPorts

# Data's own operational event vocabularies (Cadence.Platform.OperationalEvents.Contracts.Vocabulary).
config :cadence_platform,
  operational_event_vocabularies: [
    Cadence.MissionRuntime.Engine.Contracts.OperationalEvents,
    Cadence.MissionRuntime.Engine.Contracts.ManagedOperationalEvents,
    Cadence.DataConnections.SourceState.Contracts.SourceStateEvents,
    Cadence.MissionRuntime.Engine.Contracts.ObservableOperationalEvents,
    Cadence.Data.Limits.Contracts.OperationalEvents,
    Cadence.Data.Telemetry.Contracts.OperationalEvents
  ]
