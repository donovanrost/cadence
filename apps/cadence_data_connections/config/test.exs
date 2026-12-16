import Config

config :cadence_data_connections,
  data_source_probe_scheduler: [enabled?: false],
  data_sources: [persisted?: false, bootstrap_defaults?: false],
  data_source_health_events: [enabled?: false],
  data_source_watermark_events: [enabled?: false]

# The watermark coalescer's own timer cannot use a test's sandbox connection: tests flush through
# a watermark read or `WatermarkCoalescer.flush/0`.
config :cadence_data_connections, :source_watermark_coalescing, interval_ms: :infinity

# The QuestDB schema a managed source is provisioned with is the telemetry store's, which this app
# cannot see: its tests name a double. The root's config names the real one.
config :cadence_data_connections, :questdb_schema, Cadence.TestSupport.QuestDBSchemaDouble

# Ports a layer reads but a higher layer implements (DEC-SP-4): this app's tests name test doubles.
# The root's config names the real catalog and the full vocabulary list after this one.
config :cadence_platform, :extension_ports, Cadence.Platform.TestPorts

# The area's own operational event vocabularies (Cadence.Platform.OperationalEvents.Contracts.Vocabulary).
config :cadence_platform,
  operational_event_vocabularies: [
    Cadence.DataConnections.SourceState.Contracts.SourceStateEvents,
    Cadence.DataConnections.DataSources.Contracts.OperationalEvents
  ]

# The runtime plug-ins this app's tests run with (Cadence.MissionRuntime.Engine.Contracts.Plugin): the
# built-in families and this area's watermark plug-in, which starts the watermark coalescer. The
# root's config names the full list for the node (a registration that names downstream modules).
config :cadence_mission_runtime, :runtime_plugins, [
  Cadence.MissionRuntime.Capabilities.BuiltIns,
  Cadence.DataConnections.SourceWatermarks.Runtime.Plugin
]
