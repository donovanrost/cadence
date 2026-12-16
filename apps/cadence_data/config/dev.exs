import Config

# The dev store keeps two days of observations: Cadence's own retention job now drops the rest.
config :cadence_data, :telemetry_observation_retention, enabled?: true, retention_days: 2
