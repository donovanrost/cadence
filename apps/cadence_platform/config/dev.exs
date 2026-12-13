import Config

config :cadence_platform, provider_local_credentials: [enabled: true]

config :cadence_platform, Cadence.Platform.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: System.get_env("CADENCE_DEV_DATABASE", "cadence_dev"),
  show_sensitive_data_on_connection_error: true,
  stacktrace: true,
  pool_size: 10

# Env-backed credentials (local only): variable names any organization may use here, beyond its
# own CADENCE_TENANT_<ORG>_ prefix (EnvBackend, api-ops 11-15). Anything else is refused on save
# and on resolve.
config :cadence_platform, :env_credentials,
  allow: ["EARENDIL_DEMO_PROVIDER_TOKEN"],
  allow_prefixes: []
