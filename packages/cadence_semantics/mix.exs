defmodule CadenceSemantics.MixProject do
  use Mix.Project

  def project do
    [
      app: :cadence_semantics,
      workspace: workspace(),
      version: "0.1.0",
      elixir: "~> 1.15",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      description:
        "Pure ordered evaluation of parameters, algorithms, monitoring and derived-telemetry expressions",
      deps: deps()
    ]
  end

  def application do
    []
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp workspace do
    [
      tags: [{:layer, :foundation}],
      affected_by: ["../../mix.exs", "../../.workspace.exs"]
    ]
  end

  defp deps do
    [
      {:cadence_boundary, path: "../cadence_boundary"},
      {:cadence_catalog, path: "../cadence_catalog", env: Mix.env()},
      {:decimal, "~> 2.0 or ~> 3.0"},
      {:nimble_parsec, "~> 1.4"}
    ]
  end
end
