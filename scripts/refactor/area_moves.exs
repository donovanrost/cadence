# Prints the move manifest of an extraction node from the area map (X0 design section 10.1).
#
#   mise exec -- elixir scripts/refactor/area_moves.exs <area> [--layer Management|Control|Data|Reads]... [--only Feature,...]
#
# One prefix rule per feature of `<area>` that has not reached its target yet, in the rule syntax of
# `scripts/refactor/move.exs` with its `@ <app>` target-app suffix:
#
#   Cadence.Management.Spacecraft.* -> Cadence.Fleet.Spacecraft.* @ cadence_fleet
#
# `--layer` keeps the features of the given layers (the two halves of E4, E6 and E11 are
# `--layer Management` and the other three). Features whose target is `:dissolve` are
# printed as comments: W1 replaces them with the in-place names. Nothing is written;
# redirect the output to a manifest file and run `scripts/refactor/move.exs` on it.

{opts, args, _} = OptionParser.parse(System.argv(), strict: [layer: :keep, only: :string])

area =
  case args do
    [area] -> String.to_atom(area)
    _ -> raise "usage: area_moves.exs <area> [--layer L]... [--only A,B]"
  end

root = System.cmd("git", ["rev-parse", "--show-toplevel"]) |> elem(0) |> String.trim()
{map, _} = Code.eval_file(Path.join(root, "apps/cadence_platform/priv/architecture/area_map.exs"))
layers = for {:layer, l} <- opts, do: l
only = opts |> Keyword.get(:only, "") |> String.split(",", trim: true)

app = if area == :platform, do: "cadence_platform", else: "cadence_#{area}"

map
|> Enum.sort()
|> Enum.filter(fn {key, entry} ->
  [layer, feature] = String.split(key, ".", parts: 2)

  elem(entry, 0) == area and tuple_size(entry) == 3 and
    (layers == [] or layer in layers) and (only == [] or feature in only)
end)
|> Enum.each(fn {key, {_area, _role, target}} ->
  case target do
    target when is_binary(target) ->
      IO.puts("Cadence.#{key}.* -> Cadence.#{target}.* @ #{app}")

    other ->
      IO.puts("# #{key}: target #{inspect(other)}; its rules come from the node that resolves it")
  end
end)
