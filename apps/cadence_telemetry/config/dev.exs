import Config

# The dev store keeps two days of observations: Cadence's own retention job now drops the rest.
config :cadence_telemetry, :telemetry_observation_retention, enabled?: true, retention_days: 2
