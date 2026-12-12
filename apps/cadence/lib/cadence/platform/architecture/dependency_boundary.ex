defmodule Cadence.Platform.Architecture.DependencyBoundary do
  @moduledoc """
  Finds ADR-025 layer violations in the compiled production graph.

  Findings, by kind:
    * `:direction`: an edge the direction table forbids (baselined in
      `planes/wrong_way_baseline.tsv` while the plane split runs);
    * `:surface`: a cross-layer edge into a *sealed* feature that is not its top module or
      `Contracts.*` (sealed features: `planes/sealed_features.txt`);
    * `:reads_write`: Reads writing another layer's schema (`Cadence.Platform.Architecture.ReadsWrites`);
    * `:schema_internal`: a schema module (`use Ecto.Schema`) referenced from another feature;
      Reads reading any schema is the one exception;
    * `:unclassified_module`: a module with no layer;
    * the temporary legacy checks (`:context_schema`, `:context_direction`,
      `:unclassified_context`, `:dashboard_io_boundary`) between files that have not moved.

  Only `:direction`, `:surface` and `:reads_write` can be baselined. Everything else fails on
  first appearance.
  """

  alias Cadence.Platform.Architecture.{
    Baseline,
    DashboardBoundary,
    Layer,
    LegacyContext,
    LegacyRowLedger,
    ReadsWrites
  }

  @type finding :: %{
          required(:kind) => atom(),
          required(:source) => String.t(),
          required(:sink) => String.t(),
          required(:source_module) => String.t() | nil,
          required(:sink_module) => String.t() | nil,
          required(:label) => String.t(),
          required(:fingerprint) => String.t()
        }

  @type options :: [
          plane_map: map(),
          sealed: MapSet.t(String.t()),
          read_source: (String.t() -> String.t() | nil)
        ]

  @doc """
  `graph` is path => %{sink path => label}; `modules` is path => primary module.
  Returns the findings plus the informational counts.
  """
  @spec analyze(map(), %{String.t() => String.t()}, options()) :: %{
          findings: [finding()],
          unsealed_surface: non_neg_integer(),
          disagreements: non_neg_integer()
        }
  def analyze(graph, modules, opts) do
    plane_map = Keyword.get(opts, :plane_map, %{})
    sealed = Keyword.get(opts, :sealed, MapSet.new())
    read_source = Keyword.get(opts, :read_source, fn _path -> nil end)

    info = file_info(graph, modules, plane_map, read_source)
    layer_of = fn path -> info |> Map.get(path, %{}) |> Map.get(:layer) end

    edges = for {source, sinks} <- graph, {sink, label} <- sinks, do: {source, sink, label}

    edge_findings =
      Enum.flat_map(edges, fn {source, sink, label} ->
        layer_edge_findings(info[source], info[sink], label, sealed) ++
          legacy_edge_findings(info[source], info[sink], label, layer_of)
      end)

    findings =
      edge_findings ++
        reads_write_findings(edges, info, read_source) ++
        classification_findings(info)

    %{
      findings: findings |> Enum.uniq_by(& &1.fingerprint) |> Enum.sort_by(& &1.fingerprint),
      unsealed_surface: unsealed_surface(edges, info, sealed),
      disagreements: Enum.count(info, fn {_path, i} -> i.disagrees? end)
    }
  end

  @spec format_finding(finding()) :: String.t()
  def format_finding(finding) do
    "#{finding.kind}: #{finding.source_module || finding.source} -> " <>
      "#{finding.sink_module || finding.sink} (#{finding.label})"
  end

  defp file_info(graph, modules, plane_map, read_source) do
    paths = graph |> Enum.flat_map(fn {s, sinks} -> [s | Map.keys(sinks)] end) |> Enum.uniq()

    Map.new(paths, fn path ->
      module = Map.get(modules, path)
      layer = module && Layer.classify(module, plane_map)
      prefix = module && Layer.prefix_layer(module)

      {path,
       %{
         path: path,
         module: module,
         layer: layer,
         namespaced?: module != nil and Layer.namespaced?(module, plane_map),
         feature: module && Layer.feature_key(module),
         schema?: module != nil and schema?(read_source.(path)),
         disagrees?: prefix != nil and layer != prefix
       }}
    end)
  end

  defp schema?(nil), do: false
  defp schema?(source), do: String.contains?(source, "use Ecto.Schema")

  defp layer_edge_findings(%{layer: ls} = source, %{layer: lt} = sink, label, sealed)
       when not is_nil(ls) and not is_nil(lt) and ls != :composition and lt != :composition do
    if ls != lt and not Layer.allowed?(ls, lt) do
      [finding(:direction, source, sink, "#{label}; #{ls} -> #{lt}")]
    else
      surface_findings(source, sink, label, sealed) ++ schema_findings(source, sink, label)
    end
  end

  defp layer_edge_findings(_source, _sink, _label, _sealed), do: []

  defp surface_findings(source, sink, label, sealed) do
    if sealed_surface_violation?(source, sink, sealed),
      do: [finding(:surface, source, sink, "#{label}; #{sink.feature} is sealed")],
      else: []
  end

  defp sealed_surface_violation?(source, sink, sealed) do
    source.layer != sink.layer and Layer.plane?(sink.layer) and sink.namespaced? and
      MapSet.member?(sealed, sink.feature) and not Layer.public_surface?(sink.module) and
      not (source.layer == :reads and sink.schema?)
  end

  defp schema_findings(source, sink, label) do
    if sink.schema? and source.namespaced? and sink.namespaced? and source.layer != :reads and
         source.layer in [:management, :control, :data, :platform] and
         source.feature != sink.feature and not Layer.public_surface?(sink.module),
       do: [finding(:schema_internal, source, sink, "#{label}; schema of #{sink.feature}")],
       else: []
  end

  defp unsealed_surface(edges, info, sealed) do
    Enum.count(edges, fn {s, t, _label} -> unsealed_edge?(info[s], info[t], sealed) end)
  end

  defp unsealed_edge?(source, sink, sealed) do
    comparable? =
      source.layer not in [nil, :composition] and sink.layer not in [nil, :composition] and
        source.layer != sink.layer and Layer.allowed?(source.layer, sink.layer)

    comparable? and surface_candidate?(source, sink) and
      not MapSet.member?(sealed, sink.feature)
  end

  defp surface_candidate?(source, sink) do
    Layer.plane?(sink.layer) and sink.namespaced? and not Layer.public_surface?(sink.module) and
      not (source.layer == :reads and sink.schema?)
  end

  defp reads_write_findings(edges, info, read_source) do
    edges
    |> Enum.filter(fn {s, t, _label} ->
      info[s].layer == :reads and info[t].schema? and
        info[t].layer in [:management, :control, :data, :platform]
    end)
    |> Enum.group_by(fn {s, _t, _label} -> s end)
    |> Enum.flat_map(fn {source, group} ->
      candidates = MapSet.new(group, fn {_s, t, _label} -> info[t].module end)
      written = ReadsWrites.written(read_source.(source) || "", candidates)

      for {_s, t, label} <- group, MapSet.member?(written, info[t].module) do
        finding(:reads_write, info[source], info[t], "#{label}; reads writes a foreign schema")
      end
    end)
  end

  defp classification_findings(info) do
    Enum.flat_map(info, fn {path, i} ->
      cond do
        i.module == nil or i.layer == nil ->
          [raw(:unclassified_module, path, "(classification)", nil, nil, "unclassified")]

        String.starts_with?(path, "lib/cadence/") and not i.namespaced? and
          is_nil(LegacyContext.classify(path)) and i.layer != :composition ->
          [raw(:unclassified_context, path, "(classification)", i.module, nil, "unclassified")]

        true ->
          []
      end
    end)
  end

  # The path-keyed legacy checks know only today's paths. Once either end carries its final layer
  # prefix, the layer rules (direction, surface, schema_internal) own the edge, so a move never
  # trips a legacy finding for an edge the baseline already tracks. Z1 deletes the legacy checks.
  defp legacy_edge_findings(%{namespaced?: true}, _sink, _label, _layer_of), do: []
  defp legacy_edge_findings(_source, %{namespaced?: true}, _label, _layer_of), do: []

  defp legacy_edge_findings(%{path: source}, %{path: sink}, label, layer_of) do
    case LegacyRowLedger.cross_context_schema?(source, sink) do
      true ->
        [raw(:context_schema, source, sink, nil, nil, to_string(label))]

      false ->
        convert = fn %{kind: kind} = f ->
          raw(kind, f.source, f.sink, nil, nil, f.label)
        end

        Enum.map(LegacyContext.findings_for_edge(source, sink, label, layer_of), convert) ++
          Enum.map(DashboardBoundary.findings_for_edge(source, sink, label), convert)
    end
  end

  defp finding(kind, source, sink, label) do
    raw(kind, source.path, sink.path, source.module, sink.module, label)
  end

  defp raw(kind, source, sink, source_module, sink_module, label) do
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

  @doc "Reads source text for a graph path, from whichever project holds it."
  @spec source_reader(Path.t()) :: (String.t() -> String.t() | nil)
  def source_reader(root) do
    fn path ->
      Enum.find_value(["apps/cadence", "apps/cadence_web"], &read_file(root, &1, path))
    end
  end

  defp read_file(root, app, path) do
    case File.read(Path.join([root, app, path])) do
      {:ok, text} -> text
      {:error, _} -> nil
    end
  end

  @doc "Findings that may live in the baseline."
  @spec baselinable?(finding()) :: boolean()
  def baselinable?(finding), do: finding.kind in Baseline.kinds()
end
