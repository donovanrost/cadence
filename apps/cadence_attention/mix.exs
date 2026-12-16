defmodule CadenceAttention.MixProject do
  use Mix.Project

  alias Mix.Tasks.Test, as: TestTask

  def project do
    [
      app: :cadence_attention,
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

  # The Attention area (ADR-026): the contract and the merge of what needs a person's attention.
  # It starts after Platform, runs no process of its own (no `mod`) and names no other area:
  # sources and actors register in config and live in the areas that own what they report.
  def application do
    [extra_applications: [:logger]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp workspace do
    [
      tags: [{:layer, :area}, {:area, :attention}],
      affected_by: ["../../mix.exs", "../../.workspace.exs"]
    ]
  end

  # Platform only: the Attention area depends on no other area (X0 design 2.3).
  defp deps do
    [
      # override: the libraries depend on it too, and a dependency's own Mix.env() is :prod.
      {:cadence_catalog, path: "../../packages/cadence_catalog", env: Mix.env(), override: true},
      {:cadence_platform, path: "../cadence_platform", env: Mix.env()},
      {:ecto_sql, "~> 3.13"},
      # grpcbox currently constrains gproc to 1.2.x, which does not compile cleanly on OTP 29.
      {:gproc, "~> 1.3", override: true},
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
