import Config

# The fleet read asks the durable history store every time in tests (the cache is tested on its own).
config :cadence, durable_receipts_ttl_ms: 0

config :cadence, data_sources: [persisted?: false, bootstrap_defaults?: false]

config :cadence, dashboard_source_circuit_breaker: [enabled?: false]
