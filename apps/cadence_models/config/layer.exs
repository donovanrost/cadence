import Config

# The Models area's own configuration. Platform's is imported by `config.exs` (or the root's): a
# file is imported once per load (DEC-AM-2), so an area file never imports the one below.

# The Models area's durable job handlers, by job type (Cadence.Platform.Jobs.Handler). The root
# merges every app's map in dependency order (Cadence.RootComposition.job_handlers/0).
config :cadence_models, :job_handlers, %{
  catalog_import_run: {Cadence.Models.Catalog, :execute_enqueued_run}
}

# `:withdrawn_decisions` (Cadence.Models.MissionModels.Contracts.WithdrawnDecisions) names a module
# of the area that owns model promotion, so the root's composition block sets it (DEC-SP-4).

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
