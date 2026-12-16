#!/usr/bin/env elixir
# The test inventory of an area (X0 design section 12): which test files an extraction node has to move
# by hand, because the move tool's `<Old>Test` rule and prefix rules do not reach them.
#
#   mise exec -- elixir scripts/refactor/tests_of.exs <area> [--map <area_map.exs>] [--root <repo>]
#
# `<area>` is a map atom (`fleet`, `contact_planning`, ...). The tool lists each test file of the layer
# apps and the root (`apps/*/{test,plane_test}`; web and simulator tests are not moved, their
# references are rewritten) whose first module is not covered by a move rule of any feature (it is
# neither a feature's module nor under it, and not `<module>Test`), and whose most-named feature
# (alias, struct, call: any `Cadence.<Layer>.<Feature>` reference, ties by key) belongs to the area.
# Those are the files named after what they test rather than where it lives
# (`FleetStatusDegradedTest`, `UplinkCLCWReadinessTest`, `Integration.Configuration.*`), about a
# hundred of them over the layer apps.
#
# It prints one line per file (path, first module, the features it names with counts) and then a
# suggested rule per file for the node's manifest. It changes nothing and does not run anything. The
# suggested name is a starting point: the node decides the final one.
System.put_env("PLANES_MOVE_LIB", "1")
Code.require_file("move.exs", __DIR__)

alias Planes.Move.Inventory

{opts, args, _} = OptionParser.parse(System.argv(), strict: [map: :string, root: :string])

area =
  case args do
    [a] ->
      String.to_atom(a)

    _ ->
      IO.puts(
        :stderr,
        "usage: elixir scripts/refactor/tests_of.exs <area> [--map file] [--root dir]"
      ) && System.halt(2)
  end

root =
  opts[:root] ||
    System.cmd("git", ["rev-parse", "--show-toplevel"]) |> elem(0) |> String.trim()

map_path = opts[:map] || Path.join(root, "apps/cadence_platform/priv/architecture/area_map.exs")
{map, _} = Code.eval_file(map_path)

# feature key => {area, old module prefix, new module prefix}
features =
  for {key, entry} <- map, into: %{} do
    target =
      if tuple_size(entry) == 3 and is_binary(elem(entry, 2)), do: elem(entry, 2), else: key

    {key, {elem(entry, 0), "Cadence." <> key, "Cadence." <> target}}
  end

if not Enum.any?(features, fn {_, {a, _, _}} -> a == area end) do
  IO.puts(:stderr, "no features of #{area} in #{map_path}")
  System.halt(2)
end

covered? = fn name ->
  Enum.any?(features, fn {_, {_, old, _}} ->
    name == old or name == old <> "Test" or String.starts_with?(name, old <> ".")
  end)
end

app = "cadence_#{area}"
moved_apps = ~r{^apps/(?!cadence_web/|cadence_simulator/)}

rows =
  for f <- Inventory.scan(root),
      f.kind == :test,
      f.ext == ".exs",
      f.primary != nil,
      Regex.match?(moved_apps, f.path),
      name = Enum.join(f.primary, "."),
      not covered?.(name),
      text = File.read!(Path.join(root, f.path)),
      counts =
        for(
          {key, {_, old, _}} <- features,
          n = length(Regex.scan(~r/\b#{Regex.escape(old)}(?![A-Za-z0-9_])/, text)),
          n > 0,
          do: {key, n}
        )
        |> Enum.sort_by(fn {key, n} -> {-n, key} end),
      match?([_ | _], counts),
      elem(features[elem(hd(counts), 0)], 0) == area do
    {f.path, name, counts}
  end
  |> Enum.sort()

for {path, name, counts} <- rows do
  named = Enum.map_join(counts, " ", fn {key, n} -> "#{key}(#{n})" end)
  IO.puts("#{path}\t#{name}\t#{named}")
end

IO.puts("\n# suggested rules (the most-named feature decides the namespace)")

for {_path, name, [{key, _} | _]} <- rows do
  {_, _, new_prefix} = Map.fetch!(features, key)
  last = name |> String.split(".") |> List.last()
  IO.puts("#{name} -> #{new_prefix}.#{last} @ #{app}")
end

IO.puts("\n# #{length(rows)} off-convention test file(s) of #{area}")
