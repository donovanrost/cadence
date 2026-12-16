import Config

# The Data layer's own configuration. Platform's is imported by `config.exs` (or the root's): a file
# is imported once per load (DEC-AM-2), so a layer file never imports the layer below.

# The Data layer's own durable job handlers, by job type (Cadence.Platform.Jobs.Handler). The
# root merges every layer's map in dependency order (Cadence.RootComposition.job_handlers/0).
config :cadence_data, :job_handlers, %{
  telemetry_latest_value_rebuild: {Cadence.Telemetry.Storage.LatestValues, :execute_enqueued_run},
  derived_telemetry_evaluation: {Cadence.Telemetry.DerivedTelemetry, :execute_enqueued_run},
  derived_telemetry_latest_value_rebuild:
    {Cadence.Telemetry.DerivedTelemetry.LatestValues, :execute_enqueued_run},
  telemetry_limit_evaluation: {Cadence.Telemetry.Limits, :execute_enqueued_run},
  telemetry_latest_limit_state_refresh:
    {Cadence.Telemetry.Limits.LatestStates, :execute_enqueued_refresh_run},
  telemetry_latest_limit_state_rebuild:
    {Cadence.Telemetry.Limits.LatestStates, :execute_enqueued_run}
}

config :cadence_data,
  telemetry_current_value_store: [module: Cadence.Telemetry.Storage.CurrentValueStore.ETS],
  # QuestDB day-partition retention (#693; Cadence.Telemetry.Storage.Storage.QuestDB.Retention): partitions
  # wholly older than `retention_days` are dropped. One platform setting: the table is shared.
  telemetry_observation_retention: [enabled?: true, retention_days: 30],
  telemetry_storage: [
    writer: Cadence.Telemetry.Storage.Storage.Writers.QuestDB,
    realm: :flight,
    data_source_id: "managed_questdb_primary",
    binding_id: "default_flight_telemetry"
  ],
  telemetry_history_store: [
    module: Cadence.Telemetry.Storage.HistoryStore.QuestDB,
    realm: :flight,
    data_source_id: "managed_questdb_primary"
  ]

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
