import Config

# The Data connections area's own configuration. Platform's and the Mission runtime's are imported
# by `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so an area file
# never imports the one below.

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() == :test, do: import_config("test.exs")
