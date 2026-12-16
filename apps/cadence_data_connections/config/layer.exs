import Config

# The Data connections area's own configuration. Platform's and the Mission runtime's are imported
# by `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so an area file
# never imports the one below.

# The area's durable job handlers, by job type (Cadence.Platform.Jobs.Handler). The root merges every
# app's map in dependency order (Cadence.RootComposition.job_handlers/0); the node captures the
# policy of these two at boot (Cadence.DataConnections.DataSourceOperations.job_handlers/1).
config :cadence_data_connections, :job_handlers, %{
  managed_questdb_provisioning:
    {Cadence.DataConnections.DataSourceOperations.ManagedQuestDBProvisioningJobs,
     :execute_enqueued_run},
  tsdb_backend_lifecycle:
    {Cadence.DataConnections.DataSourceOperations.TSDBBackendLifecycleJobs, :execute_enqueued_run}
}

# `:switch_guard` (Cadence.DataConnections.DataSourceWrites.Contracts.SwitchGuard) and
# `:questdb_schema` (Cadence.DataConnections.DataSourceOperations.Contracts.QuestDBSchema) name
# modules of areas downstream of this one, so the root's composition block sets them (DEC-SP-4).

config :cadence_data_connections,
  data_source_probe_scheduler: [
    enabled?: true,
    interval_ms: 60_000,
    max_concurrency: 4,
    probe_timeout_ms: 5_000
  ],
  # Persisted data bindings and the default managed sources the root creates after it starts.
  data_sources: [
    persisted?: true,
    bootstrap_defaults?: true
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
if config_env() == :test, do: import_config("test.exs")
