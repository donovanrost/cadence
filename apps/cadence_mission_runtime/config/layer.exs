import Config

# The Mission runtime's own configuration. Platform's is imported by `config.exs` (or the root's): a
# file is imported once per load (DEC-AM-2), so an area file never imports the one below.

# The runtime plug-ins (Cadence.MissionRuntime.Engine.Contracts.Plugin): what each area contributes to the
# Mission runtime. The deployment supplies the list; the engine names no family. The order is the
# order the output sinks run in: telemetry storage, source watermarks, semantic observations. The
# runtime itself brings the built-in capability families; the root's composition block names the rest.
config :cadence_mission_runtime, :runtime_plugins, [Cadence.MissionRuntime.Capabilities.BuiltIns]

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

config :cadence_mission_runtime,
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
  ]

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
