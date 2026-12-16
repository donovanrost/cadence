import Config

# A relay's hand-off retries for minutes in production (#1190); a test waits for fractions of a second.
config :cadence_mission_runtime, :relay_handoff,
  attempt_timeout_ms: 1_000,
  window_ms: 400,
  backoff_initial_ms: 50,
  backoff_max_ms: 100,
  cooldown_ms: 1_000

# No disksup under test: the host's own disk would raise the journal-disk item and start early
# reclaims in every suite. Tests give the reading themselves (Cadence.MissionRuntime.IngressJournal.Volume).
config :os_mon, start_disksup: false

# The journal is on by default (DECISIONS #95, config.exs). CADENCE_TEST_INGRESS_JOURNAL=off runs the
# suite with it off, the still-supported path; CI reruns the :ingest_journal_matrix tests that way.
config :cadence_mission_runtime,
  ingress_journal: [
    enabled?: System.get_env("CADENCE_TEST_INGRESS_JOURNAL", "on") != "off",
    # base_path is per OS process and partition: set in runtime.exs (#50).
    max_bytes: 64 * 1_024 * 1_024,
    segment_bytes: 1 * 1_024 * 1_024,
    capture_record_bytes: 256 * 1_024,
    processing_max_batch_entries: 1,
    processing_max_batch_bytes: 256 * 1_024,
    durability: :page_cache,
    checkpoint_interval_ms: 25,
    consumers: [:processing, :archive]
  ]

config :cadence_mission_runtime,
  ingress_archive: [module: Cadence.MissionRuntime.IngressArchive.Postgres]

config :cadence_mission_runtime,
  protocol_record_archive: [module: Cadence.MissionRuntime.Protocol.RecordArchive.Postgres]

# Ports a layer reads but a higher layer implements (DEC-SP-4): this app's tests name test doubles.
# The root's config names the real catalog and the full vocabulary list after this one.
config :cadence_platform, :extension_ports, Cadence.Platform.TestPorts

# The Mission runtime's own operational event vocabularies
# (Cadence.Platform.OperationalEvents.Contracts.Vocabulary).
config :cadence_platform,
  operational_event_vocabularies: [
    Cadence.MissionRuntime.Engine.Contracts.OperationalEvents,
    Cadence.MissionRuntime.Engine.Contracts.ManagedOperationalEvents,
    Cadence.MissionRuntime.Engine.Contracts.ObservableOperationalEvents
  ]
