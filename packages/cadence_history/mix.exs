defmodule CadenceHistory.MixProject do
  use Mix.Project

  def project do
    [
      app: :cadence_history,
      workspace: workspace(),
      version: "0.1.0",
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      description:
        "Deterministic history recipe (pass schedule, command and alarm state machines, row builders) shared by the aged mission and the scaling fixtures",
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:crypto]]
  end

  defp workspace do
    [
      tags: [{:layer, :foundation}],
      affected_by: ["../../mix.exs", "../../.workspace.exs"]
    ]
  end

  defp deps do
    [{:jason, "~> 1.4"}, {:cadence_boundary, path: "../cadence_boundary"}]
  end
end
