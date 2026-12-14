import Config

# The fleet read asks the durable history store every time in tests (the cache is tested on its own).
config :cadence_reads, durable_receipts_ttl_ms: 0

config :cadence_reads, data_sources: [persisted?: false, bootstrap_defaults?: false]

config :cadence_reads, dashboard_source_circuit_breaker: [enabled?: false]

# Ports and composition values a layer below reads but Reads implements (DEC-SP-4): this app's
# tests name Reads' own modules. The layers below set their own doubles and values first; the
# root's config names the real catalog after this one.
config :cadence_platform, :derived_point_catalog, Cadence.Reads.PointCatalog
config :cadence_control, :ephemeris_pairs, Cadence.Reads.Ephemeris.Pairs

config :cadence_management,
       :provider_delivery_generations,
       Cadence.Reads.ProviderDeliveryGenerations

# Reads owns the logical sources, so its tests resolve them from the real adapter policy; Data's
# registries sit behind the same double.
config :cadence_platform, :extension_ports, Cadence.Reads.TestPorts
