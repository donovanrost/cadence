defmodule CadenceModels.MixProject do
  use Mix.Project

  alias Mix.Tasks.Test, as: TestTask

  def project do
    [
      app: :cadence_models,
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

  # The Models area (ADR-026): the catalog of what a spacecraft is made of and the mission models
  # authored over it. It starts after Platform and names no other area; `Models.Application` starts
  # its revision-plan cache.
  def application do
    [
      extra_applications: [:logger, :ssl, :crypto],
      mod: {Cadence.Models.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp workspace do
    [
      tags: [{:layer, :area}, {:area, :models}],
      affected_by: ["../../mix.exs", "../../.workspace.exs"]
    ]
  end

  # Platform and the libraries only: the Models area depends on no other area (X0 design 2.3).
  defp deps do
    [
      {:cadence_boundary, path: "../../packages/cadence_boundary"},
      {:cadence_capabilities, path: "../../packages/cadence_capabilities"},
      {:cadence_contributions, path: "../../packages/cadence_contributions"},
      # override: the libraries depend on it too, and a dependency's own Mix.env() is :prod.
      {:cadence_catalog, path: "../../packages/cadence_catalog", env: Mix.env(), override: true},
      {:cadence_flight_types, path: "../../packages/cadence_flight_types"},
      {:cadence_platform, path: "../cadence_platform", env: Mix.env()},
      {:cadence_semantics, path: "../../packages/cadence_semantics"},
      {:ccsds, path: "../../packages/ccsds"},
      {:ecto_sql, "~> 3.13"},
      # grpcbox currently constrains gproc to 1.2.x, which does not compile cleanly on OTP 29.
      {:gproc, "~> 1.3", override: true},
      {:libcluster, "~> 3.5"},
      {:jason, "~> 1.4"},
      {:phoenix_pubsub, "~> 2.2"},
      {:postgrex, ">= 0.0.0"},
      {:req, "~> 0.5"}
    ]
  end

  defp aliases do
    [
      "db.setup.test": [
        "ecto.create --quiet -r Cadence.Platform.Repo",
        "cadence.db.migrate --quiet"
      ],
      test: [&run_tests/1]
    ]
  end

  defp run_tests(args) do
    Mix.Task.run("db.setup.test")
    TestTask.run(args)
  end
end
