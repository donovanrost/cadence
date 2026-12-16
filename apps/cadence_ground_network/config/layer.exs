import Config

# The Ground network area's own configuration. Platform's and the areas below it are imported by
# `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so an area file never
# imports the one below.

# The area's durable job handlers, by job type (Cadence.Platform.Jobs.Handler). The root merges
# every app's map in dependency order (Cadence.RootComposition.job_handlers/0).
config :cadence_ground_network, :job_handlers, %{
  pass_prediction: {Cadence.GroundNetwork.PassPrediction, :execute_enqueued_run},
  ephemeris_upload: {Cadence.GroundNetwork.Providers.EphemerisUploads, :execute_enqueued_run}
}

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
