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

# The two statements that join the tables of several features of the area are read features; a
# non-read feature reaches them through a documented port (DEC-SP-4), registered here because both
# ends are this area's: the provider ephemeris pairs (`Ephemeris.Contracts.Pairs`) and the delivery
# listener's certificate generations (`ProviderDeliveryCredentials.Contracts.Generations`).
config :cadence_ground_network, :ephemeris_pairs, Cadence.GroundNetwork.EphemerisViews.Pairs

config :cadence_ground_network,
       :provider_delivery_generations,
       Cadence.GroundNetwork.ProviderDeliveryGenerations

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
