defmodule Cadence.Platform.Architecture.Report do
  @moduledoc """
  Turns a `DependencyBoundary.analyze/3` result and the baseline into the failures and the
  summary lines of `mix cadence.architecture.check`.

  The first summary line has the shape the plane-split gate parses: it contains
  `dependency boundaries:` and every count on it is zero when nothing is new and nothing is
  stale. The tolerated (baselined) count is on a separate line so the gate never sees it.
  """

  alias Cadence.Platform.Architecture.{Baseline, DependencyBoundary}

  @legacy [:context_schema, :context_direction, :unclassified_context, :dashboard_io_boundary]

  @spec build(map(), [Baseline.entry()], map()) :: %{failures: [String.t()], lines: [String.t()]}
  def build(analysis, entries, plane_map) do
    {baselinable, hard} = Enum.split_with(analysis.findings, &DependencyBoundary.baselinable?/1)
    {new, stale} = Baseline.diff(baselinable, entries)
    owner_errors = owner_mismatches(entries, plane_map)
    kinds = Enum.frequencies_by(new ++ hard, & &1.kind)
    count = fn kind -> Map.get(kinds, kind, 0) end

    summary =
      "Architecture dependency boundaries: " <>
        "#{count.(:direction)} new wrong-way edges, " <>
        "#{length(stale) + length(owner_errors)} stale baseline entries, " <>
        "#{count.(:surface)} surface edges, " <>
        "#{count.(:reads_write)} reads write edges, " <>
        "#{count.(:schema_internal)} schema internal edges, " <>
        "#{count.(:unclassified_module)} unclassified modules, " <>
        "#{Enum.sum(Enum.map(@legacy, count))} legacy context edges."

    %{
      failures:
        Enum.map(new ++ hard, &("new: " <> DependencyBoundary.format_finding(&1))) ++
          Enum.map(stale, &"stale baseline entry (no longer a finding): #{Baseline.format(&1)}") ++
          owner_errors,
      lines: [
        summary,
        tolerated_line(entries),
        "Architecture not yet enforced: #{analysis.unsealed_surface} unsealed cross-layer " <>
          "edges, #{analysis.disagreements} modules whose namespace disagrees with MAP."
      ]
    }
  end

  defp tolerated_line(entries) do
    owners =
      entries
      |> Enum.frequencies_by(& &1.node)
      |> Enum.sort()
      |> Enum.map_join(", ", fn {node, n} -> "#{node} #{n}" end)

    "Architecture wrong-way baseline: #{length(entries)} tolerated edges (#{owners})."
  end

  defp owner_mismatches(entries, plane_map) do
    for entry <- entries,
        row = Map.get(plane_map, entry.source),
        row.node != entry.node do
      "stale baseline entry (owner is #{row.node} in MAP): #{Baseline.format(entry)}"
    end
  end
end
