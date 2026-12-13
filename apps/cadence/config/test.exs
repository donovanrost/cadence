import Config

config :cadence, :opportunity_capability_secret, "cadence-test-opportunity-capability-secret-2026"

config :cadence, control_supervisor: [start_mission_recovery?: false]

config :cadence, contact_scheduler: [enabled: false]
config :cadence, contact_scheduler_global_safety: [enabled: false]
config :cadence, provider_reservation_reconciler: [enabled: false]
config :cadence, provider_event_ingestion: [enabled: false]
config :cadence, command_dispatcher: [enabled: false]
config :cadence, command_verifier_scheduler: [enabled: false]

# The fleet read asks the durable history store every time in tests (the cache is tested on its own).
config :cadence, durable_receipts_ttl_ms: 0

config :cadence, data_sources: [persisted?: false, bootstrap_defaults?: false]

config :cadence, dashboard_source_circuit_breaker: [enabled?: false]
config :cadence, data_source_probe_scheduler: [enabled?: false]

# Provider HTTP calls refuse private and reserved networks (OutboundGuard, api-ops 11-15); this
# environment allows loopback only, for the local simulator. Production allows nothing extra.
config :cadence, :provider_outbound,
  allow: ["127.0.0.1/32", "::1/128"],
  # The suite's fake provider hosts (*.test) resolve to loopback; answers are still checked.
  resolver: {Cadence.TestSupport.ProviderHosts, :resolve}

# The daily predicted-pass runs are exercised directly (PredictedPasses.daily/1).
config :cadence, :pass_prediction_maintenance, enabled?: false
config :cadence, :ephemeris_upload_retries, enabled?: false

# #447: a binding set that cannot be stored as membership falls back to rows in production, with
# an error log and a count; under test it raises, so no suite passes through a fallback unseen. The
# tests of the fallback itself turn this off for their own run.
config :cadence, :binding_set_storage_raise_on_fallback, true

# #447: every binding set a test persists is read back and compared with its rows-form expansion
# (the expansion before membership storage), in every path's suite.
config :cadence, :binding_set_storage_verifier, Cadence.TestSupport.BindingSetEquivalence
