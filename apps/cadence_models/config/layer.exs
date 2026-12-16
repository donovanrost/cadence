import Config

# The Models area's own configuration. Platform's is imported by `config.exs` (or the root's): a
# file is imported once per load (DEC-AM-2), so an area file never imports the one below.

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
