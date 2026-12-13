defmodule Cadence.Platform.Architecture.DependencyBoundary do
  @moduledoc """
  Finds ADR-025 layer violations in the compiled production graph. Classification is by module
  prefix alone, and every finding fails on first appearance: there is no baseline.

  Findings, by kind (`Cadence.Platform.Architecture.Finding`):
    * `:direction`: an edge the direction table forbids;
    * `:surface`: a cross-layer edge into a plane or Platform feature's module that is neither its
      top module nor under `Contracts`, unless the feature is on `planes/unsealed_features.txt`
      (Reads features are never sinks, DEC-ORCH-17.2);
    * `:reads_write`: Reads writing another layer's schema, or calling a write function of a plane
      or Platform module (`Cadence.Platform.Architecture.ReadsWrites`);
    * `:schema_internal`: a schema module (`use Ecto.Schema`) referenced from another feature;
      Reads reading any schema is the one exception;
    * `:unclassified_module`: a module with no layer;
    * `:sql_table`: a SQL string naming another feature's table (`SqlTables`);
    * `:config_inversion`: a config-hidden dependency without its documented behaviour
      (`ConfigInversion`);
    * `:unsealed_stale`: a feature on the unsealed list with no surface edge left (delete its line).
  """

  alias Cadence.Platform.Architecture.{
    ConfigInversion,
    Finding,
    Layer,
    ReadsWrites,
    SqlTables
  }

  @type finding :: Finding.t()

  @type options :: [
          unsealed: MapSet.t(String.t()),
          read_source: (String.t() -> String.t() | nil),
          table_owners: {%{String.t() => String.t()}, [{String.t(), [String.t()]}]},
          config_values: %{atom() => [String.t()]},
          describe: (String.t() -> ConfigInversion.described() | nil)
        ]

  @doc """
  `graph` is path => %{sink path => label}; `modules` is path => primary module.
  Returns the findings plus the informational count of surface edges into unsealed features.
  """
  @spec analyze(map(), %{String.t() => String.t()}, options()) :: %{
          findings: [finding()],
          unsealed_edges: non_neg_integer(),
          unsealed_features: non_neg_integer()
        }
  def analyze(graph, modules, opts) do
    unsealed = Keyword.get(opts, :unsealed, MapSet.new())
    read_source = Keyword.get(opts, :read_source, fn _path -> nil end)
    info = file_info(graph, modules, read_source)
    edges = for {source, sinks} <- graph, {sink, label} <- sinks, do: {source, sink, label}

    edge_findings =
      Enum.flat_map(edges, fn {source, sink, label} ->
        layer_edge_findings(info[source], info[sink], label, unsealed)
      end)

    surface = surface_edges(edges, info)
    files = info |> Map.values() |> Enum.filter(& &1.module)

    findings =
      edge_findings ++
        reads_write_findings(edges, info, read_source) ++
        classification_findings(info) ++
        stale_findings(unsealed, surface, info) ++
        sql_findings(files, Keyword.get(opts, :table_owners), read_source) ++
        inversion_findings(files, opts, read_source)

    listed = Enum.filter(surface, fn {_s, t, _l} -> MapSet.member?(unsealed, info[t].feature) end)

    %{
      findings: findings |> Enum.uniq_by(& &1.fingerprint) |> Enum.sort_by(& &1.fingerprint),
      unsealed_edges: length(listed),
      unsealed_features:
        listed |> Enum.map(fn {_s, t, _l} -> info[t].feature end) |> Enum.uniq() |> length()
    }
  end

  @spec format_finding(finding()) :: String.t()
  defdelegate format_finding(finding), to: Finding, as: :format

  defp file_info(graph, modules, read_source) do
    paths = graph |> Enum.flat_map(fn {s, sinks} -> [s | Map.keys(sinks)] end) |> Enum.uniq()

    Map.new(paths, fn path ->
      module = Map.get(modules, path)

      {path,
       %{
         path: path,
         module: module,
         layer: module && Layer.classify(module),
         feature: module && Layer.feature_key(module),
         schema?: module != nil and schema?(read_source.(path))
       }}
    end)
  end

  defp schema?(nil), do: false
  defp schema?(source), do: String.contains?(source, "use Ecto.Schema")

  defp layer_edge_findings(%{layer: ls} = source, %{layer: lt} = sink, label, unsealed)
       when not is_nil(ls) and not is_nil(lt) and ls != :composition and lt != :composition do
    if ls != lt and not Layer.allowed?(ls, lt) do
      [Finding.between(:direction, source, sink, "#{label}; #{ls} -> #{lt}")]
    else
      surface_findings(source, sink, label, unsealed) ++ schema_findings(source, sink, label)
    end
  end

  defp layer_edge_findings(_source, _sink, _label, _unsealed), do: []

  defp surface_findings(source, sink, label, unsealed) do
    if surface_candidate?(source, sink) and not MapSet.member?(unsealed, sink.feature),
      do: [Finding.between(:surface, source, sink, "#{label}; #{sink.feature} is sealed")],
      else: []
  end

  # A cross-layer edge (in an allowed direction) into a plane or Platform feature's internals.
  defp surface_candidate?(source, sink) do
    source.layer != sink.layer and Layer.surface_sink?(sink.layer) and sink.feature != nil and
      not Layer.public_surface?(sink.module) and not (source.layer == :reads and sink.schema?)
  end

  defp schema_findings(source, sink, label) do
    if sink.schema? and source.feature != nil and sink.feature != nil and source.layer != :reads and
         source.layer in [:management, :control, :data, :platform] and
         source.feature != sink.feature and not Layer.public_surface?(sink.module),
       do: [
         Finding.between(:schema_internal, source, sink, "#{label}; schema of #{sink.feature}")
       ],
       else: []
  end

  # Surface-candidate edges whose layers are comparable and whose direction is allowed.
  defp surface_edges(edges, info) do
    Enum.filter(edges, fn {s, t, _label} ->
      source = info[s]
      sink = info[t]

      source.layer not in [nil, :composition] and sink.layer not in [nil, :composition] and
        source.layer != sink.layer and Layer.allowed?(source.layer, sink.layer) and
        surface_candidate?(source, sink)
    end)
  end

  defp stale_findings(unsealed, surface, info) do
    with_edges = MapSet.new(surface, fn {_s, t, _l} -> info[t].feature end)

    for feature <- Enum.sort(unsealed), not MapSet.member?(with_edges, feature) do
      Finding.build(
        :unsealed_stale,
        "planes/unsealed_features.txt",
        feature,
        nil,
        nil,
        "#{feature} has no surface edge; delete its line"
      )
    end
  end

  defp reads_write_findings(edges, info, read_source) do
    schema_write_findings(edges, info, read_source) ++
      call_write_findings(edges, info, read_source)
  end

  # A Reads file calling a write function (by verb) of a plane or Platform module it depends on.
  defp call_write_findings(edges, info, read_source) do
    edges
    |> Enum.filter(fn {s, t, _label} ->
      info[s].layer == :reads and not info[t].schema? and info[t].module != nil and
        info[t].layer in [:management, :control, :data, :platform] and writable?(info[t].module)
    end)
    |> Enum.group_by(fn {s, _t, _label} -> s end)
    |> Enum.flat_map(fn {source, group} ->
      targets = Map.new(group, fn {_s, t, _label} -> {info[t].module, info[t]} end)

      calls =
        ReadsWrites.written_calls(
          info[source].module,
          read_source.(source) || "",
          MapSet.new(Map.keys(targets))
        )

      for {module, function} <- calls do
        Finding.build(
          :reads_write,
          source,
          targets[module].path,
          info[source].module,
          module,
          "#{module}.#{function}; reads calls a write function"
        )
      end
    end)
  end

  # Contracts are pure value modules; `Platform.Repo` writes are the schema rule's.
  defp writable?(module) do
    module != "Cadence.Platform.Repo" and not String.contains?(module, ".Contracts")
  end

  defp schema_write_findings(edges, info, read_source) do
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
        Finding.between(
          :reads_write,
          info[source],
          info[t],
          "#{label}; reads writes a foreign schema"
        )
      end
    end)
  end

  defp classification_findings(info) do
    for {path, i} <- info, i.module == nil or i.layer == nil do
      Finding.build(:unclassified_module, path, "(classification)", i.module, nil, "unclassified")
    end
  end

  defp sql_findings(_files, nil, _read_source), do: []

  defp sql_findings(files, {owners, conflicts}, read_source) do
    SqlTables.conflict_findings(conflicts, files) ++
      SqlTables.findings(files, owners, read_source)
  end

  defp inversion_findings(files, opts, read_source) do
    case Keyword.get(opts, :config_values) do
      nil ->
        []

      values ->
        describe = Keyword.get(opts, :describe, &ConfigInversion.describe/1)
        ConfigInversion.findings(files, values, read_source, describe)
    end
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
end
