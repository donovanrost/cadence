defmodule CadenceCapabilities.MixProject do
  use Mix.Project

  def project do
    [
      app: :cadence_capabilities,
      workspace: workspace(),
      version: "0.1.0",
      elixir: "~> 1.15",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      description: "Capability definitions and the dispatch value types they configure",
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
      {:cadence_catalog, path: "../cadence_catalog", env: Mix.env()}
    ]
  end
end
