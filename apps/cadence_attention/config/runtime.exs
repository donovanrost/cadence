import Config

# The test database and the per-run test values (#50) are shared by every project.
if config_env() == :test do
  # runtime.exs cannot import_config: read the shared file and apply what it sets.
  for {app, opts} <-
        Config.Reader.read!(Path.expand("../../../config/test_partition.exs", __DIR__),
          env: :test
        ) do
    config app, opts
  end
end
