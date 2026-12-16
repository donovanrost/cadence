import Config

# The Data layer's own configuration: none of its own. The telemetry keys moved with the Telemetry
# area (`apps/cadence_telemetry/config/layer.exs`). Platform's is imported by `config.exs` (or the
# root's): a file is imported once per load (DEC-AM-2), so a layer file never imports the layer
# below.

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() == :test, do: import_config("test.exs")
