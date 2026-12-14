import Config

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
