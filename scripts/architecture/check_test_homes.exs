# Verifies the test homes of ADR-025 (docs/architecture/plane-split-decisions.md): every test file
# and every test support module lives in the folder of the lowest app that can compile it, from the compiled graph.
#
#   cd apps/<app> && MIX_ENV=test mise exec -- mix run --no-start ../../scripts/architecture/check_test_homes.exs [--tsv out.tsv] [--quiet]
#
# Run it in every app that holds tests: each layer app (`apps/cadence_platform`, `apps/cadence_data`,
# `apps/cadence_management`, `apps/cadence_control`, `apps/cadence_reads`), each area app and
# `apps/cadence` (the composition root, `root`). The home of an app is its name without `cadence_`
# (folders `test/cadence/<home>` and `test/support/<home>`). A test file or support module sits in the
# folder of the lowest app that can compile it, and that app's own `test/` holds it, so each app is
# checked against the folders it contains.
#
# Homes and their order (X0 design 5.7). Which app may use which is read from `.workspace.exs`, the
# one source of the Mix dependency direction: an area may use the areas of its check and Platform, a
# plane app the planes below it, Platform and every area, `root` everything. The home of a file is
# the join of what it references: the app with the smallest set of apps it may use that holds all of
# them (an area app before a plane app, `workspace` for two areas that are not on one chain, `root`
# when nothing else does). Management and Data do not see each other (a file needing both is control's).
#
# How a file's need is found:
#   * test files (`test/cadence/**`, `plane_test/**`) are compiled together in this VM with a compiler
#     tracer; every module a file references (alias, remote call, struct, import, require, `use`)
#     counts;
#   * support modules (`test/support/**`) are read from the compile manifest of the test build
#     (runtime, export and compile references);
#   * a module's own home is its `Cadence.<Layer>.` prefix, `root` for the composition list
#     (`Cadence.Application`, `RootComposition`, `ExtensionCatalog`, `Smoke.*`, Mix tasks), and for a
#     support module the home computed from what it references. Libraries and Elixir/OTP modules
#     need nothing.
#
# A file may pin its home with a `# planes:home <layer>` comment in its first lines (the marker's name
# dates from the plane split and stays); the file is then treated as that layer although it compiles
# lower (e.g. a boot test that names no module of its layer). Pins are listed in the summary.
#
# Findings (exit 1 unless all are 0):
#   too_low   a file sits below the home it needs: it cannot compile in that app
#   too_high  a file sits above the lowest home that can compile it
#   unplaced  a file outside a `<home>` folder
#   uncompiled a test file that did not compile in this VM
#
# Extraction nodes re-run this: after a layer is extracted its tests live in that app, and the same
# rule holds with "root" meaning the apps that still exist above it.

