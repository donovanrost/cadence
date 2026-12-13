defmodule Cadence.Platform.Architecture.DependencyBoundary do
  @moduledoc """
  Finds ADR-025 layer violations in the compiled production graph. Classification is by module
  prefix alone, and every finding fails on first appearance: there is no baseline.

  Findings, by kind (`Cadence.Platform.Architecture.Finding`):
    * `:direction`: an edge the direction table forbids;
    * `:surface`: a cross-layer edge into a plane or Platform feature's module that is neither its
      top module nor under `Contracts`; it applies to every plane and Platform feature, and Reads
      features are never sinks (DEC-ORCH-17.2);
    * `:composition_reference`: a plane, Reads or Platform module referencing a composition module
      other than `Cadence.RootComposition`. The check reads the compiled reference graph, so a
      module name in a `@moduledoc` or other string is not a reference;
    * `:reads_write`: Reads writing another layer's schema, or calling a write function of a plane
      or Platform module (`Cadence.Platform.Architecture.ReadsWrites`);
    * `:schema_internal`: a schema module (`use Ecto.Schema`) referenced from another feature;
      Reads reading any schema is the one exception;
    * `:contracts_purity`: a `Contracts` module referencing anything but other `Contracts`
      modules, libraries and Platform top modules (DEC-ORCH-20);
    * `:unclassified_module`: a module with no layer;
    * `:sql_table`: a SQL string naming another feature's table, or a table without its owner's
      schema (`SqlTables`);
    * `:schema_prefix`: a schema module whose `@schema_prefix` is not its layer's Postgres schema;
    * `:config_inversion`: a config-hidden dependency without its documented behaviour
      (`ConfigInversion`).
  """

  alias Cadence.Platform.Architecture.{
    CompiledGraph,
    ConfigInversion,
    Finding,
    Layer,
    ReadsWrites,
    SqlTables
  }

  @root_composition "Cadence.RootComposition"

  @type finding :: Finding.t()

  @type options :: [
          read_source: (String.t() -> String.t() | nil),
          table_owners: {%{String.t() => SqlTables.owner()}, [{String.t(), [String.t()]}]},
          config_values: %{{atom(), atom()} => [String.t()]},
          describe: (String.t() -> ConfigInversion.described() | nil)
        ]

  @doc """
  `graph` is path => %{sink path => label}; `modules` is path => primary module.
  """
  @spec analyze(map(), %{String.t() => String.t()}, options()) :: %{findings: [finding()]}
  def analyze(graph, modules, opts) do
    read_source = Keyword.get(opts, :read_source, fn _path -> nil end)
    info = file_info(graph, modules, read_source)
    edges = for {source, sinks} <- graph, {sink, label} <- sinks, do: {source, sink, label}

    edge_findings =
      Enum.flat_map(edges, fn {source, sink, label} ->
        layer_edge_findings(info[source], info[sink], label)
      end)

    files = info |> Map.values() |> Enum.filter(& &1.module)

    findings =
      edge_findings ++
        reads_write_findings(edges, info, read_source) ++
        contracts_purity_findings(edges, info) ++
        classification_findings(info) ++
        sql_findings(files, Keyword.get(opts, :table_owners), read_source) ++
        inversion_findings(files, opts, read_source)

    %{findings: findings |> Enum.uniq_by(& &1.fingerprint) |> Enum.sort_by(& &1.fingerprint)}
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

  defp layer_edge_findings(%{layer: ls} = source, %{layer: :composition} = sink, label)
       when ls in [:management, :control, :data, :platform, :reads] do
    if sink.module == @root_composition,
      do: [],
      else: [
        Finding.between(:composition_reference, source, sink, "#{label}; #{ls} -> composition")
      ]
  end

  defp layer_edge_findings(%{layer: ls} = source, %{layer: lt} = sink, label)
       when not is_nil(ls) and not is_nil(lt) and ls != :composition and lt != :composition do
    if ls != lt and not Layer.allowed?(ls, lt) do
      [Finding.between(:direction, source, sink, "#{label}; #{ls} -> #{lt}")]
    else
      surface_findings(source, sink, label) ++ schema_findings(source, sink, label)
    end
  end

  defp layer_edge_findings(_source, _sink, _label), do: []

  defp surface_findings(source, sink, label) do
    if surface_candidate?(source, sink),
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

  # A `Contracts` module is a value the layers exchange: it may reference only other Contracts
  # modules, libraries and Platform top modules.
  defp contracts_purity_findings(edges, info) do
    for {s, t, label} <- edges,
        info[s].module != nil and info[t].module != nil,
        Layer.contracts?(info[s].module),
        not Layer.contracts_dependency?(info[t].module, info[t].layer) do
      Finding.between(
        :contracts_purity,
        info[s],
        info[t],
        "#{label}; a Contracts module references #{info[t].module}"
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
      SqlTables.prefix_findings(Enum.map(files, & &1.module), files) ++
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
      Enum.find_value(CompiledGraph.project_roots(), &read_file(root, &1, path))
    end
  end

  defp read_file(root, app, path) do
    case File.read(Path.join([root, app, path])) do
      {:ok, text} -> text
      {:error, _} -> nil
    end
  end
end
