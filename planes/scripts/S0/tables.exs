Application.load(:cadence)
mods = Application.spec(:cadence, :modules)

rows =
  for m <- mods,
      Code.ensure_loaded?(m),
      function_exported?(m, :__schema__, 1),
      src = m.__schema__(:source),
      is_binary(src) do
    {src, inspect(m), Cadence.Platform.Architecture.Layer.classify(inspect(m)),
     m.__schema__(:prefix)}
  end

for {src, m, l, pfx} <- Enum.sort(rows), do: IO.puts("#{src}\t#{l}\t#{m}\t#{inspect(pfx)}")
