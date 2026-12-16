import Config

# The Commanding area's own configuration. Platform's and the areas below it are imported by
# `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so an area file never
# imports the one below.

# The command dispatcher and the verifier scheduler (`Cadence.Commanding.Supervisor.Composition`):
# a lane's safety poll and the verifier's. `enabled: false` leaves the process out.
config :cadence_commanding,
  command_dispatcher: [
    enabled: true,
    safety_poll_interval_ms: 60_000,
    lane_safety_poll_interval_ms: 60_000
  ],
  command_verifier_scheduler: [enabled: true, safety_poll_interval_ms: 60_000]

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() == :test, do: import_config("test.exs")
