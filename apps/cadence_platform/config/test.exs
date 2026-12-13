import Config

config :cadence_platform, Cadence.Platform.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  # The database name is runtime config (runtime.exs, #50): the stack and the partition are in it,
  # so compile-time config stays stable and switching MIX_TEST_PARTITION doesn't recompile the app.
  database: "cadence_test_platform",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2,
  queue_target: 5_000,
  queue_interval: 10_000

config :cadence_platform, start_background_jobs: false

config :cadence_platform, :event_bus,
  delivery: :sync,
  before_notify: {Ecto.Adapters.SQL.Sandbox, :allow, [Cadence.Platform.Repo]}

config :cadence_platform, provider_local_credentials: [enabled: true]
config :cadence_platform, password_hash_iterations: 1_000

# Env-backed credentials (local only): variable names any organization may use here, beyond its
# own CADENCE_TENANT_<ORG>_ prefix (EnvBackend, api-ops 11-15). Anything else is refused on save
# and on resolve.
config :cadence_platform, :env_credentials,
  allow: [
    "EARENDIL_DEMO_PROVIDER_TOKEN",
    "CADENCE_PROVIDER_ACCOUNT_TOKEN",
    "PROVIDER_TEST_TOKEN",
    "CADENCE_PROVIDER_TEST_TOKEN"
  ],
  allow_prefixes: ["CADENCE_TEST_"]

# Retention sweepers (#694) are exercised directly in their tests: no timers in the suite.
config :cadence_platform, :retention, enabled?: false

config :logger, level: :warning
