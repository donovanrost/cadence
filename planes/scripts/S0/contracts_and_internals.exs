import Mix.Compilers.Elixir, only: [read_manifest: 1, source: 2]
alias Cadence.Platform.Architecture.Layer
build = Mix.Project.build_path()
{_m, sources} = read_manifest(Path.join([build, "lib", "cadence", ".mix", "compile.elixir"]))

entries =
  for {path, rec} <- sources,
      String.starts_with?(path, "lib/"),
      do: %{
        path: path,
        modules: source(rec, :modules),
        refs:
          Enum.uniq(
            source(rec, :runtime_references) ++
              source(rec, :export_references) ++ source(rec, :compile_references)
          )
      }

index = for e <- entries, m <- e.modules, into: %{}, do: {m, e}

contracts? = fn name ->
  String.contains?(name, ".Contracts.") or String.ends_with?(name, ".Contracts")
end

rows =
  for e <- entries,
      m <- e.modules,
      name = inspect(m),
      contracts?.(name),
      r <- e.refs,
      rn = inspect(r),
      Map.has_key?(index, r),
      r != m,
      not contracts?.(rn),
      not String.starts_with?(rn, name),
      do: {name, rn}

# a Contracts module referencing its own feature's non-Contracts or another feature's non-Contracts
by_file = Enum.group_by(rows, &elem(&1, 0))

IO.puts(
  "contracts modules with non-Contracts refs into the app: #{map_size(by_file)}; edges #{length(rows)}"
)

for {n, rs} <- Enum.sort(by_file) do
  IO.puts(
    "#{n}: " <> (rs |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.take(5) |> Enum.join(", "))
  )
end

# same-layer cross-feature references to non-top non-Contracts (internal) modules
IO.puts("== same-layer cross-feature internal refs")

cnt =
  for e <- entries,
      m <- e.modules,
      name = inspect(m),
      l = Layer.prefix_layer(name),
      f = Layer.prefix_feature(name),
      r <- e.refs,
      rn = inspect(r),
      Map.has_key?(index, r),
      rl = Layer.prefix_layer(rn),
      rf = Layer.prefix_feature(rn),
      rl == l,
      rf != nil,
      rf != f,
      not Layer.public_surface?(rn),
      do: {l, name, rn}

by_layer = Enum.frequencies_by(cnt, &elem(&1, 0))
IO.inspect(by_layer, label: "refs by layer")

IO.inspect(cnt |> Enum.uniq_by(fn {_, a, b} -> {a, b} end) |> length(),
  label: "unique module pairs"
)

files =
  cnt
  |> Enum.map(fn {_, a, _} -> a |> String.split(".") |> Enum.take(3) |> Enum.join(".") end)
  |> Enum.uniq()
  |> length()

IO.inspect(files, label: "source features involved")

top =
  cnt
  |> Enum.frequencies_by(fn {l, _, r} ->
    {l, r |> String.split(".") |> Enum.take(3) |> Enum.join(".")}
  end)
  |> Enum.sort_by(&elem(&1, 1), :desc)
  |> Enum.take(25)

IO.inspect(top, label: "most-referenced internal features")
IO.puts("== purity rule: Contracts -> Contracts | Platform surface only")

bad =
  for {n, rn} <- rows,
      not (Layer.prefix_layer(rn) == :platform and Layer.public_surface?(rn)),
      do: {n, rn}

IO.puts(
  "offending modules: #{bad |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> length()}, edges #{length(bad)}"
)

for {n, rn} <- Enum.sort(bad), do: IO.puts("  #{n} -> #{rn}")
