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
    * `--strict` - fail when any source-size finding is present
    * `--generate-baseline` - one-off: write `planes/wrong_way_baseline.tsv` from the current
      findings; refuses to run when the file exists (a node never adds an entry)
    * `--prune-baseline` - drop baseline entries that are no longer findings

  The dependency check also runs `Cadence.Platform.Architecture.LibraryPurity` over
  `packages/*/lib`; it has no baseline.
  """

  use Mix.Task

  alias Cadence.Platform.Architecture.{
    Baseline,
    CompiledGraph,
    DependencyBoundary,
    LibraryPurity,
    PlaneMap,
    Report,
    SealedFeatures,
    SourceSize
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
    generate_baseline: :boolean,
    prune_baseline: :boolean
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
    plane_map = PlaneMap.load(repo_root)

    analysis =
      DependencyBoundary.analyze(graph, modules,
        plane_map: plane_map,
        sealed: SealedFeatures.load(repo_root),
        read_source: DependencyBoundary.source_reader(repo_root)
      )

    maintain_baseline!(repo_root, analysis, plane_map, opts)
    report = Report.build(analysis, Baseline.read(repo_root), plane_map)

    unless Keyword.get(opts, :summary, false) do
      Enum.each(report.failures, &Mix.shell().info("error: " <> &1))
    end

    Enum.each(report.lines, fn line -> Mix.shell().info(line) end)
    report.failures ++ library_purity(repo_root, opts)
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

  defp maintain_baseline!(repo_root, analysis, plane_map, opts) do
    baselinable = Enum.filter(analysis.findings, &DependencyBoundary.baselinable?/1)

    if opts[:generate_baseline] do
      if File.exists?(Baseline.path(repo_root)),
        do: Mix.raise("the baseline exists; it only shrinks (use --prune-baseline)")

      Baseline.write(repo_root, Enum.map(baselinable, &baseline_entry(&1, plane_map)))
    end

    if opts[:prune_baseline] do
      entries = Baseline.read(repo_root)
      {_new, stale} = Baseline.diff(baselinable, entries)
      Baseline.write(repo_root, entries -- stale)
      Mix.shell().info("Pruned #{length(stale)} stale baseline entries.")
    end
  end

  defp baseline_entry(finding, plane_map) do
    row = Map.get(plane_map, finding.source_module, %{node: "-"})

    %{
      node: row.node,
      kind: finding.kind,
      source: finding.source_module,
      sink: finding.sink_module
    }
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
