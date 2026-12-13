import Config

config :opentelemetry, traces_exporter: :none

# The one repo. Its telemetry prefix stays [:cadence, :repo] (repo tracing and the metric catalog
# attach to those names).
config :cadence_platform, Cadence.Platform.Repo, telemetry_prefix: [:cadence, :repo]

config :cadence_platform,
  ecto_repos: [Cadence.Platform.Repo],
  start_background_jobs: true,
  background_jobs: [
    safety_poll_interval_ms: 60_000,
    max_concurrency: 4
  ],
  # Retention for the tables nothing else cleans (#694; Cadence.Platform.Retention): chunk size,
  # pause, budget and interval are its defaults; the archives follow the observation retention.
  retention: [enabled?: true],
  environment_admin: [enabled: false]

config :logger, :default_formatter,
  metadata: [
    :request_id,
    :otel_trace_id,
    :otel_span_id,
    :cadence_event,
    :mission_id,
    :partition_id,
    :generation,
    :duration_ms,
    :status,
    :spacecraft_id,
    :source_endpoint_id,
    :realized_contact_id,
    :path_id,
    :provider_binding_id,
    :journal_stream_id,
    :transport_session_id,
    :previous_transport_session_id,
    :error_class
  ]

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
