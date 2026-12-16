import Config

# The Control layer's own configuration. Platform's, Data's and Management's are imported by
# `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so a layer file never
# imports the layer below.

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() == :test, do: import_config("test.exs")
