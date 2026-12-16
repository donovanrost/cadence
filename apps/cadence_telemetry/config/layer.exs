import Config

# The Telemetry area's own configuration. Platform's and the areas below it are imported by
# `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so an area file never
# imports the one below.

# The area's durable job handlers, by job type (Cadence.Platform.Jobs.Handler). The root merges
# every area's map in dependency order (Cadence.RootComposition.job_handlers/0).
config :cadence_telemetry, :job_handlers, %{
  telemetry_latest_value_rebuild: {Cadence.Telemetry.Storage.LatestValues, :execute_enqueued_run},
  derived_telemetry_evaluation: {Cadence.Telemetry.DerivedTelemetry, :execute_enqueued_run},
  derived_telemetry_latest_value_rebuild:
    {Cadence.Telemetry.DerivedTelemetry.LatestValues, :execute_enqueued_run},
  telemetry_limit_evaluation: {Cadence.Telemetry.Limits, :execute_enqueued_run},
  telemetry_latest_limit_state_refresh:
    {Cadence.Telemetry.Limits.LatestStates, :execute_enqueued_refresh_run},
  telemetry_latest_limit_state_rebuild:
    {Cadence.Telemetry.Limits.LatestStates, :execute_enqueued_run},
  replay_telemetry_scope: {Cadence.Telemetry.ReplayRuns, :execute_enqueued_run}
}

config :cadence_telemetry,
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

# The Fleet area's registrations whose implementation is Telemetry's (Fleet reads the ports,
# `config :cadence_fleet`; the root's composition block sets them again for the node):
config :cadence_fleet,
  # Application definitions (Cadence.Fleet.Applications.Contracts.DefinitionSource): the telemetry
  # decommutation application.
  application_definitions: [Cadence.Telemetry.TelemetryDecom],
  # Application inputs (Cadence.Fleet.Applications.Contracts.InputSource): the packet bindings.
  application_input_sources: [Cadence.Telemetry.PacketBindingInputs]

# The mission's catalog points for the derived_telemetry and limit-definition kinds' checks
# (Cadence.Telemetry.DerivedPointIds): the point catalog, a read feature the two kinds do not
# reference themselves.
config :cadence_telemetry, :derived_point_catalog, Cadence.Telemetry.PointCatalog

# The QuestDB schema a managed QuestDB source is provisioned with
# (Cadence.DataConnections.DataSourceOperations.Contracts.QuestDBSchema): the telemetry store's.
config :cadence_data_connections, :questdb_schema, Cadence.Telemetry.Probes.QuestDBSchema

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
