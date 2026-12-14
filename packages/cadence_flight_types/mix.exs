defmodule CadenceFlightTypes.MixProject do
  use Mix.Project

  def project do
    [
      app: :cadence_flight_types,
      workspace: workspace(),
      version: "0.1.0",
      elixir: "~> 1.15",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      description:
        "Data-source, raw-evidence, listen-endpoint and provider-response vocabulary shared by management and data",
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
      {:cadence_boundary, path: "../cadence_boundary"}
    ]
  end
end
