defmodule Cadence.Platform.Architecture.Report do
  @moduledoc """
  Turns a `DependencyBoundary.analyze/3` result into the failures and the summary lines of
  `mix cadence.architecture.check`.

  The first summary line has the shape the plane-split gate parses: it contains
  `dependency boundaries:` and every count after it is zero when the tree is clean. The
  informational line (surface edges the unsealed list still tolerates) never carries that text,
  so the gate never sees it.
  """

  alias Cadence.Platform.Architecture.{DependencyBoundary, UnsealedFeatures}

  @spec build(map()) :: %{failures: [String.t()], lines: [String.t()]}
  def build(analysis) do
    counts = Enum.frequencies_by(analysis.findings, & &1.kind)
    count = fn kind -> Map.get(counts, kind, 0) end

    summary =
      "Architecture dependency boundaries: " <>
        "#{count.(:direction)} wrong-way edges, " <>
        "#{count.(:surface)} surface edges, " <>
        "#{count.(:reads_write)} reads write edges, " <>
        "#{count.(:schema_internal)} schema internal edges, " <>
        "#{count.(:unclassified_module)} unclassified modules, " <>
        "#{count.(:sql_table)} raw sql table edges, " <>
        "#{count.(:config_inversion)} config inversion edges, " <>
        "#{count.(:unsealed_stale)} stale unsealed entries."

    %{
      failures: Enum.map(analysis.findings, &DependencyBoundary.format_finding/1),
      lines: [
        summary,
        "Architecture not yet enforced: #{analysis.unsealed_edges} surface edges into " <>
          "#{analysis.unsealed_features} features on #{UnsealedFeatures.path()}."
      ]
    }
  end
end
