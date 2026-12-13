defmodule Cadence.Platform.Architecture.SqlTables do
  @moduledoc """
  The raw-SQL string-table check (DEC-ORCH-13.5): a feature that names another feature's table
  in a string gets around the schema-internal rule, so the strings are scanned too.

  Ownership comes from the compiled schemas: `module.__schema__(:source)` of every module in the
  graph that exports it, so `schema "x"` and its variants need no regex over source. A table with
  two owning features is itself a finding.

  Scanned, per production file outside composition:
    * every string literal (heredocs and sigils included, doc attributes excluded) that carries a
      SQL verb: tables after `FROM`, `JOIN`, `INTO`, `UPDATE`, `DELETE FROM`, `TRUNCATE`,
      `LOCK TABLE` and `REFERENCES`;
    * Ecto string sources: `x in "table"` and `x in {"table", Schema}`;
    * `Repo.insert_all("table", ...)`.

  Rule: a table owned by another feature is a finding, except that Reads may *read* any table
  (a Reads write verb on another layer's table is a finding). Same-layer tables of Reads' own
  schemas are free.

  Known gaps (text, not data flow): a table name built by interpolation, a comma-joined `FROM a, b`
  list past its first table, and SQL assembled across several literals.
  """

  alias Cadence.Platform.Architecture.Finding

  @mention ~r/\b(?:FROM|JOIN|INTO|UPDATE|TRUNCATE(?:\s+TABLE)?|LOCK\s+TABLE|REFERENCES)\s+(?:ONLY\s+)?"?(?:public\.)?([a-z_][a-z0-9_]*)"?/i
  @write ~r/\b(?:INSERT\s+INTO|UPDATE|DELETE\s+FROM|TRUNCATE(?:\s+TABLE)?)\s+(?:ONLY\s+)?"?(?:public\.)?([a-z_][a-z0-9_]*)"?/i
  @verb ~r/\b(?:SELECT|INSERT|UPDATE|DELETE|TRUNCATE|LOCK|WITH)\b/i
  @doc_attributes [:moduledoc, :doc, :typedoc]

  @type access :: :read | :write

  @doc """
  `table => owning module name` for every module in `module_names` that is an Ecto schema, plus
  the tables that have owners in two features (`{table, [module]}`).
  """
  @spec owners([String.t()]) :: {%{String.t() => String.t()}, [{String.t(), [String.t()]}]}
  def owners(module_names) do
    pairs =
      for name <- module_names,
          source = schema_source(name),
          do: {source, name}

    grouped = Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1))

    conflicts =
      for {table, names} <- grouped,
          names
          |> Enum.map(&Cadence.Platform.Architecture.Layer.feature_key/1)
          |> Enum.uniq()
          |> length() > 1,
          do: {table, Enum.sort(names)}

    {Map.new(grouped, fn {table, names} -> {table, names |> Enum.sort() |> hd()} end), conflicts}
  end

  defp schema_source(name) do
    module = Module.concat([name])

    if Code.ensure_loaded?(module) and function_exported?(module, :__schema__, 1) do
      module.__schema__(:source)
    end
  end

  @doc """
  Findings for `files` (a list of `%{path, module, layer, feature}` maps) given the table owners
  and a function that reads a file's source.
  """
  @spec findings([map()], %{String.t() => String.t()}, (String.t() -> String.t() | nil)) ::
          [Finding.t()]
  def findings(files, owners, read_source) do
    by_module = Map.new(files, &{&1.module, &1})

    Enum.flat_map(files, fn file ->
      if scanned?(file),
        do: file_findings(file, owners, by_module, read_source.(file.path) || ""),
        else: []
    end)
  end

  @doc "Findings for tables with owners in two features."
  @spec conflict_findings([{String.t(), [String.t()]}], [map()]) :: [Finding.t()]
  def conflict_findings(conflicts, files) do
    by_module = Map.new(files, &{&1.module, &1})

    for {table, [first, second | _] = names} <- conflicts do
      Finding.between(
        :sql_table,
        by_module[first],
        by_module[second],
        "table #{table} has schemas in two features: #{Enum.join(names, ", ")}"
      )
    end
  end

  defp scanned?(%{module: module, layer: layer}),
    do: module != nil and layer not in [nil, :composition]

  defp file_findings(file, owners, by_module, source) do
    for {table, access} <- accesses(source),
        owner = Map.get(by_module, Map.get(owners, table)),
        foreign?(file, owner, access) do
      Finding.between(
        :sql_table,
        file,
        owner,
        "table #{table} belongs to #{owner.feature}; #{access} in a SQL string"
      )
    end
  end

  defp foreign?(file, owner, access) do
    cond do
      file.feature == owner.feature and file.layer == owner.layer -> false
      file.layer == :reads -> access == :write and owner.layer != :reads
      true -> true
    end
  end

  @doc "The `{table, access}` pairs a source file names, deduplicated; writes win over reads."
  @spec accesses(String.t()) :: [{String.t(), access()}]
  def accesses(source) do
    case Code.string_to_quoted(source) do
      {:ok, ast} ->
        ast
        |> collect()
        |> Enum.reduce(%{}, fn {table, access}, acc ->
          Map.update(acc, table, access, fn old ->
            if :write in [old, access], do: :write, else: :read
          end)
        end)
        |> Enum.to_list()

      {:error, _} ->
        []
    end
  end

  defp collect(ast) do
    {_ast, found} =
      Macro.prewalk(ast, [], fn
        {:@, _, [{attribute, _, _}]}, acc when attribute in @doc_attributes ->
          {nil, acc}

        node, acc ->
          {node, acc ++ node_accesses(node)}
      end)

    found
  end

  defp node_accesses({:in, _, [_binding, source]}), do: source_access(source)

  defp node_accesses({{:., _, [{:__aliases__, _, segments}, :insert_all]}, _, [source | _]}) do
    if List.last(segments) == :Repo,
      do: for({table, _} <- source_access(source), do: {table, :write}),
      else: []
  end

  defp node_accesses({:sigil_SQL, _, [{:<<>>, _, parts}, _]}), do: sql_accesses(parts)
  defp node_accesses({:<<>>, _, parts}), do: sql_accesses(parts)
  defp node_accesses(text) when is_binary(text), do: sql_accesses([text])
  defp node_accesses(_node), do: []

  defp source_access(table) when is_binary(table), do: [{table, :read}]
  defp source_access({table, _schema}) when is_binary(table), do: [{table, :read}]
  defp source_access(_other), do: []

  defp sql_accesses(parts) do
    text = parts |> Enum.filter(&is_binary/1) |> Enum.join("\u0000")

    if Regex.match?(@verb, text) do
      writes = tables(@write, text)
      reads = tables(@mention, text)
      Enum.map(writes, &{&1, :write}) ++ Enum.map(reads, &{&1, :read})
    else
      []
    end
  end

  defp tables(regex, text),
    do: regex |> Regex.scan(text) |> Enum.map(fn [_, table] -> String.downcase(table) end)
end
