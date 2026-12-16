import Config

# The Control layer's own configuration. Platform's, Data's and Management's are imported by
# `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so a layer file never
# imports the layer below.

# The Control layer's durable job handlers, by job type (Cadence.Platform.Jobs.Handler). The root
# merges every layer's map in dependency order (Cadence.RootComposition.job_handlers/0).
config :cadence_control, :job_handlers, %{
  replay_telemetry_scope: {Cadence.Control.Replay, :execute_enqueued_run}
}

# Who guards a switch of a platform-wide data binding
# (Cadence.DataConnections.DataSourceWrites.Contracts.SwitchGuard): the Workspace's blast-radius check.
# The registration names a Control module, so it is set here, not in the area's own `layer.exs`.
config :cadence_data_connections, :switch_guard, Cadence.Control.PlatformBindings

# The QuestDB schema a managed QuestDB source is provisioned with
# (Cadence.DataConnections.DataSourceOperations.Contracts.QuestDBSchema): the telemetry store's.
config :cadence_data_connections, :questdb_schema, Cadence.Control.TelemetryProbes.QuestDBSchema

config :cadence_control,
  command_dispatcher: [
    enabled: true,
    safety_poll_interval_ms: 60_000,
    lane_safety_poll_interval_ms: 60_000
  ],
  command_verifier_scheduler: [enabled: true, safety_poll_interval_ms: 60_000]

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() == :test, do: import_config("test.exs")
