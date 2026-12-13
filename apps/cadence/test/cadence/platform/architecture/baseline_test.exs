defmodule Cadence.Platform.Architecture.BaselineTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.Baseline

  @text """
  # node\tkind\tsource_module\tsink_module
  PF1\tdirection\tCadence.Commanding.Events\tCadence.Control.Thing
  B0\tdirection\tCadence.Dashboards.Source\tCadence.Projections.Query
  """

  defp finding(kind, source, sink),
    do: %{kind: kind, source_module: source, sink_module: sink}

  test "findings and entries are matched by kind and module names" do
    entries = Baseline.parse(@text)

    findings = [
      finding(:direction, "Cadence.Commanding.Events", "Cadence.Control.Thing"),
      # planes:keep-name (the synthetic baseline entry above names a module that does not exist)
      finding(:direction, "Cadence.Dashboards.Source", "Cadence.Projections.Query")
    ]

    assert {[], []} = Baseline.diff(findings, entries)
  end

  test "a finding with no entry is new and an entry with no finding is stale" do
    entries = Baseline.parse(@text)

    findings = [
      finding(:direction, "Cadence.Commanding.Events", "Cadence.Control.Other"),
      # planes:keep-name (the synthetic baseline entry above names a module that does not exist)
      finding(:direction, "Cadence.Dashboards.Source", "Cadence.Projections.Query")
    ]

    assert {[%{sink_module: "Cadence.Control.Other"}], [%{source: "Cadence.Commanding.Events"}]} =
             Baseline.diff(findings, entries)
  end

  test "a different kind is a different edge" do
    entries = Baseline.parse(@text)
    findings = [finding(:surface, "Cadence.Commanding.Events", "Cadence.Control.Thing")]
    assert {[_new], [_, _]} = Baseline.diff(findings, entries)
  end

  test "an entry survives a module rename done by plain textual substitution" do
    renamed_text = rename(@text)

    renamed_findings = [
      finding(:direction, "Cadence.Control.Events", "Cadence.Control.Thing"),
      finding(:direction, "Cadence.Reads.Dashboards.Source", "Cadence.Reads.Query")
    ]

    assert {[], []} = Baseline.diff(renamed_findings, Baseline.parse(renamed_text))
    # The rewrite reorders nothing that matters: lines are compared as a set.
    assert {[], []} = Baseline.diff(renamed_findings, Enum.reverse(Baseline.parse(renamed_text)))
  end

  test "a malformed line is rejected" do
    assert_raise ArgumentError, fn -> Baseline.parse("B0\tnonsense\ta\tb\n") end
  end

  @tag :tmp_dir
  test "write sorts and read round-trips", %{tmp_dir: root} do
    File.mkdir_p!(Path.join(root, "planes"))
    entries = Enum.reverse(Baseline.parse(@text))
    Baseline.write(root, entries)
    assert Enum.sort(Baseline.read(root)) == Enum.sort(entries)
  end

  # What the P2 move tool does to text files: replace full module names on word boundaries.
  defp rename(text) do
    text
    |> String.replace(~r/\bCadence\.Commanding\.(?=\w)/, "Cadence.Control.")
    |> String.replace(~r/\bCadence\.Dashboards\.Source\b/, "Cadence.Reads.Dashboards.Source")
    |> String.replace(~r/\bCadence\.Projections\.Query\b/, "Cadence.Reads.Query")
  end
end