defmodule TS.Homes do
  @planes [:management, :data, :control, :reads]
  @root_names ~w(Cadence Cadence.Application Cadence.ExtensionCatalog Cadence.RootComposition)
  @plane_prefixes %{
    "Management" => :management,
    "Control" => :control,
    "Data" => :data,
    "Reads" => :reads
  }

  # S0 design 2.3: a Mix task lives in the lowest app that has what it calls. The tasks still sit in
  # the root's lib; their tests follow the app they will move to.
  @task_homes %{
    "Mix.Tasks.Cadence.Architecture.Check" => :platform,
    "Mix.Tasks.Cadence.Db.Migrate" => :platform,
    "Mix.Tasks.Cadence.Config.FramingDrift" => :management,
    "Mix.Tasks.Cadence.Dashboards.Validate" => :management,
    "Mix.Tasks.Cadence.Profile" => :data,
    "Mix.Tasks.Cadence.Questdb.Migrate" => :telemetry,
    "Mix.Tasks.Cadence.Questdb.Smoke" => :telemetry,
    "Mix.Tasks.Cadence.DataSources.ManagedQuestdbProvision" => :control,
    "Mix.Tasks.Cadence.Repairs.BackfillPairing" => :control
  }

  # Reads `.workspace.exs`: the direct dependencies of every home, and the order of the homes.
  def init(root) do
    {config, _} = Code.eval_file(Path.join(root, ".workspace.exs"))

    checks =
      for check <- Keyword.fetch!(config, :checks),
          Keyword.get(check, :module) == Workspace.Checks.EnforceBoundaries,
          do: {check[:opts][:tag], check[:opts][:allowed_tags]}

    boundaries = Map.new(checks)
    areas = for {{:area, area}, _} <- checks, do: area

    plane_deps =
      for plane <- @planes, into: %{} do
        allowed = Map.fetch!(boundaries, {:layer, plane})
        layers = for {:layer, layer} <- allowed, layer in [:platform | @planes], do: layer
        {plane, if({:layer, :area} in allowed, do: layers ++ areas, else: layers)}
      end

    area_deps =
      for area <- areas, into: %{} do
        {area, for({:area, a} <- boundaries[{:area, area}], do: a) ++ [:platform]}
      end

    direct =
      area_deps
      |> Map.merge(plane_deps)
      |> Map.put(:platform, [])
      |> Map.put(:root, [:platform | areas ++ @planes])

    order = [:platform] ++ areas ++ @planes ++ [:root]
    closure = Map.new(order, fn home -> {home, reach(direct, [home], MapSet.new())} end)

    app_dirs =
      root |> Path.join("apps") |> File.ls!() |> Enum.map(&String.to_atom/1) |> MapSet.new()

    :persistent_term.put(__MODULE__, %{
      order: order,
      closure: closure,
      apps: app_dirs,
      areas: areas
    })
  end

  defp reach(_direct, [], seen), do: seen

  defp reach(direct, [home | rest], seen) do
    if MapSet.member?(seen, home),
      do: reach(direct, rest, seen),
      else: reach(direct, Map.get(direct, home, []) ++ rest, MapSet.put(seen, home))
  end

  defp state, do: :persistent_term.get(__MODULE__)

  def order, do: state().order

  # The home that holds code which needs every home in `homes` at once: the one with the smallest
  # set of apps it may use among those that may use them all; the order of `order/0` breaks a tie.
  def join(homes) do
    %{order: order, closure: closure} = state()
    homes = MapSet.new(homes)

    cond do
      MapSet.member?(homes, :root) ->
        :root

      true ->
        order
        |> Enum.with_index()
        |> Enum.filter(fn {home, _} -> MapSet.subset?(homes, closure[home]) end)
        |> Enum.min_by(fn {home, i} -> {MapSet.size(closure[home]), i} end)
        |> elem(0)
    end
  end

  # Whether a file in `home` can use code of `need`.
  def may_use?(home, need), do: MapSet.member?(state().closure[home], need)

  # Home of a module name that is not a support module: nil when it is a library or Elixir/OTP.
  def name_home(name) when is_binary(name) do
    cond do
      name in @root_names ->
        :root

      String.starts_with?(name, "Cadence.Smoke.") ->
        :root

      is_map_key(@task_homes, name) ->
        Map.fetch!(@task_homes, name)

      String.starts_with?(name, "Mix.Tasks.Cadence") ->
        :root

      String.starts_with?(name, "CadenceWeb") ->
        :root

      true ->
        case String.split(name, ".") do
          ["Cadence", "Platform" | _] -> :platform
          ["Cadence", layer | _] when is_map_key(@plane_prefixes, layer) -> @plane_prefixes[layer]
          ["Cadence", namespace | _] -> area_home(name, namespace)
          _ -> nil
        end
    end
  end

  # An area namespace names a home, unless the module is a library's (the catalog package defines
  # `Cadence.Telemetry.PacketDefinition`).
  defp area_home(name, namespace) do
    with area when area != nil <-
           Cadence.Platform.Architecture.AreaMap.area_of_namespace(namespace),
         true <- area in state().areas,
         false <- library?(name) do
      area
    else
      _ -> nil
    end
  end

  defp library?(name) do
    module = String.to_atom("Elixir." <> name)

    with true <- Code.ensure_loaded?(module),
         {:ok, app} <- :application.get_application(module) do
      not MapSet.member?(state().apps, app)
    else
      _ -> false
    end
  end

  # The home folder of a path, e.g. test/cadence/reads/x_test.exs -> :reads, test/support/data/y.ex -> :data
  def path_home(path) do
    case Path.split(path) do
      ["test", "cadence", home | _] -> folder(home)
      ["test", "support", home | rest] when rest != [] -> folder(home)
      ["plane_test", home | _] -> folder(home)
      _ -> nil
    end
  end

  defp folder(home), do: Enum.find(order(), &(Atom.to_string(&1) == home))
end

