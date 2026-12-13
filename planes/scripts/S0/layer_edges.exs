import Mix.Compilers.Elixir, only: [read_manifest: 1, source: 2]
alias Cadence.Platform.Architecture.Layer
root = File.cwd!() |> Path.join("../..") |> Path.expand()
build = Mix.Project.build_path()

load = fn app ->
  {_m, sources} =
    read_manifest(Path.join([build, "lib", Atom.to_string(app), ".mix", "compile.elixir"]))

  for {path, rec} <- sources do
    %{
      app: app,
      path: path,
      modules: source(rec, :modules),
      refs: %{
        runtime: source(rec, :runtime_references),
        export: source(rec, :export_references),
        compile: source(rec, :compile_references)
      }
    }
  end
end

entries = load.(:cadence) ++ load.(:cadence_web)
prod = Enum.filter(entries, &String.starts_with?(&1.path, "lib/"))
test_support = Enum.filter(entries, &String.starts_with?(&1.path, "test/"))
IO.puts("prod #{length(prod)} test_support #{length(test_support)} (all manifests)")
# module -> entry
index = for e <- entries, m <- e.modules, into: %{}, do: {m, e}

layer_of = fn e ->
  case e.modules do
    [] ->
      :none

    ms ->
      prim =
        Cadence.Platform.Architecture.CompiledGraph.primary_module(%{
          file: Path.join(Path.join(root, "apps/#{e.app}"), e.path),
          modules: ms
        })

      if String.starts_with?(e.path, "test/"),
        do: :support,
        else: Layer.classify(prim) || :unclassified
  end
end

mlayer = fn m ->
  s = inspect(m)
  Layer.classify(s)
end

# layer pair edges, per kind
edges =
  for e <- entries,
      {kind, mods} <- e.refs,
      m <- mods,
      t = Map.get(index, m),
      t.path != e.path or t.app != e.app,
      do: {layer_of.(e), layer_of.(t), kind, e, m, t}

by_pair = Enum.frequencies_by(edges, fn {a, b, k, _, _, _} -> {a, b} end)
IO.puts("== layer pair edge counts (file refs, prod+test_support, all kinds)")
for {{a, b}, n} <- Enum.sort(by_pair), do: IO.puts("#{a} -> #{b}: #{n}")
IO.puts("== test_support files by referenced layer set")
ts_paths = MapSet.new(test_support, & &1.path)

for e <- test_support do
  tos =
    for {_k, mods} <- e.refs,
        m <- mods,
        t = Map.get(index, m),
        t.path != e.path,
        t.app == e.app,
        into: MapSet.new(),
        do: layer_of.(t)

  IO.puts("#{e.path}\t#{Enum.sort(MapSet.to_list(tos)) |> Enum.join(",")}")
end

# prod edges from non-library layers to composition
IO.puts("== references to composition from layers")

for {a, b, k, e, m, t} <- edges, b == :composition, a not in [:composition, :web] do
  IO.puts("#{a} #{e.path} -> #{inspect(m)} (#{k})")
end

IO.puts("== web -> composition")

for {a, b, _k, e, m, _t} <- edges,
    a == :web,
    b == :composition,
    do: IO.puts("#{e.path} -> #{inspect(m)}")

IO.puts("== composition -> *")

for {a, b, _k, e, m, _t} <- Enum.uniq_by(edges, fn {a, b, _, e, m, _} -> {a, b, e.path, m} end),
    a == :composition,
    do: IO.puts("#{e.path} -> #{b} #{inspect(m)}")

IO.puts("== external app refs by layer (prod)")

appof = fn m ->
  case :code.which(m) do
    path when is_list(path) ->
      case Regex.run(~r{/lib/([^/]+)/ebin/}, List.to_string(path)) do
        [_, a] ->
          a

        _ ->
          case :code.which(m) do
            p2 ->
              if(List.to_string(p2) =~ "/otp/" or List.to_string(p2) =~ "erlang",
                do: "otp",
                else: "other"
              )
          end
      end

    :preloaded ->
      "otp"

    _ ->
      "unloaded"
  end
end

ext =
  for e <- prod,
      {_k, mods} <- e.refs,
      m <- mods,
      not Map.has_key?(index, m),
      l = layer_of.(e),
      do: {l, appof.(m), inspect(m)}

for {l, rows} <- Enum.group_by(ext, &elem(&1, 0)) |> Enum.sort() do
  per =
    rows
    |> Enum.uniq_by(fn {_, a, m} -> {a, m} end)
    |> Enum.group_by(&elem(&1, 1))
    |> Enum.map(fn {a, r} -> {a, length(r)} end)
    |> Enum.sort_by(&elem(&1, 1), :desc)

  IO.puts("#{l}: " <> Enum.map_join(per, ", ", fn {a, n} -> "#{a}(#{n})" end))
end

IO.puts("== unloaded/other")
for {l, a, m} <- Enum.uniq(ext), a in ["unloaded", "other"], do: IO.puts("#{l} #{a} #{m}")
