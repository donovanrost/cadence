defmodule CadenceBoundary.MixProject do
  use Mix.Project

  def project do
    [
      app: :cadence_boundary,
      workspace: workspace(),
      version: "0.1.0",
      elixir: "~> 1.15",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      description:
        "Stable ids, content digests, fingerprints and key normalisation for values that cross a boundary",
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:crypto]
    ]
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
      {:jason, "~> 1.4"}
    ]
  end
end
