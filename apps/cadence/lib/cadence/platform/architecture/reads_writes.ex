defmodule Cadence.Platform.Architecture.ReadsWrites do
  @moduledoc """
  Detects Reads code that writes another layer's schema (ADR-025 section 5: Reads may use
  any plane's schemas for reads only).

  The compiled graph has no call-level information, so this is a proxy: the source is parsed
  and, inside **one function clause**, a candidate schema module is flagged when it is named
  together with a `Repo` write (`insert`, `update`, `delete`, their `!`/`_all` forms,
  `insert_or_update`) or any `Ecto.Multi` call. Names are resolved through the file's `alias`
  forms.

  Known gap: a changeset or query built in one function and written in another is not seen,
  and a write whose target is only a variable is not tied to a schema. Writes to Reads' own
  tables are never flagged because only the candidates (foreign schemas) are tracked. Reads
  tests and review cover the gap; a data-flow analysis is not worth it for a rule with this
  few cases.
  """

  @writes ~w(insert insert! update update! delete delete! insert_all update_all delete_all
             insert_or_update insert_or_update!)a
  @defs [:def, :defp, :defmacro, :defmacrop]

  @doc "The subset of `candidates` (module names) written in one clause of `source`."
  @spec written(String.t(), MapSet.t(String.t())) :: MapSet.t(String.t())
  def written(source, candidates) do
    case Code.string_to_quoted(source) do
      {:ok, ast} ->
        aliases = collect_aliases(ast)

        {_ast, found} =
          Macro.prewalk(ast, MapSet.new(), fn
            {kind, _meta, [_head, _body]} = clause, acc when kind in @defs ->
              {clause, MapSet.union(acc, clause_written(clause, aliases, candidates))}

            node, acc ->
              {node, acc}
          end)

        found

      {:error, _} ->
        MapSet.new()
    end
  end

  defp clause_written(clause, aliases, candidates) do
    {_ast, {mentions, write?}} =
      Macro.prewalk(clause, {MapSet.new(), false}, fn
        {:__aliases__, _meta, segments} = node, {mentions, write?} ->
          {node, {MapSet.put(mentions, resolve(segments, aliases)), write?}}

        {{:., _, [{:__aliases__, _, segments}, function]}, _, _} = node, {mentions, write?} ->
          {node, {mentions, write? or write_call?(resolve(segments, aliases), function)}}

        node, acc ->
          {node, acc}
      end)

    if write?, do: MapSet.intersection(mentions, candidates), else: MapSet.new()
  end

  defp write_call?(module, function) do
    (String.ends_with?(module, "Repo") and function in @writes) or module == "Ecto.Multi"
  end

  defp collect_aliases(ast) do
    {_ast, aliases} =
      Macro.prewalk(ast, %{}, fn
        {:alias, _, [{{:., _, [{:__aliases__, _, base}, :{}]}, _, list}]} = node, acc ->
          added = for {:__aliases__, _, tail} <- list, into: %{}, do: {hd(tail), base ++ tail}
          {node, Map.merge(acc, added)}

        {:alias, _, [{:__aliases__, _, segments}, [as: {:__aliases__, _, [name]}]]} = node, acc ->
          {node, Map.put(acc, name, segments)}

        {:alias, _, [{:__aliases__, _, segments}]} = node, acc ->
          {node, Map.put(acc, List.last(segments), segments)}

        node, acc ->
          {node, acc}
      end)

    aliases
  end

  defp resolve([first | rest] = segments, aliases) do
    case Map.fetch(aliases, first) do
      {:ok, expanded} -> Enum.map_join(expanded ++ rest, ".", &to_string/1)
      :error -> Enum.map_join(segments, ".", &to_string/1)
    end
  end
end
