defmodule Cadence.Platform.Architecture.DependencyBoundary do
  @moduledoc """
  Finds ADR-025 layer violations in the compiled production graph. Classification is by module
  prefix alone, and every finding fails on first appearance: there is no baseline.

  Mix enforces the rest: a layer app cannot reference a module of a layer above it, nor the
  composition root, because its `mix.exs` has no dependency that provides the module (an
  undefined module fails `mix compile --warnings-as-errors`, and `mix workspace.check` refuses the
  wrong-way dependency). The checker therefore has no direction or composition-reference rule
  (DEC-AZ-2).

  Findings, by kind (`Cadence.Platform.Architecture.Finding`):
    * `:surface`: a cross-layer edge into a plane or Platform feature's module that is neither its
      top module nor under `Contracts`; it applies to every plane and Platform feature, and Reads
      features are never sinks (DEC-ORCH-17.2);
    * `:reads_write`: Reads writing another layer's schema, or calling a write function of a plane
      or Platform module (`Cadence.Platform.Architecture.ReadsWrites`);
    * `:schema_internal`: a schema module (`use Ecto.Schema`) referenced from another feature; a
      read-role feature may reference the schemas of its own area and Platform's (and the fleet
      directory's views) only: another area's schema is a cross-schema read (ADR-026 sections 4, 7);
    * `:contracts_purity`: a `Contracts` module referencing anything but other `Contracts`
      modules, libraries and Platform top modules (DEC-ORCH-20), or reading application or
      system environment (`Application.get_env/fetch_env/compile_env/...`, `System.get_env/...`:
      DEC-ORCH-26, DEC-AZ-3);
    * `:unclassified_module`: a module with no layer;
    * `:sql_table`: a SQL string naming another feature's table, a table of another area's schema
      (only the area's own, Platform's and the fleet directory views), or a table without its
      owner's schema (`SqlTables`);
    * `:schema_prefix`: a schema module whose `@schema_prefix` is not its area's Postgres schema;
    * `:config_inversion`: a config-hidden dependency without its documented behaviour
      (`ConfigInversion`).
  """

  alias Cadence.Platform.Architecture.{
    AreaMap,
    CompiledGraph,
    ConfigInversion,
    ContractsEnvironment,
    Finding,
    Layer,
    ReadsWrites,
    SqlTables
  }

  @type finding :: Finding.t()

  @type options :: [
          read_source: (String.t() -> String.t() | nil),
          table_owners: {%{String.t() => SqlTables.owner()}, [{String.t(), [String.t()]}]},
          config_values: %{{atom(), atom()} => [String.t()]},
          describe: (String.t() -> ConfigInversion.described() | nil),
          read_features: MapSet.t(String.t()),
          runtime_features: MapSet.t(String.t()),
          feature_areas: %{String.t() => String.t()},
          config_allowed: (map(), map() -> boolean()),
          schema_map: %{String.t() => String.t()}
        ]

  @doc """
  `graph` is path => %{sink path => label}; `modules` is path => primary module.
  """
  @spec analyze(map(), %{String.t() => String.t()}, options()) :: %{findings: [finding()]}
  def analyze(graph, modules, opts) do
    read_source = Keyword.get(opts, :read_source, fn _path -> nil end)
    read_features = Keyword.get(opts, :read_features, MapSet.new())
    runtime_features = Keyword.get(opts, :runtime_features, MapSet.new())
    feature_areas = Keyword.get(opts, :feature_areas, %{})

    info =
      file_info(graph, modules, read_source, {read_features, runtime_features, feature_areas})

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
        contracts_environment_findings(files, read_source) ++
        classification_findings(info) ++
        sql_findings(files, Keyword.get(opts, :table_owners), read_source, opts) ++
        inversion_findings(files, opts, read_source)

    %{findings: findings |> Enum.uniq_by(& &1.fingerprint) |> Enum.sort_by(& &1.fingerprint)}
  end

  @spec format_finding(finding()) :: String.t()
  defdelegate format_finding(finding), to: Finding, as: :format

  defp file_info(graph, modules, read_source, {read_features, runtime_features, feature_areas}) do
    paths = graph |> Enum.flat_map(fn {s, sinks} -> [s | Map.keys(sinks)] end) |> Enum.uniq()

    Map.new(paths, fn path ->
      module = Map.get(modules, path)

      {path,
       %{
         path: path,
         module: module,
         layer: module && Layer.classify(module),
         feature: module && Layer.feature_key(module),
         # The area's name, which is the Postgres schema of its tables (nil outside the area map).
         area: module && Map.get(feature_areas, Layer.feature_key(module)),
         # A read-role feature (the area map, or the Reads layer): never a sealed sink, never a writer.
         read?:
           module != nil and
             (Layer.classify(module) == :reads or
                MapSet.member?(read_features, Layer.feature_key(module))),
         # A runtime-role feature (the area map): the part of an area that runs inside the Mission runtime.
         runtime?: module != nil and MapSet.member?(runtime_features, Layer.feature_key(module)),
         schema?: module != nil and schema?(read_source.(path))
       }}
    end)
  end

  defp schema?(nil), do: false
  defp schema?(source), do: String.contains?(source, "use Ecto.Schema")

  defp layer_edge_findings(%{layer: ls} = source, %{layer: lt} = sink, label)
       when not is_nil(ls) and not is_nil(lt) and ls != :composition and lt != :composition do
    surface_findings(source, sink, label) ++ schema_findings(source, sink, label)
  end

  defp layer_edge_findings(_source, _sink, _label), do: []

  defp surface_findings(source, sink, label) do
    if surface_candidate?(source, sink),
      do: [Finding.between(:surface, source, sink, "#{label}; #{sink.feature} is sealed")],
      else: []
  end

  # An edge into another area's (or the web's, or Platform's) feature internals: another area, and
  # the console, may reference only a feature's top module and its `Contracts` (ADR-026 section 6).
  defp surface_candidate?(source, sink) do
    cross_boundary?(source, sink) and Layer.surface_sink?(sink.layer) and sink.feature != nil and
      not Layer.public_surface?(sink.module) and not (sink.read? and source.layer != :area) and
      not (source.read? and sink.schema?) and not uses_substrate?(source, sink)
  end

  # The source and the sink are in different layers (the console reaching an area), or in
  # different areas of the area map.
  defp cross_boundary?(source, sink) do
    source.layer != sink.layer or
      (source.area != nil and sink.area != nil and source.area != sink.area)
  end

  # A runtime plug-in (`Cadence.<Area>.<Feature>.Runtime.*`) builds on the Mission runtime's own
  # parts (the `runtime_reach` rule of `Cadence.Platform.Architecture.Areas`): they are the mission
  # runtime's extension points, so its internals are not sealed against them. No other module is
  # exempt, whatever its role.
  defp uses_substrate?(source, sink) do
    sink.layer == :area and String.starts_with?(sink.module, "Cadence.MissionRuntime.") and
      Layer.plug_in?(source.module)
  end

  defp schema_findings(source, sink, label) do
    cond do
      foreign_schema?(source, sink) ->
        [Finding.between(:schema_internal, source, sink, "#{label}; schema of #{sink.feature}")]

      cross_schema_read?(source, sink) ->
        [
          Finding.between(
            :schema_internal,
            source,
            sink,
            "#{label}; cross-schema read: #{sink.feature} is in schema #{sink.area}, " <>
              "not #{source.area} (only the area's own tables, Platform's and the fleet directory views)"
          )
        ]

      true ->
        []
    end
  end

  # A non-read feature referencing another feature's schema module.
  defp foreign_schema?(source, sink) do
    sink.schema? and source.feature != nil and sink.feature != nil and not source.read? and
      source.layer in [:management, :control, :data, :platform, :area] and
      source.feature != sink.feature and not Layer.public_surface?(sink.module)
  end

  # A read-role feature references the schema modules of its own area, Platform's and the fleet
  # directory's; those of another area are a cross-schema read.
  defp cross_schema_read?(source, sink) do
    source.read? and sink.schema? and source.area != nil and sink.area != nil and
      source.area != sink.area and sink.area != "platform" and
      not AreaMap.directory_module?(sink.module)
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

  # A Contracts module reads no configuration or environment: the feature's top module reads it
  # and passes the value in (DEC-ORCH-26). Clock and id calls (`DateTime.utc_now/0`,
  # `System.system_time/1`) are values a contract may default.
  defp contracts_environment_findings(files, read_source) do
    for file <- files,
        file.module != nil and Layer.contracts?(file.module),
        call <- ContractsEnvironment.calls(read_source.(file.path) || "") do
      Finding.build(
        :contracts_purity,
        file.path,
        "(environment)",
        file.module,
        nil,
        "a Contracts module reads the environment: #{call}"
      )
    end
  end

  defp reads_write_findings(edges, info, read_source) do
    schema_write_findings(edges, info, read_source) ++
      call_write_findings(edges, info, read_source)
  end

  # A Reads file calling a write function (by verb) of a plane or Platform module it depends on. A
  # read-role target is Reads' own state (a projection, a cache, a breaker), never another layer's,
  # as in `schema_write_findings/3`.
  defp call_write_findings(edges, info, read_source) do
    edges
    |> Enum.filter(fn {s, t, _label} ->
      info[s].read? and not info[t].schema? and not info[t].read? and info[t].module != nil and
        info[t].layer in [:management, :control, :data, :platform, :area] and
        writable?(info[t].module)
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
      info[s].read? and info[t].schema? and
        info[t].layer in [:management, :control, :data, :platform, :area] and not info[t].read?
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

  defp sql_findings(_files, nil, _read_source, _opts), do: []

  defp sql_findings(files, {owners, conflicts}, read_source, opts) do
    SqlTables.conflict_findings(conflicts, files) ++
      SqlTables.prefix_findings(
        Enum.map(files, & &1.module),
        files,
        Keyword.get(opts, :schema_map, %{})
      ) ++
      SqlTables.findings(files, owners, read_source)
  end

  defp inversion_findings(files, opts, read_source) do
    case Keyword.get(opts, :config_values) do
      nil ->
        []

      values ->
        describe = Keyword.get(opts, :describe, &ConfigInversion.describe/1)
        allowed? = Keyword.get(opts, :config_allowed, &ConfigInversion.layer_allowed?/2)
        ConfigInversion.findings(files, values, read_source, describe, allowed?)
    end
  end

  @doc "Reads source text for a graph path, from whichever project holds it."
  @spec source_reader(Path.t()) :: (String.t() -> String.t() | nil)
  def source_reader(root) do
    roots = CompiledGraph.project_roots(root)
    fn path -> Enum.find_value(roots, &read_file(root, &1, path)) end
  end

  defp read_file(root, app, path) do
    case File.read(Path.join([root, app, path])) do
      {:ok, text} -> text
      {:error, _} -> nil
    end
  end
end
