# Z1: measure the cross-layer edges that reach a feature's internals (not its top module,
# not Contracts.*), using the checker's own classification.
#
#   cd apps/cadence_web && MIX_ENV=test mise exec -- mix run --no-start --no-compile \
#     ../../planes/scripts/Z1/unsealed.exs [--all] [--detail Layer.Feature]
#
# Default counts only edges into features NOT in planes/sealed_features.txt (the 776 the gate
# prints). --all counts every surface candidate, sealed or not (sealed ones should be 0 by gate).
# --detail prints, for one feature, the internal sink modules with their source layer counts.
alias Cadence.Platform.Architecture.{
  CompiledGraph,
  DependencyBoundary,
  Layer,
  PlaneMap,
  SealedFeatures
}

{opts, _, _} =
  OptionParser.parse(System.argv(),
    strict: [
      all: :boolean,
      detail: :string,
      sinks: :string,
      functions: :string,
      kinds: :boolean,
      overlap: :integer
    ]
  )

root = Path.expand("../..", File.cwd!())
{graph, modules} = CompiledGraph.load_with_modules!(root, Mix.Project.build_path())
plane_map = PlaneMap.load(root)
sealed = SealedFeatures.load(root)
read = DependencyBoundary.source_reader(root)

info =
  graph
  |> Enum.flat_map(fn {s, sinks} -> [s | Map.keys(sinks)] end)
  |> Enum.uniq()
  |> Map.new(fn path ->
    m = Map.get(modules, path)
    schema? = m != nil and String.contains?(read.(path) || "", "use Ecto.Schema")

    {path,
     %{
       module: m,
       layer: m && Layer.classify(m, plane_map),
       feature: m && Layer.feature_key(m),
       schema?: schema?,
       namespaced?: m != nil and Layer.namespaced?(m, plane_map)
     }}
  end)

# --sinks all also counts edges into Platform and Reads features (default: the planes only,
# which is what the gate's 'unsealed' number counts).
sink_layer? =
  if opts[:sinks] == "all",
    do: &(&1 in [:management, :control, :data, :platform, :reads]),
    else: &Layer.plane?/1

edges =
  for {s, sinks} <- graph,
      {t, _label} <- sinks,
      a = info[s],
      b = info[t],
      a.layer not in [nil, :composition],
      b.layer not in [nil, :composition],
      a.layer != b.layer,
      Layer.allowed?(a.layer, b.layer),
      sink_layer?.(b.layer),
      b.namespaced?,
      not Layer.public_surface?(b.module),
      not (a.layer == :reads and b.schema?),
      opts[:all] || not MapSet.member?(sealed, b.feature) do
    %{src: s, sink: t, a: a, b: b}
  end

IO.puts(
  "edges: #{length(edges)}  (sealed features excluded: #{!opts[:all]}; columns web..platform are SOURCE layers)"
)

pad = fn v, n -> v |> to_string() |> String.pad_trailing(n) end
padl = fn v, n -> v |> to_string() |> String.pad_leading(n) end
layers = [:web, :reads, :control, :management, :data, :platform]

if min = opts[:overlap] do
  # Source files that reach into two features: two seal nodes owning both will edit the same
  # files (alias blocks), so they should not run in parallel.
  files =
    edges
    |> Enum.group_by(& &1.b.feature, & &1.src)
    |> Map.new(fn {f, ss} -> {f, MapSet.new(ss)} end)

  fs = Map.keys(files) |> Enum.sort()

  for a <- fs,
      b <- fs,
      a < b,
      n = MapSet.size(MapSet.intersection(files[a], files[b])),
      n >= min do
    {a, b, n}
  end
  |> Enum.sort_by(&{-elem(&1, 2), &1})
  |> Enum.each(fn {a, b, n} -> IO.puts("#{padl.(n, 4)}  #{a}  x  #{b}") end)