defmodule TS.Tracer do
  def start, do: :ets.new(__MODULE__, [:public, :named_table, :bag])

  def trace({:on_module, _bin, _}, env), do: record(env, {:defines, env.module})
  def trace({:alias_reference, _meta, mod}, env), do: record(env, {:ref, mod})
  def trace({:remote_function, _meta, mod, _f, _a}, env), do: record(env, {:ref, mod})
  def trace({:remote_macro, _meta, mod, _f, _a}, env), do: record(env, {:ref, mod})
  def trace({:imported_function, _meta, mod, _f, _a}, env), do: record(env, {:ref, mod})
  def trace({:imported_macro, _meta, mod, _f, _a}, env), do: record(env, {:ref, mod})
  def trace({:struct_expansion, _meta, mod, _keys}, env), do: record(env, {:ref, mod})
  def trace({:require, _meta, mod, _opts}, env), do: record(env, {:ref, mod})
  def trace({:import, _meta, mod, _opts}, env), do: record(env, {:ref, mod})
  def trace({:alias, _meta, mod, _as, _opts}, env), do: record(env, {:ref, mod})
  def trace(_event, _env), do: :ok

  defp record(env, item) do
    if env.file, do: :ets.insert(__MODULE__, {env.file, item})
    :ok
  end
end

{opts, _, _} =
  OptionParser.parse(System.argv(),
    strict: [tsv: :string, quiet: :boolean, why: :string, explain: :string]
  )

quiet? = Keyword.get(opts, :quiet, false)
root = Path.expand("../../..", __DIR__)
TS.Homes.init(Path.expand("../..", __DIR__))
# The app is the project under the current directory (apps/cadence_platform, apps/cadence, ...).
app = File.cwd!()

# --- support modules, from the compile manifest ----------------------------------------------
import Mix.Compilers.Elixir, only: [read_manifest: 1, source: 2]

manifest = Path.join(Mix.Project.manifest_path(), "compile.elixir")
{_mods, sources} = read_manifest(manifest)

support =
  for {path, record} <- sources, String.starts_with?(path, "test/support/") do
    refs =
      (source(record, :runtime_references) ++
         source(record, :export_references) ++ source(record, :compile_references))
      |> Enum.uniq()
      |> Enum.map(&inspect/1)

    {path, %{modules: Enum.map(source(record, :modules), &inspect/1), refs: refs}}
  end
  |> Map.new()

module_file =
  for {path, %{modules: mods}} <- support, m <- mods, into: %{}, do: {m, path}

# Fixed point: a support file needs the join of what its references need.
support_need =
  Stream.iterate(%{}, fn known ->
    Map.new(support, fn {path, %{refs: refs, modules: own}} ->
      homes =
        for r <- refs,
            r not in own,
            h <-
              List.wrap(
                TS.Homes.name_home(r) ||
                  with(file when not is_nil(file) <- module_file[r], do: Map.get(known, file))
              ),
            do: h

      {path, TS.Homes.join(homes)}
    end)
  end)
  |> Enum.reduce_while(nil, fn next, prev ->
    if next == prev, do: {:halt, next}, else: {:cont, next}
  end)

# --- test files, compiled with the tracer ------------------------------------------------------
test_files =
  (Path.wildcard("test/cadence/**/*.exs") ++ Path.wildcard("plane_test/**/*.exs"))
  |> Enum.sort()

TS.Tracer.start()
Mix.Task.run("loadpaths", [])
Application.load(Mix.Project.config()[:app])
for a <- [:ex_unit, :ecto_sql, :telemetry], do: Application.ensure_all_started(a)
ExUnit.start(autorun: false)
Code.put_compiler_option(:tracers, [TS.Tracer])
Code.put_compiler_option(:ignore_module_conflict, true)

{uncompiled, _} =
  try do
    {:ok, _, _} =
      Kernel.ParallelCompiler.compile(Enum.map(test_files, &Path.expand/1),
        return_diagnostics: true
      )

    {[], nil}
  catch
    :error, e -> {[Exception.message(e)], nil}
  end

rows = :ets.tab2list(TS.Tracer)
by_file = Enum.group_by(rows, &elem(&1, 0), &elem(&1, 1))

test_module_file =
  for {file, items} <- by_file,
      {:defines, m} <- items,
      into: %{},
      do: {inspect(m), Path.relative_to(file, app)}

# Needs of a test file: own references, plus helper modules defined in other test files.
test_refs = fn file ->
  for {:ref, m} <- Map.get(by_file, Path.expand(file), []), uniq: true, do: inspect(m)
end

own_defined = fn file ->
  for {:defines, m} <- Map.get(by_file, Path.expand(file), []), do: inspect(m)
end

need_of = fn file ->
  mods = test_refs.(file) -- own_defined.(file)

  homes =
    for r <- mods,
        h <-
          List.wrap(
            TS.Homes.name_home(r) ||
              with(sup when not is_nil(sup) <- module_file[r], do: support_need[sup])
          ),
        do: h

  TS.Homes.join(homes)
end

