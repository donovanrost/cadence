defmodule CadenceSimulator.MixProject do
  use Mix.Project

  def project do
    [
      app: :cadence_simulator,
      workspace: workspace(),
      version: "0.1.0",
      elixirc_paths: elixirc_paths(Mix.env()),
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      escript: [main_module: CadenceSimulator.CLI, app: nil],
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:crypto, :logger, :ssl],
      mod: {CadenceSimulator.Application, []}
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

  defp deps do
    [
      {:bandit, "~> 1.5"},
      {:cadence_boundary, path: "../../packages/cadence_boundary"},
      {:cadence_capabilities, path: "../../packages/cadence_capabilities"},
      # override: the libraries depend on it too, and a dependency's own Mix.env() is :prod.
      {:cadence_catalog, path: "../../packages/cadence_catalog", env: Mix.env(), override: true},
      {:ccsds, path: "../../packages/ccsds"},
      # The pass search; the simulator will generate opportunities with it (#732 slice 5).
      {:sgp4, path: "../../packages/sgp4"},
      {:cadence, path: "../cadence", env: Mix.env(), only: :test},
      {:cadence_control, path: "../cadence_control", env: Mix.env(), only: :test},
      {:cadence_mission_runtime, path: "../cadence_mission_runtime", env: Mix.env(), only: :test},
      {:cadence_models, path: "../cadence_models", env: Mix.env(), only: :test},
      {:cadence_fleet, path: "../cadence_fleet", env: Mix.env(), only: :test},
      {:cadence_data_connections,
       path: "../cadence_data_connections", env: Mix.env(), only: :test},
      {:cadence_ground_network, path: "../cadence_ground_network", env: Mix.env(), only: :test},
      {:cadence_contacts, path: "../cadence_contacts", env: Mix.env(), only: :test},
      {:cadence_contact_planning,
       path: "../cadence_contact_planning", env: Mix.env(), only: :test},
      {:cadence_telemetry, path: "../cadence_telemetry", env: Mix.env(), only: :test},
      {:cadence_commanding, path: "../cadence_commanding", env: Mix.env(), only: :test},
      {:cadence_workspace, path: "../cadence_workspace", env: Mix.env(), only: :test},
      {:cadence_data, path: "../cadence_data", env: Mix.env(), only: :test},
      {:cadence_management, path: "../cadence_management", env: Mix.env(), only: :test},
      {:cadence_reads, path: "../cadence_reads", env: Mix.env(), only: :test},
      {:cadence_platform, path: "../cadence_platform", env: Mix.env(), only: :test},
      {:jason, "~> 1.4"},
      {:plug, "~> 1.18"},
      {:req, "~> 0.5"},
      {:yaml_elixir, "~> 2.12"}
    ]
  end
end
