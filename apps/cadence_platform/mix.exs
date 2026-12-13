defmodule CadencePlatform.MixProject do
  use Mix.Project

  alias Mix.Tasks.Test, as: TestTask

  def project do
    [
      app: :cadence_platform,
      workspace: workspace(),
      version: "0.1.0",
      elixirc_paths: elixirc_paths(Mix.env()),
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases()
    ]
  end

  # db.setup.test only ever means the test database; run bare, it would create and migrate
  # the dev database instead.
  def cli do
    [preferred_envs: ["db.setup.test": :test]]
  end

  # The Platform layer starts first and needs nothing above it (ADR-025 section 2).
  def application do
    [
      extra_applications: [:logger, :crypto, :public_key],
      mod: {Cadence.Platform.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp workspace do
    [
      tags: [{:layer, :platform}],
      affected_by: ["../../mix.exs", "../../.workspace.exs"]
    ]
  end

  # Libraries and hex packages only: nothing from a layer above (ADR-025 section 2).
  defp deps do
    [
      {:cadence_boundary, path: "../../packages/cadence_boundary"},
      # Libraries the Platform test support builds fixtures with; production code names none.
      {:cadence_catalog,
       path: "../../packages/cadence_catalog", env: Mix.env(), only: :test, override: true},
      {:cadence_flight_types, path: "../../packages/cadence_flight_types", only: :test},
      {:cadence_semantics, path: "../../packages/cadence_semantics", only: :test},
      {:ecto_sql, "~> 3.13"},
      # grpcbox currently constrains gproc to 1.2.x, which does not compile cleanly on OTP 29.
      {:gproc, "~> 1.3", override: true},
      {:jason, "~> 1.4"},
      {:opentelemetry, "~> 1.7"},
      {:opentelemetry_api, "~> 1.5"},
      {:opentelemetry_ecto, "~> 1.2"},
      {:opentelemetry_exporter, "~> 1.10"},
      {:phoenix_pubsub, "~> 2.2"},
      {:postgrex, ">= 0.0.0"},
      {:req, "~> 0.5"},
      {:yaml_elixir, "~> 2.12"}
    ]
  end

  defp aliases do
    [
      "db.setup.test": ["ecto.create --quiet", "cadence.db.migrate --quiet"],
      test: [&run_tests/1]
    ]
  end

  defp run_tests(args) do
    Mix.Task.run("db.setup.test")
    TestTask.run(args)
  end
end
