import Config

# The Attention area's own configuration. Platform's is imported by `config.exs` (or the root's): a
# file is imported once per load (DEC-AM-2), so an area file never imports the one below.
#
# Its keys, `:attention_sources`, `:attention_actors`, `:attention_directory` and the optional
# `:action_queue_failure_lookback_s`, name modules of the areas that own what they report, so the
# root's composition block sets them (DEC-SP-4): the area names no source.

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
