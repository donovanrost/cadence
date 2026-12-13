# L2a re-verification: for each MAP row owned by L2 (the 96 files the library design
# classified), print the layers of the production files that reference it today.
#
#   cd apps/cadence_web && mise exec -- env MIX_ENV=test mix run --no-start ../../planes/scripts/L2a/verify_homes.exs
#
# Layers come from the same classification the architecture check uses (MAP row, else the
# Cadence.<Layer> prefix); `lib` is another L2 row.
alias Cadence.Platform.Architecture.{CompiledGraph, Layer, PlaneMap}

root = Path.expand("../..", File.cwd!())
build = Path.join(File.cwd!(), "_build/test")
{graph, modules} = CompiledGraph.load_with_modules!(root, build)
map = PlaneMap.load(root)
node_filter = System.get_env("NODE", "L2")

path_of = Map.new(modules, fn {path, module} -> {module, path} end)

referrers =
  Enum.reduce(graph, %{}, fn {from, refs}, acc ->
    Enum.reduce(refs, acc, fn {to, _}, acc -> Map.update(acc, to, [from], &[from | &1]) end)
  end)

for {module, row} <- Enum.sort(map), row.node == node_filter do
  path = Map.get(path_of, module)
  from = if path, do: Map.get(referrers, path, []), else: []

  layers =
    from
    |> Enum.map(fn p ->
      m = Map.get(modules, p)
      layer = Layer.classify(m, map)
      if layer == :library and Map.get(map, m)[:node] == "L2", do: :lib, else: layer
    end)
    |> Enum.frequencies()
    |> Enum.sort()
    |> Enum.map_join(" ", fn {l, n} -> "#{l}=#{n}" end)

  IO.puts("#{module}\t#{layers}")
end
