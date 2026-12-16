defmodule CadenceWeb.MixProject do
  use Mix.Project

  def project do
    [
      app: :cadence_web,
      workspace: workspace(),
      version: "0.1.0",
      elixirc_paths: elixirc_paths(Mix.env()),
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      # The dev code reloader compiles the :cadence path dep on every request, and
      # Mix wipes our consolidation dir whenever it compiles a dep, forcing a full
      # re-consolidation per request. Skip consolidation in dev to break that loop.
      consolidate_protocols: Mix.env() != :dev,
      listeners: [Phoenix.CodeReloader],
      deps: deps()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {CadenceWeb.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp workspace do
    [
      tags: [{:layer, :application}],
      affected_by: ["../../mix.exs", "../../.workspace.exs"]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:bandit, "~> 1.5"},
      {:cadence, path: "../cadence", env: Mix.env()},
      {:cadence_control, path: "../cadence_control", env: Mix.env()},
      {:cadence_mission_runtime, path: "../cadence_mission_runtime", env: Mix.env()},
      {:cadence_models, path: "../cadence_models", env: Mix.env()},
      {:cadence_fleet, path: "../cadence_fleet", env: Mix.env()},
      {:cadence_data_connections, path: "../cadence_data_connections", env: Mix.env()},
      {:cadence_ground_network, path: "../cadence_ground_network", env: Mix.env()},
      {:cadence_contacts, path: "../cadence_contacts", env: Mix.env()},
      {:cadence_contact_planning, path: "../cadence_contact_planning", env: Mix.env()},
      {:cadence_telemetry, path: "../cadence_telemetry", env: Mix.env()},
      {:cadence_commanding, path: "../cadence_commanding", env: Mix.env()},
      {:cadence_workspace, path: "../cadence_workspace", env: Mix.env()},
      {:cadence_data, path: "../cadence_data", env: Mix.env()},
      {:cadence_management, path: "../cadence_management", env: Mix.env()},
      {:cadence_reads, path: "../cadence_reads", env: Mix.env()},
      {:cadence_platform, path: "../cadence_platform", env: Mix.env()},
      {:cadence_attention, path: "../cadence_attention", env: Mix.env()},
      {:cadence_boundary, path: "../../packages/cadence_boundary"},
      {:cadence_capabilities, path: "../../packages/cadence_capabilities"},
      # override: the libraries depend on it too, and a dependency's own Mix.env() is :prod.
      {:cadence_catalog, path: "../../packages/cadence_catalog", env: Mix.env(), override: true},
      {:cadence_flight_types, path: "../../packages/cadence_flight_types"},
      {:jason, "~> 1.4"},
      {:opentelemetry_bandit, "~> 0.3.0"},
      {:opentelemetry_phoenix, "~> 2.0"},
      {:phoenix, "~> 1.8.12"},
      {:swoosh, "~> 1.17"},
      {:tidewave, "~> 0.5", only: [:dev]}
    ]
  end
end
