defmodule CadenceCommanding.MixProject do
  use Mix.Project

  alias Mix.Tasks.Test, as: TestTask

  def project do
    [
      app: :cadence_commanding,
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

  # The Commanding area (ADR-026): command requests and their approval, the command queue, release
  # and dispatch to the uplink gateway, verification, command groups, the uplink runtime plug-in, and
  # the command screens, attention sources and observable kinds. Its application starts the
  # area's supervisor: the two fact consumers, the command dispatcher and the verifier scheduler.
  def application do
    [
      extra_applications: [:logger, :ssl, :crypto],
      mod: {Cadence.Commanding.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp workspace do
    [
      tags: [{:layer, :area}, {:area, :commanding}],
      affected_by: ["../../mix.exs", "../../.workspace.exs"]
    ]
  end

  # Platform, Attention, Models, Fleet, Ground network, Contacts, Telemetry and the Mission runtime
  # areas, and the libraries (the Commanding row of X0 design 2.3). Nothing from a plane app.
  defp deps do
    [
      {:cadence_attention, path: "../cadence_attention", env: Mix.env()},
      {:cadence_boundary, path: "../../packages/cadence_boundary"},
      {:cadence_capabilities, path: "../../packages/cadence_capabilities"},
      {:cadence_contributions, path: "../../packages/cadence_contributions"},
      # override: the libraries depend on it too, and a dependency's own Mix.env() is :prod.
      {:cadence_catalog, path: "../../packages/cadence_catalog", env: Mix.env(), override: true},
      {:cadence_contacts, path: "../cadence_contacts", env: Mix.env()},
      {:cadence_fleet, path: "../cadence_fleet", env: Mix.env()},
      {:cadence_flight_types, path: "../../packages/cadence_flight_types"},
      {:cadence_ground_network, path: "../cadence_ground_network", env: Mix.env()},
      {:cadence_mission_runtime, path: "../cadence_mission_runtime", env: Mix.env()},
      {:cadence_models, path: "../cadence_models", env: Mix.env()},
      {:cadence_platform, path: "../cadence_platform", env: Mix.env()},
      {:cadence_semantics, path: "../../packages/cadence_semantics"},
      {:cadence_telemetry, path: "../cadence_telemetry", env: Mix.env()},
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
