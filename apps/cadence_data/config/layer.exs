import Config

# The Data layer's own configuration. Platform's is imported by `config.exs` (or the root's): a file
# is imported once per load (DEC-AM-2), so a layer file never imports the layer below.

# The Data layer's own durable job handlers, by job type (Cadence.Platform.Jobs.Handler). The
# root merges every layer's map in dependency order (Cadence.RootComposition.job_handlers/0).
config :cadence_data, :job_handlers, %{
  telemetry_latest_value_rebuild: {Cadence.Data.Telemetry.LatestValues, :execute_enqueued_run},
  derived_telemetry_evaluation: {Cadence.Data.DerivedTelemetry, :execute_enqueued_run},
  derived_telemetry_latest_value_rebuild:
    {Cadence.Data.DerivedTelemetry.LatestValues, :execute_enqueued_run},
  telemetry_limit_evaluation: {Cadence.Data.Limits, :execute_enqueued_run},
  telemetry_latest_limit_state_refresh:
    {Cadence.Data.Limits.LatestStates, :execute_enqueued_refresh_run},
  telemetry_latest_limit_state_rebuild: {Cadence.Data.Limits.LatestStates, :execute_enqueued_run}
}

# The runtime plug-ins (Cadence.MissionRuntime.Engine.Contracts.Plugin): what each area contributes to the
# Mission runtime. The deployment supplies the list; the engine names no family. The order is the
# order the output sinks run in: telemetry storage, source watermarks, semantic observations. After the
# extraction the root's composition block supplies it.
config :cadence_data, :runtime_plugins, [
  Cadence.MissionRuntime.Capabilities.BuiltIns,
  Cadence.Data.Telemetry.Runtime.Plugin,
  Cadence.Data.SourceWatermarks.Runtime.Plugin,
  Cadence.Data.Semantics.Runtime.Plugin,
  Cadence.Data.Commanding.Runtime.Plugin
]

# os_mon runs for disksup only: the ingress journal reads its own disk on demand
# (Cadence.MissionRuntime.IngressJournal.Volume, ux U66). No cpu/mem/os supervisors; its periodic check is
# hourly and its almost-full alarm threshold is 100 %, so it never raises alarms of its own.
config :os_mon,
  start_cpu_sup: false,
  start_memsup: false,
  start_os_sup: false,
  start_disksup: true,
  disk_space_check_interval: 60,
  disk_almost_full_threshold: 1.0

config :cadence_data,
  # On by default (DECISIONS #95): received bytes are journaled before processing. The off path
  # stays supported and tested (the :ingest_journal_matrix tag, CADENCE_TEST_INGRESS_JOURNAL=off).
  ingress_journal: [
    enabled?: true,
    base_path: Path.expand("../../../var/ingress_journal", __DIR__),
    max_bytes: 8 * 1_024 * 1_024 * 1_024,
    segment_bytes: 256 * 1_024 * 1_024,
    capture_record_bytes: 256 * 1_024,
    processing_max_batch_entries: 8,
    processing_max_batch_bytes: 2 * 1_024 * 1_024,
    durability: :sync,
    checkpoint_interval_ms: 250,
    consumers: [:processing, :archive]
  ],
  ingress_archive: [
    module: Cadence.MissionRuntime.IngressArchive.FileSystem,
    base_path: Path.expand("../../../var/ingress_archive", __DIR__),
    flush_interval_ms: 250,
    flush_count: 100
  ],
  ingress_archive_consumer: [
    required_completion: :durable,
    max_batch_entries: 128,
    max_batch_bytes: 8 * 1_024 * 1_024,
    max_dwell_ms: 25,
    retry_initial_ms: 50,
    retry_max_ms: 5_000
  ],
  protocol_record_archive: [
    module: Cadence.MissionRuntime.Protocol.RecordArchive.FileSystem,
    base_path: Path.expand("../../../var/protocol_record_archive", __DIR__),
    flush_interval_ms: 250,
    flush_count: 250
  ],
  telemetry_current_value_store: [module: Cadence.Data.Telemetry.CurrentValueStore.ETS],
  # QuestDB day-partition retention (#693; Cadence.Data.Telemetry.Storage.QuestDB.Retention): partitions
  # wholly older than `retention_days` are dropped. One platform setting: the table is shared.
  telemetry_observation_retention: [enabled?: true, retention_days: 30],
  telemetry_storage: [
    writer: Cadence.Data.Telemetry.Storage.Writers.QuestDB,
    realm: :flight,
    data_source_id: "managed_questdb_primary",
    binding_id: "default_flight_telemetry"
  ],
  telemetry_history_store: [
    module: Cadence.Data.Telemetry.HistoryStore.QuestDB,
    realm: :flight,
    data_source_id: "managed_questdb_primary"
  ],
  data_source_health_events: [
    enabled?: true,
    freshness: [
      default_max_age_ms: 300_000,
      managed_tsdb: [questdb: 60_000],
      byo_tsdb: [questdb: 300_000],
      projection: [postgres_projection: 300_000]
    ]
  ],
  data_source_watermark_events: [
    enabled?: true
  ]

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
