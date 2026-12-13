# L2a re-verification, part 2: edges that leave the 50 library files. Reads
# planes/scripts/L2a/rehomed.txt (the 46 re-homed modules) and prints, for every other
# MAP row owned by L2 (the library files), each production reference to a module that is
# neither a library file nor in a package.
#
#   cd apps/cadence_web && mise exec -- env MIX_ENV=test mix run --no-start ../../planes/scripts/L2a/library_edges.exs
alias Cadence.Platform.Architecture.{CompiledGraph, PlaneMap}

_ = [:management, :control, :data, :platform, :reads, :library, :composition]
root = Path.expand("../..", File.cwd!())
{graph, modules} = CompiledGraph.load_with_modules!(root, Path.join(root, "apps/cadence_web/_build/test"))
map = PlaneMap.load(root)
rehomed = root |> Path.join("planes/scripts/L2a/rehomed.txt") |> File.read!() |> String.split("\n", trim: true) |> MapSet.new()
l2 = for {m, %{node: "L2"}} <- map, do: m
library = Enum.reject(l2, &MapSet.member?(rehomed, &1)) |> MapSet.new()
IO.puts("library files: #{MapSet.size(library)}, re-homed: #{MapSet.size(rehomed)}")
module_of = modules

for {path, refs} <- Enum.sort(graph), from = module_of[path], MapSet.member?(library, from),
    {to_path, kind} <- Enum.sort(refs), to = module_of[to_path], not MapSet.member?(library, to) do
  IO.puts("#{from} -> #{to} (#{kind})")
end
