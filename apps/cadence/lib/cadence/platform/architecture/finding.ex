defmodule Cadence.Platform.Architecture.Finding do
  @moduledoc """
  One architecture finding. Every kind fails the check on first appearance; nothing is
  baselined or tolerated.

  Kinds: `:direction`, `:surface`, `:reads_write`, `:schema_internal`, `:contracts_purity`, `:unclassified_module`,
  `:sql_table`, `:schema_prefix`, `:config_inversion`, `:composition_reference`.
  """

  @type t :: %{
          required(:kind) => atom(),
          required(:source) => String.t(),
          required(:sink) => String.t(),
          required(:source_module) => String.t() | nil,
          required(:sink_module) => String.t() | nil,
          required(:label) => String.t(),
          required(:fingerprint) => String.t()
        }

  @doc "A finding between two classified files (maps with `:path` and `:module`)."
  @spec between(atom(), map(), map(), String.t()) :: t()
  def between(kind, source, sink, label) do
    build(kind, source.path, sink.path, source.module, sink.module, label)
  end

  @spec build(atom(), String.t(), String.t(), String.t() | nil, String.t() | nil, term()) :: t()
  def build(kind, source, sink, source_module, sink_module, label) do
    %{
      kind: kind,
      source: source,
      sink: sink,
      source_module: source_module,
      sink_module: sink_module,
      label: to_string(label),
      fingerprint: Enum.join([kind, source, sink], "|")
    }
  end

  @spec format(t()) :: String.t()
  def format(finding) do
    "#{finding.kind}: #{finding.source_module || finding.source} -> " <>
      "#{finding.sink_module || finding.sink} (#{finding.label})"
  end
end
