defmodule Mix.Tasks.Cadence.Architecture.Check do
  @moduledoc """
  Reports source-size pressure and enforces dependency boundaries.

  ## Usage

      mix cadence.architecture.check

  ## Options

    * `--production-file-limit` - production `.ex` line limit, defaults to 1000
    * `--test-file-limit` - test source line limit, defaults to 1500
    * `--test-function-limit` - individual `test` block line limit, defaults to 300
    * `--xref-json` - verify a prepared JSON graph against current domain and web compiler references
    * `--skip-dependencies` - run only the advisory source-size diagnostic
    * `--summary` - print counts without listing every finding
    * `--areas-strict` - fail on the informational areas findings too (cross-area edges, role
      edges, area cycles); unmapped features always fail
    * `--strict` - fail when any source-size finding is present

  Every dependency finding fails; there is no baseline and no exempt feature. The dependency check also runs `Cadence.Platform.Architecture.LibraryPurity` over
  `packages/*/lib`.

  The areas section (`Cadence.Platform.Architecture.Areas`, ADR-026) reads the area map,
  `apps/cadence_platform/priv/architecture/area_map.exs`. A feature missing from the map, or a map
  entry for a feature that is gone, fails. Cross-area edges, role edges and area cycles are printed
  as `info:` and counted on the `Architecture areas:` line until `--areas-strict` makes them fail.
  """

  use Mix.Task

  alias Cadence.Platform.Architecture.{
    AreaMap,
    Areas,
    CompiledGraph,
    ConfigInversion,
    DependencyBoundary,
    LibraryPurity,
    Report,
    SourceSize,
    SqlTables
  }

  @shortdoc "Check architecture size and dependency boundaries"

  @switches [
    production_file_limit: :integer,
    test_file_limit: :integer,
    test_function_limit: :integer,
    xref_json: :string,
    skip_dependencies: :boolean,
    summary: :boolean,
    strict: :boolean,
    areas_strict: :boolean
  ]

  @impl true
  def run(args) do
    Mix.Task.run("compile")

    {opts, remaining, invalid} = OptionParser.parse(args, strict: @switches)
    validate_args!(remaining, invalid)
    validate_limits!(opts)

    repo_root = SourceSize.repo_root!()
    findings = SourceSize.scan(repo_root, opts)

    unless opts[:summary] do
      Enum.each(findings, fn finding ->
        Mix.shell().info("warning: " <> SourceSize.format_finding(finding))
      end)
    end

    Mix.shell().info(summary(findings))
    dependency_result = maybe_check_dependencies(repo_root, opts)

    if Keyword.get(opts, :strict, false) and findings != [] do
      Mix.raise("Architecture source-size check found #{length(findings)} violation(s).")
    end

    maybe_raise_dependency_failure!(dependency_result)
  end

  defp validate_args!([], []), do: :ok

  defp validate_args!(_remaining, invalid) when invalid != [] do
    Mix.raise("Invalid options: #{inspect(invalid)}")
  end

  defp validate_args!(remaining, _invalid) do
    Mix.raise("Unexpected arguments: #{inspect(remaining)}")
  end

  defp validate_limits!(opts) do
    for {key, value} <- opts,
        key in [:production_file_limit, :test_file_limit, :test_function_limit],
        value <= 0 do
      Mix.raise("#{String.replace(to_string(key), "_", "-")} must be a positive integer")
    end
  end

  defp summary(findings) do
    counts = Enum.frequencies_by(findings, & &1.kind)

    "Architecture source-size pressure: " <>
      "#{Map.get(counts, :production_file, 0)} production files, " <>
      "#{Map.get(counts, :test_file, 0)} test files, " <>
      "#{Map.get(counts, :test_function, 0)} test functions."
  end

  defp maybe_check_dependencies(repo_root, opts) do
    case Keyword.get(opts, :skip_dependencies, false) do
      true -> :skipped
      false -> check_dependencies(repo_root, opts)
    end
  end

  defp check_dependencies(repo_root, opts) do
    {graph, modules} = load_xref_graph!(repo_root, opts)

    analysis =
      DependencyBoundary.analyze(graph, modules,
        read_source: DependencyBoundary.source_reader(repo_root),
        table_owners: SqlTables.owners(Map.values(modules)),
        schema_map: SqlTables.schema_map(repo_root),
        read_features: role_features(repo_root, :read),
        runtime_features: role_features(repo_root, :runtime),
        feature_areas: feature_areas(repo_root),
        config_allowed: config_allowed(repo_root),
        config_values: ConfigInversion.config_values(config_sources(repo_root))
      )

    report = Report.build(analysis)

    unless Keyword.get(opts, :summary, false) do
      Enum.each(report.failures, &Mix.shell().info("error: " <> &1))
    end

    Enum.each(report.lines, fn line -> Mix.shell().info(line) end)
    report.failures ++ areas(repo_root, graph, modules, opts) ++ library_purity(repo_root, opts)
  end

  # Features the area map gives a role: `read` (Reads, and screen queries moved into areas) or `runtime`.
  defp role_features(repo_root, role) do
    for {key, entry} <- AreaMap.load!(repo_root),
        elem(entry, 1) == role,
        into: MapSet.new(),
        do: key
  end

  # `feature key => area name` (the Postgres schema of the area's tables) for every mapped feature.
  defp feature_areas(repo_root) do
    for {key, entry} <- AreaMap.load!(repo_root), into: %{} do
      {area, _role} = AreaMap.area_role(entry)
      {key, Atom.to_string(area)}
    end
  end

  # A config value naming a module of a downstream area needs a behaviour in the reader's area or
  # upstream (X0 design section 11.2); between plane layers the layer table decides, as before.
  defp config_allowed(repo_root) do
    map = AreaMap.load!(repo_root)

    fn file, impl ->
      with :area <- file.layer,
           :area <- impl.layer,
           %{} = reader <- map_entry(map, file),
           %{} = target <- map_entry(map, impl) do
        reader.area == target.area or target.area == :platform or
          reader.area == :wiring or target.area == :wiring or
          target.area in AreaMap.allowed(reader.area)
      else
        _ -> ConfigInversion.layer_allowed?(file, impl)
      end
    end
  end

  defp map_entry(map, %{feature: feature}) when is_binary(feature) do
    case Map.get(map, feature) do
      nil -> nil
      entry -> elem(AreaMap.area_role(entry), 0) |> then(&%{area: &1})
    end
  end

  defp map_entry(_map, _file), do: nil

  defp areas(repo_root, graph, modules, opts) do
    map = AreaMap.load!(repo_root)
    result = Areas.analyze(graph, modules, map)

    blocking =
      Areas.blocking(
        result,
        Keyword.get(opts, :areas_strict, false),
        AreaMap.strict_areas(repo_root)
      )

    unless Keyword.get(opts, :summary, false), do: print_areas(result, blocking)

    Mix.shell().info(Areas.summary(result))
    Mix.shell().info(Areas.pending_summary(map))
    Enum.map(blocking, & &1.message)
  end

  defp print_areas(result, blocking) do
    result
    |> Map.values()
    |> List.flatten()
    |> Enum.sort_by(&{&1.kind, &1.message})
    |> Enum.each(fn finding ->
      level = if finding in blocking, do: "error: ", else: "info: "
      Mix.shell().info(level <> finding.message)
    end)
  end

  defp library_purity(repo_root, opts) do
    violations = LibraryPurity.scan(repo_root)

    unless Keyword.get(opts, :summary, false) do
      Enum.each(violations, &Mix.shell().info("error: " <> LibraryPurity.format_finding(&1)))
    end

    Mix.shell().info(
      "Architecture library purity: #{length(violations)} violations in packages/*/lib."
    )

    Enum.map(violations, &LibraryPurity.format_finding/1)
  end

  defp config_sources(repo_root) do
    ["config/**/*.exs", "apps/*/config/**/*.exs", "packages/*/config/**/*.exs"]
    |> Enum.flat_map(&Path.wildcard(Path.join(repo_root, &1)))
    |> Enum.map(&File.read!/1)
  end

  defp load_xref_graph!(repo_root, opts) do
    build_path = compile_web_project!(repo_root)
    {current, modules} = CompiledGraph.load_with_modules!(repo_root, build_path)

    Mix.shell().info(
      "Architecture production coverage: #{map_size(current)} domain and web sources, " <>
        "#{Enum.sum(Enum.map(current, fn {_, references} -> map_size(references) end))} dependencies, MIX_ENV=#{Mix.env()}."
    )

    graph =
      case opts[:xref_json] do
        nil ->
          current

        path ->
          path |> File.read!() |> Jason.decode!() |> CompiledGraph.validate_prepared!(current)
      end

    {graph, modules}
  end

  defp compile_web_project!(repo_root) do
    # Compiling this dependent project also compiles Cadence. Keep the caller's
    # environment and build configuration; never substitute the empty workspace
    # root manifest or switch to a development graph.
    project_command!(repo_root, ["compile", "--warnings-as-errors"])
    marker = "CADENCE_ARCHITECTURE_BUILD_PATH:"

    output =
      project_command!(repo_root, [
        "run",
        "--no-start",
        "--no-compile",
        "-e",
        "IO.puts(\"#{marker}\" <> Mix.Project.build_path())"
      ])

    case output
         |> String.split("\n", trim: true)
         |> Enum.filter(&String.starts_with?(&1, marker)) do
      [line] -> String.replace_prefix(line, marker, "")
      _ -> Mix.raise("Could not locate the compiled web project build path.")
    end
  end

  defp project_command!(repo_root, arguments) do
    {output, status} =
      System.cmd("mix", arguments,
        cd: Path.join(repo_root, "apps/cadence_web"),
        env: [
          {"MIX_ENV", Atom.to_string(Mix.env())},
          {"MIX_TARGET", Atom.to_string(Mix.target())}
        ],
        stderr_to_stdout: true
      )

    if status != 0, do: Mix.raise("Could not inspect compiled production sources:\n" <> output)
    output
  end

  defp maybe_raise_dependency_failure!(:skipped), do: :ok

  defp maybe_raise_dependency_failure!([]), do: :ok

  defp maybe_raise_dependency_failure!(findings) do
    Mix.raise("Architecture dependency check found #{length(findings)} boundary violation(s).")
  end
end
