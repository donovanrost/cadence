defmodule Cadence.Platform.Architecture.Baseline do
  @moduledoc """
  The tolerated wrong-way edges of the plane split, `planes/wrong_way_baseline.tsv`.
  Z1 deletes this module and the file.

  One edge per line, tab separated: `node kind source_module sink_module`. Identity is
  `kind|source_module|sink_module`: module names only, so the move tool's text rewrite
  carries an entry along with the code. The owning `node` is informational and must equal the
  MAP node of the source module. The file is compared as a set, so line order is free.

  The check fails on a finding with no entry (new) and on an entry with no finding (stale), so
  the baseline can only shrink.
  """

  @path "planes/wrong_way_baseline.tsv"
  @kinds [:direction, :surface, :reads_write]

  @type entry :: %{node: String.t(), kind: atom(), source: String.t(), sink: String.t()}

  @spec path(Path.t()) :: Path.t()
  def path(root), do: Path.join(root, @path)

  @spec kinds() :: [atom()]
  def kinds, do: @kinds

  @spec read(Path.t()) :: [entry()]
  def read(root) do
    case File.read(path(root)) do
      {:ok, text} -> parse(text)
      {:error, _} -> []
    end
  end

  @spec parse(String.t()) :: [entry()]
  def parse(text) do
    text
    |> String.split("\n", trim: true)
    |> Enum.reject(&(String.starts_with?(&1, "#") or String.trim(&1) == ""))
    |> Enum.map(fn line ->
      case String.split(line, "\t") do
        [node, kind, source, sink] when kind in ~w(direction surface reads_write) ->
          %{node: node, kind: String.to_existing_atom(kind), source: source, sink: sink}

        _ ->
          raise ArgumentError, "invalid baseline line: #{inspect(line)}"
      end
    end)
  end

  @spec write(Path.t(), [entry()]) :: :ok
  def write(root, entries) do
    lines =
      entries
      |> Enum.map(&format/1)
      |> Enum.sort()

    header = "# node\tkind\tsource_module\tsink_module\n"
    File.write!(path(root), header <> Enum.join(lines, "\n") <> "\n")
  end

  @spec format(entry()) :: String.t()
  def format(entry), do: Enum.join([entry.node, entry.kind, entry.source, entry.sink], "\t")

  @spec identity(%{kind: atom(), source: String.t(), sink: String.t()}) :: String.t()
  def identity(entry), do: Enum.join([entry.kind, entry.source, entry.sink], "|")

  @doc """
  Splits baselinable `findings` (each with `:kind`, `:source_module`, `:sink_module`) against
  `entries`. Returns `{new_findings, stale_entries}`.
  """
  @spec diff([map()], [entry()]) :: {[map()], [entry()]}
  def diff(findings, entries) do
    finding_ids = MapSet.new(findings, &finding_identity/1)
    entry_ids = MapSet.new(entries, &identity/1)

    {Enum.reject(findings, &MapSet.member?(entry_ids, finding_identity(&1))),
     Enum.reject(entries, &MapSet.member?(finding_ids, identity(&1)))}
  end

  defp finding_identity(f), do: Enum.join([f.kind, f.source_module, f.sink_module], "|")
end
