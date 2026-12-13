import Config

if config_env() == :dev do
  if directory = System.get_env("CADENCE_DEV_DELIVERY_TLS_DIRECTORY") do
    config :cadence_simulator,
      delivery_tls_backend:
        {CadenceSimulator.Provider.DeliveryTLSFileBackend, :resolve,
         [Path.join(directory, "provider")]}
  end
end

if config_env() != :test do
  enabled? =
    System.get_env("CADENCE_SIMULATOR_HTTP_ENABLED", "false")
    |> String.downcase()
    |> then(&(&1 in ["1", "true", "yes", "on"]))

  admin_api_token = System.get_env("CADENCE_SIMULATOR_ADMIN_API_TOKEN")
  provider_api_token = System.get_env("CADENCE_SIMULATOR_PROVIDER_API_TOKEN")

  config :cadence_simulator,
    provider_http: [
      enabled: enabled?,
      ip: {127, 0, 0, 1},
      port: System.get_env("CADENCE_SIMULATOR_PORT", "4101") |> String.to_integer()
    ],
    provider_store: [
      path:
        System.get_env(
          "CADENCE_SIMULATOR_STORE_PATH",
          Path.expand("../../../var/cadence_simulator_provider.ets", __DIR__)
        )
    ],
    provider_defaults: [
      definitions_path: System.get_env("CADENCE_SIMULATOR_DEFINITIONS_PATH")
    ],
    provider_admin_api_token: admin_api_token,
    provider_api_token: provider_api_token
end

# #50: the test database and the per-run test values are shared by every project (S0 design 2.4).
if config_env() == :test do
  # runtime.exs cannot import_config: read the shared file and apply what it sets.
  for {app, opts} <-
        Config.Reader.read!(Path.expand("../../../config/test_partition.exs", __DIR__),
          env: :test
        ) do
    config app, opts
  end
end

if config_env() == :test do
  config :cadence_simulator, :provider_store,
    path:
      Path.join(
        System.tmp_dir!(),
        "cadence_simulator_provider_test_#{System.get_env("MIX_TEST_PARTITION", "0")}.ets"
      )
end