else
  if opts[:kinds] do
    # Is the sink a value type (defstruct, no Repo) or functions? Value types go to Contracts,
    # functions need a top-module use case or a Reads query.
    kind = fn path ->
      t = read.(path) || ""

      cond do
        String.contains?(t, "defstruct") or String.contains?(t, "use Ecto.Schema") -> :struct
        String.contains?(t, "@callback") -> :behaviour
        String.contains?(t, "Repo.") or String.contains?(t, "Cadence.Platform.Repo") -> :store
        true -> :functions
      end
    end

    edges
    |> Enum.group_by(fn e -> {e.b.feature, e.a.layer, kind.(e.sink)} end)
    |> Enum.sort_by(fn {k, es} -> {elem(k, 0), -length(es)} end)
    |> Enum.each(fn {{f, l, k}, es} ->
      IO.puts("#{pad.(f, 36)} #{pad.(l, 8)} #{pad.(k, 10)} #{length(es)}")
    end)

    IO.puts("\ntotals by sink kind: " <> inspect(Enum.frequencies_by(edges, &kind.(&1.sink))))

    IO.puts(
      "totals by source layer and kind: " <>
        inspect(Enum.frequencies_by(edges, &{&1.a.layer, kind.(&1.sink)}))
    )
  else
    if f = opts[:functions] do
      # Distinct functions called on the feature's internal modules, found by text (an approximation:
      # `Alias.fun(` using the module's last segment or its full name; `as:` aliases are missed).
      # This is the size of the top module the feature would need if it only forwarded.
      calls =
        for e <- edges,
            e.b.feature == f,
            text = read.(e.src),
            text != nil,
            last = e.b.module |> String.split(".") |> List.last(),
            [_, fun] <-
              Regex.scan(~r/\b(?:#{Regex.escape(e.b.module)}|#{last})\.([a-z_]\w*[?!]?)/, text) do
          {e.b.module, fun, e.a.layer, e.src}
        end

      pairs = Enum.group_by(calls, &{elem(&1, 0), elem(&1, 1)}, &elem(&1, 2))
      reads_only = Enum.count(pairs, fn {_, ls} -> Enum.all?(ls, &(&1 == :reads)) end)

      IO.puts(
        "functions only Reads calls: #{reads_only}; functions control or web call: #{map_size(pairs) - reads_only}"
      )

      by_mod = Enum.group_by(calls, &elem(&1, 0))

      IO.puts(
        "distinct (module, function) pairs: #{calls |> Enum.map(&{elem(&1, 0), elem(&1, 1)}) |> Enum.uniq() |> length()}"
      )

      IO.puts(
        "distinct function names: #{calls |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length()}"
      )

      for {m, cs} <- Enum.sort_by(by_mod, fn {_, cs} -> -length(cs) end) do
        funs =
          cs |> Enum.frequencies_by(&elem(&1, 1)) |> Enum.sort_by(&{-elem(&1, 1), elem(&1, 0)})

        IO.puts(
          "#{padl.(length(cs), 4)}  #{String.replace(m, "Cadence.", "")}: " <>
            Enum.map_join(funs, " ", fn {f, n} -> "#{f}/#{n}" end)
        )
      end
    else
      if f = opts[:detail] do
        edges
        |> Enum.filter(&(&1.b.feature == f))
        |> Enum.group_by(& &1.b.module)
        |> Enum.map(fn {m, es} -> {m, length(es), Enum.frequencies_by(es, & &1.a.layer)} end)
        |> Enum.sort_by(&{-elem(&1, 1), elem(&1, 0)})
        |> Enum.each(fn {m, n, by} ->
          IO.puts("#{padl.(n, 4)}  #{pad.(m, 80)} #{inspect(by)}")
        end)
      else
        IO.puts([
          pad.("sink feature", 40),
          padl.("edges", 6),
          padl.("srcfiles", 9),
          padl.("sinkmods", 9),
          "  ",
          Enum.map_join(layers, "", &padl.(&1, 11))
        ])

        edges
        |> Enum.group_by(& &1.b.feature)
        |> Enum.map(fn {f, es} ->
          {f, es, es |> Enum.map(& &1.src) |> Enum.uniq() |> length(),
           es |> Enum.map(& &1.sink) |> Enum.uniq() |> length()}
        end)
        |> Enum.sort_by(fn {f, es, _, _} -> {-length(es), f} end)
        |> Enum.each(fn {f, es, sf, sm} ->
          by = Enum.frequencies_by(es, & &1.a.layer)

          IO.puts([
            pad.(f, 40),
            padl.(length(es), 6),
            padl.(sf, 9),
            padl.(sm, 9),
            "  ",
            Enum.map_join(layers, "", &padl.(Map.get(by, &1, 0), 11))
          ])
        end)

        IO.puts("\nby source layer: " <> inspect(Enum.frequencies_by(edges, & &1.a.layer)))
        IO.puts("by sink layer:   " <> inspect(Enum.frequencies_by(edges, & &1.b.layer)))
        IO.puts("sealed-feature count in file: #{MapSet.size(sealed)}")
      end
    end
  end
end
