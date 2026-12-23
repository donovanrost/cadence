import Config

# The Attention area's own configuration. Platform's is imported by `config.exs` (or the root's): a
# file is imported once per load (DEC-AM-2), so an area file never imports the one below.
#
# Its keys, `:attention_sources`, `:attention_actors`, `:attention_directory` and the optional
# `:action_queue_failure_lookback_s`, name modules of the areas that own what they report, so the
# root's composition block sets them (DEC-SP-4): the area names no source.
#
# A load reads its sources in parallel (`Cadence.Attention.Issues.Run`): at most `source_concurrency`
# at once (one request must leave the rest of the database pool to others), each with
# `source_timeout_ms` to answer unless the source names its own `timeout_ms/0`.
config :cadence_attention, source_concurrency: 4, source_timeout_ms: 3_000

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