# Helper modules defined in another test file make this file need that file's home: resolve by
# fixed point over test files too.
test_need =
  Stream.iterate(%{}, fn known ->
    Map.new(test_files, fn file ->
      own = own_defined.(file)

      other =
        for r <- test_refs.(file) -- own,
            f = test_module_file[r],
            f != file,
            h = known[f],
            do: h

      {file, TS.Homes.join([need_of.(file) | other])}
    end)
  end)
  |> Enum.reduce_while(nil, fn next, prev ->
    if next == prev, do: {:halt, next}, else: {:cont, next}
  end)

items =
  Enum.map(test_files, &{:test, &1, test_need[&1]}) ++
    Enum.map(Map.keys(support), &{:support, &1, support_need[&1]})

# A file may pin its home with `# planes:home <layer>` in its first lines: the home is then that
# layer although the file compiles lower (the Management boot test names no Management module,
# because Management owns no process). Pins are listed in the summary.
pins =
  for {_kind, path, _need} <- items,
      first = path |> File.stream!() |> Enum.take(5) |> Enum.join(),
      [_, pin] = Regex.run(~r/#\s*planes:home\s+(\w+)/, first) || [nil, nil],
      pin != nil,
      into: %{},
      do: {path, String.to_atom(pin)}

findings =
  for {kind, path, need} <- items do
    home = TS.Homes.path_home(path)

    need =
      if pins[path] && pins[path] != need && TS.Homes.may_use?(pins[path], need),
        do: pins[path],
        else: need

    cond do
      is_nil(home) -> {:unplaced, kind, path, need, home}
      home == need -> nil
      TS.Homes.may_use?(home, need) -> {:too_high, kind, path, need, home}
      true -> {:too_low, kind, path, need, home}
    end
  end
  |> Enum.reject(&is_nil/1)

compiled = for {_, items} <- by_file, Enum.any?(items, &match?({:defines, _}, &1)), do: 1
uncompiled_files = Enum.filter(test_files, fn f -> not Map.has_key?(by_file, Path.expand(f)) end)

if opts[:tsv] do
  body =
    Enum.map_join(items, "\n", fn {kind, path, need} ->
      [kind, path, need, TS.Homes.path_home(path) || "-"] |> Enum.join("\t")
    end)

  File.write!(Path.expand(opts[:tsv], root), "kind\tfile\tneeds\tnow\n" <> body <> "\n")
end

unless quiet? do
  for {why, kind, path, need, home} <- Enum.sort(findings) do
    IO.puts("#{why}\t#{kind}\t#{path}\tneeds #{need}\tis in #{home || "-"}")
  end

  for e <- uncompiled, do: IO.puts("uncompiled\t#{e}")
  for f <- uncompiled_files, do: IO.puts("uncompiled\ttest\t#{f}")
end

if why = opts[:why] do
  IO.puts("# why #{why}: needs #{test_need[why] || support_need[why]}")

  for r <- Enum.sort(test_refs.(why) ++ (support[why] || %{refs: []}).refs),
      h =
        TS.Homes.name_home(r) ||
          with(sup when not is_nil(sup) <- module_file[r], do: support_need[sup]),
      do: IO.puts("#{h}\t#{r}")
end

# --explain out.txt: for every file, the references that sit at its need (what forces its home).
if out = opts[:explain] do
  lines =
    for {kind, path, need} <- items do
      refs = if kind == :test, do: test_refs.(path), else: support[path].refs

      forcing =
        for r <- Enum.sort(refs),
            h =
              TS.Homes.name_home(r) ||
                with(sup when not is_nil(sup) <- module_file[r], do: support_need[sup]),
            h == need or (need == :control and h in [:management, :data]),
            do: "#{h}:#{r}"

      "#{path}\t#{need}\t#{Enum.join(forcing, " ")}"
    end

  File.write!(Path.expand(out, root), Enum.join(lines, "\n") <> "\n")
end

counts = Enum.frequencies_by(findings, &elem(&1, 0))

per_home =
  Enum.frequencies_by(items, fn {kind, path, need} -> {kind, TS.Homes.path_home(path) || need} end)

for {path, pin} <- pins, do: IO.puts("pinned: #{path} -> #{pin}")

IO.puts(
  "homes: #{length(items)} files checked (#{length(test_files)} test, #{map_size(support)} support), #{length(compiled)} test files compiled"
)

for {{kind, home}, n} <- Enum.sort(per_home), do: IO.puts("  #{kind} #{home}: #{n}")

total = length(findings) + length(uncompiled) + length(uncompiled_files)

IO.puts(
  "homes violations: #{total} (too_low #{counts[:too_low] || 0}, too_high #{counts[:too_high] || 0}, unplaced #{counts[:unplaced] || 0}, uncompiled #{length(uncompiled) + length(uncompiled_files)})"
)

if total > 0, do: System.halt(1)
