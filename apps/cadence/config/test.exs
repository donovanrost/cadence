import Config

# A relay's hand-off retries for minutes in production (#1190); a test waits for fractions of a second.
config :cadence, :relay_handoff,
  attempt_timeout_ms: 1_000,
  window_ms: 400,
  backoff_initial_ms: 50,
  backoff_max_ms: 100,
  cooldown_ms: 1_000

config :cadence, :opportunity_capability_secret, "cadence-test-opportunity-capability-secret-2026"

# No disksup under test: the host's own disk would raise the journal-disk item and start early
# reclaims in every suite. Tests give the reading themselves (Cadence.Data.IngressJournal.Volume).
config :os_mon, start_disksup: false

config :cadence, control_supervisor: [start_mission_recovery?: false]

config :cadence, contact_scheduler: [enabled: false]
config :cadence, contact_scheduler_global_safety: [enabled: false]
config :cadence, provider_reservation_reconciler: [enabled: false]
config :cadence, provider_event_ingestion: [enabled: false]
config :cadence, command_dispatcher: [enabled: false]
config :cadence, command_verifier_scheduler: [enabled: false]

# The journal is on by default (DECISIONS #95, config.exs). CADENCE_TEST_INGRESS_JOURNAL=off runs the
# suite with it off, the still-supported path; CI reruns the :ingest_journal_matrix tests that way.
config :cadence,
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

config :cadence, ingress_archive: [module: Cadence.Data.IngressArchive.Postgres]
config :cadence, protocol_record_archive: [module: Cadence.Data.Protocol.RecordArchive.Postgres]

config :cadence,
  telemetry_current_value_store: [module: Cadence.Data.Telemetry.CurrentValueStore.Postgres]

# The fleet read asks the durable history store every time in tests (the cache is tested on its own).
config :cadence, durable_receipts_ttl_ms: 0

config :cadence,
  telemetry_storage: [
    # The Postgres read model, except while a test turns on an outage (DECISIONS #71).
    writer: Cadence.OutageTelemetryWriter,
    organization_id: "org-test",
    realm: :flight,
    data_source_id: "managed_questdb_primary",
    binding_id: "default_flight_telemetry"
  ]

config :cadence, telemetry_history_store: [module: Cadence.Data.Telemetry.HistoryStore.Postgres]

config :cadence, data_sources: [persisted?: false, bootstrap_defaults?: false]

config :cadence, dashboard_source_circuit_breaker: [enabled?: false]
config :cadence, data_source_health_events: [enabled?: false]
config :cadence, data_source_probe_scheduler: [enabled?: false]
config :cadence, data_source_watermark_events: [enabled?: false]

# No QuestDB in tests: the retention job is exercised with an injected `exec_fun`.
config :cadence, :telemetry_observation_retention, enabled?: false

# Provider HTTP calls refuse private and reserved networks (OutboundGuard, api-ops 11-15); this
# environment allows loopback only, for the local simulator. Production allows nothing extra.
config :cadence, :provider_outbound,
  allow: ["127.0.0.1/32", "::1/128"],
  # The suite's fake provider hosts (*.test) resolve to loopback; answers are still checked.
  resolver: {Cadence.TestSupport.ProviderHosts, :resolve}

# The daily predicted-pass runs are exercised directly (PredictedPasses.daily/1).
config :cadence, :pass_prediction_maintenance, enabled?: false
config :cadence, :ephemeris_upload_retries, enabled?: false

# The watermark coalescer's own timer cannot use a test's sandbox connection: tests flush through
# a watermark read or `WatermarkCoalescer.flush/0`.
config :cadence, :source_watermark_coalescing, interval_ms: :infinity

# #447: a binding set that cannot be stored as membership falls back to rows in production, with
# an error log and a count; under test it raises, so no suite passes through a fallback unseen. The
# tests of the fallback itself turn this off for their own run.
config :cadence, :binding_set_storage_raise_on_fallback, true

# #447: every binding set a test persists is read back and compared with its rows-form expansion
# (the expansion before membership storage), in every path's suite.
config :cadence, :binding_set_storage_verifier, Cadence.TestSupport.BindingSetEquivalence
