# D5: remove public functions that nothing references (lib, test, config, docs).
#
# Usage: elixir remove_functions.exs <list>
# With D5_PRIVATE=1 the named functions are private (defp) ones instead (unused-helper warnings).
# Each list line is `Module.fun/arity|path/to/file.ex`. Every clause of `fun` (all arities) is
# removed from the file together with the @doc/@spec nodes and comment lines directly above it.
# The AST gives exact line ranges; `mix format` and the compile afterwards check the result.
[list] = System.argv()

by_file =
  list
  |> File.read!()
  |> String.split("\n", trim: true)
  |> Enum.map(fn line ->
    [sig, path] = String.split(line, "|")
    [_, name] = Regex.run(~r/\.([a-z_]\w*[?!]?)\/\d+$/, sig)
    {path, String.to_atom(name)}
  end)
  |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

last_line = fn node ->
  {_, max} =
    Macro.prewalk(node, 0, fn
      {_, meta, _} = n, acc when is_list(meta) ->
        l = max(meta[:line] || 0, max(get_in(meta, [:end, :line]) || 0, get_in(meta, [:end_of_expression, :line]) || 0))
        {n, max(acc, l)}

      n, acc ->
        {n, acc}
    end)

  max
end

for {path, names} <- by_file do
  src = File.read!(path)
  lines = String.split(src, "\n")
  {:ok, ast} = Code.string_to_quoted(src, columns: true, token_metadata: true)

  {:defmodule, _, [_, [do: body]]} = ast
  items = case body do {:__block__, _, items} -> items; one -> [one] end
  names = MapSet.new(names)

  ranges =
    items
    |> Enum.with_index()
    |> Enum.flat_map(fn {item, idx} ->
      kinds = if System.get_env("D5_PRIVATE"), do: [:defp], else: [:def, :defmacro, :defdelegate]

      name =
        case item do
          {kind, _, [{:when, _, [{n, _, _} | _]} | _]} -> if kind in kinds, do: n
          {kind, _, [{n, _, _} | _]} -> if kind in kinds, do: n
          _ -> nil
        end

      if name in names do
        {_, meta, _} = item
        first = meta[:line]
        # attribute nodes (@doc, @spec of this name, @impl) directly above
        first =
          items
          |> Enum.take(idx)
          |> Enum.reverse()
          |> Enum.reduce_while(first, fn
            {:@, m, [{attr, _, _}]}, _acc when attr in [:doc, :impl] ->
              {:cont, m[:line]}

            {:@, m, [{:spec, _, [{:"::", _, [{n, _, _} | _]}]}]}, _acc when n == name ->
              {:cont, m[:line]}

            {:@, m, [{:spec, _, [{:when, _, [{:"::", _, [{n, _, _} | _]} | _]}]}]}, _acc when n == name ->
              {:cont, m[:line]}

            _, acc ->
              {:halt, acc}
          end)

        [{first, last_line.(item)}]
      else
        []
      end
    end)

  # include comment lines directly above each range
  ranges =
    Enum.map(ranges, fn {first, last} ->
      first =
        Stream.iterate(first - 1, &(&1 - 1))
        |> Enum.reduce_while(first, fn ln, acc ->
          if ln >= 1 and String.starts_with?(String.trim(Enum.at(lines, ln - 1)), "#"), do: {:cont, ln}, else: {:halt, acc}
        end)

      {first, last}
    end)

  drop = ranges |> Enum.flat_map(fn {a, b} -> Enum.to_list(a..b) end) |> MapSet.new()

  kept =
    lines
    |> Enum.with_index(1)
    |> Enum.reject(fn {_, i} -> MapSet.member?(drop, i) end)
    |> Enum.map(&elem(&1, 0))

  File.write!(path, Enum.join(kept, "\n"))
  IO.puts("#{path}: removed #{length(ranges)} definitions (#{names |> Enum.join(", ")})")
end
