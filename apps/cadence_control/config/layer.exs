import Config

# The Control layer's own configuration. Platform's, Data's and Management's are imported by
# `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so a layer file never
# imports the layer below.

# Who guards a switch of a platform-wide data binding
# (Cadence.DataConnections.DataSourceWrites.Contracts.SwitchGuard): the Workspace's blast-radius check.
# The registration names a Control module, so it is set here, not in the area's own `layer.exs`.
config :cadence_data_connections, :switch_guard, Cadence.Control.PlatformBindings

config :cadence_control,
  command_dispatcher: [
    enabled: true,
    safety_poll_interval_ms: 60_000,
    lane_safety_poll_interval_ms: 60_000
  ],
  command_verifier_scheduler: [enabled: true, safety_poll_interval_ms: 60_000]

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() == :test, do: import_config("test.exs")
