defmodule Cadence.Platform.Architecture.SqlTables do
  @moduledoc """
  The raw-SQL string-table check (DEC-ORCH-13.5): a feature that names another feature's table
  in a string gets around the schema-internal rule, so the strings are scanned too.

  Ownership comes from the compiled schemas: `module.__schema__(:source)` and `:prefix` of every
  module in the graph that exports them, so `schema "x"` and its variants need no regex over source.
  A table with two owning features is itself a finding, and so is a schema module whose
  `@schema_prefix` is not its area's Postgres schema (`prefix_findings/3`).

  Every table lives in its area's schema and the database has no `search_path` fallback, so a
  table name in SQL must carry its owner's schema (DEC-ORCH-25, DB node): an unqualified name, a
  qualifier that is not the owner's schema and a qualified table nobody owns are findings. A string
  source (`x in "table"`, `insert_all("table", ...)`) carries its schema in the `prefix:` option of
  its call.

  The cross-schema rule (ADR-026 sections 4 and 7): a file reads and writes only the tables of its
  own area's schema, Platform's, and the fleet directory's views. Naming a table of another
  area's schema is a finding, whatever the feature's role: a statement that needs another area's
  data moves to the area that owns it, or joins the directory views for identity. A file has an
  area when its feature is in the area map (`file.area`, the schema name); without one (a unit
  test) the rule is skipped.

  Scanned, per production file outside composition:
    * every string literal (heredocs and sigils included, doc attributes excluded) that carries a
      SQL verb: tables after `FROM`, `JOIN`, `INTO`, `UPDATE`, `DELETE FROM`, `TRUNCATE`,
      `LOCK TABLE` and `REFERENCES`;
    * Ecto string sources: `x in "table"` and `x in {"table", Schema}` (in `from`, `join` and the
      keyword joins of a `from`);
    * `Repo.insert_all("table", ...)`.

  Rule within one area (ADR-026 section 7): a statement of any role may *read* (and so join) the
  tables of all the area's features. A write verb on a table of another feature is a finding,
  except that a feature the area map gives the `read` role may write the tables of other `read`
  features. Any feature may read the fleet directory's views (ADR-026 section 4).

  Known gaps (text, not data flow): a table name built by interpolation, a comma-joined `FROM a, b`
  list past its first table, and SQL assembled across several literals.
  """

  alias Cadence.Platform.Architecture.{AreaMap, Finding, Layer}

  @schemas ~w(platform mission_runtime models fleet data_connections ground_network contacts
                 contact_planning telemetry commanding workspace attention)
  @qualified ~S|(?:ONLY\s+)?(?:"?([a-z_][a-z0-9_]*)"?\.)?"?([a-z_][a-z0-9_]*)"?|
  @mention Regex.compile!(
             ~S"\b(?:FROM|JOIN|INTO|UPDATE|TRUNCATE(?:\s+TABLE)?|LOCK\s+TABLE|REFERENCES)\s+" <>
               @qualified,
             "i"
           )
  @write Regex.compile!(
           ~S"\b(?:INSERT\s+INTO|UPDATE|DELETE\s+FROM|TRUNCATE(?:\s+TABLE)?)\s+" <> @qualified,
           "i"
         )
  @verb ~r/\b(?:SELECT|INSERT|UPDATE|DELETE|TRUNCATE|LOCK|WITH)\b/i
  @doc_attributes [:moduledoc, :doc, :typedoc]
  @join_keys [:join, :inner_join, :left_join, :right_join, :full_join, :cross_join]
  @join_options [:prefix, :on, :as, :hints]

  @type access :: :read | :write
  # The schema a SQL string or source names: nil (none), a schema name, or :schema (a
  # `{"table", Schema}` source takes the prefix of its schema module).
  @type qualifier :: String.t() | :schema | nil
  @type owner :: {String.t(), String.t() | nil}

  @doc """
  `table => {owning module name, its schema prefix}` for every module in `module_names` that is an
  Ecto schema, plus the tables that have owners in two features (`{table, [module]}`).
  """
  @spec owners([String.t()]) :: {%{String.t() => owner()}, [{String.t(), [String.t()]}]}
  def owners(module_names) do
    pairs =
      for name <- module_names,
          {source, prefix} = schema_source(name),
          source != nil,
          do: {source, {name, prefix}}

    grouped = Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1))

    conflicts =
      for {table, owners} <- grouped,
          owners
          |> Enum.map(fn {name, _prefix} -> Layer.feature_key(name) end)
          |> Enum.uniq()
          |> length() > 1,
          do: {table, owners |> Enum.map(&elem(&1, 0)) |> Enum.sort()}

    {Map.new(grouped, fn {table, owners} -> {table, Enum.min(owners)} end), conflicts}
  end

  defp schema_source(name) do
    module = Module.concat([name])

    if Code.ensure_loaded?(module) and function_exported?(module, :__schema__, 1) do
      {module.__schema__(:source), module.__schema__(:prefix)}
    else
      {nil, nil}
    end
  end

  @doc """
  Findings for `files` (a list of `%{path, module, layer, feature}` maps) given the table owners
  and a function that reads a file's source.
  """
  @spec findings([map()], %{String.t() => owner()}, (String.t() -> String.t() | nil)) ::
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

  @doc """
  Findings for schema modules whose `@schema_prefix` is not their area's Postgres schema
  (`module_names` are the compiled modules of the graph).
  """
  @spec prefix_findings([String.t()], [map()], %{String.t() => String.t()}) :: [Finding.t()]
  def prefix_findings(module_names, files, schema_map \\ %{}) do
    by_module = Map.new(files, &{&1.module, &1})

    for name <- module_names,
        {source, prefix} = schema_source(name),
        source != nil,
        file = Map.get(by_module, name),
        expected = expected_schema(file, schema_map),
        expected != nil,
        prefix != expected do
      Finding.between(
        :schema_prefix,
        file,
        file,
        "schema prefix #{inspect(prefix)} of table #{source} must be #{inspect(expected)}"
      )
    end
  end

  # The schema of a table is the one its owner's row of `scripts/db/schema_map.tsv` says, which is
  # the schema of the owner's area. Without a row (a unit test, a module the file does not list)
  # the file's area decides.
  defp expected_schema(file, schema_map) do
    case Map.get(schema_map, file.module) do
      schema when is_binary(schema) -> schema
      nil -> Map.get(file, :area)
    end
  end

  @doc "`owner module => schema` from the second and third columns of `scripts/db/schema_map.tsv`."
  @spec schema_map(Path.t()) :: %{String.t() => String.t()}
  def schema_map(repo_root) do
    path = Path.join(repo_root, "scripts/db/schema_map.tsv")

    case File.read(path) do
      {:ok, text} ->
        for line <- text |> String.split("\n", trim: true) |> Enum.drop(1),
            [_old, schema, owner | _] <- [String.split(line, "\t")],
            into: %{},
            do: {owner, schema}

      {:error, _} ->
        %{}
    end
  end

  defp scanned?(%{module: module, layer: layer}),
    do: module != nil and layer not in [nil, :composition]

  defp file_findings(file, owners, by_module, source) do
    Enum.flat_map(accesses(source), fn {qualifier, table, access} ->
      access_findings(file, owners, by_module, {qualifier, table, access})
    end)
  end

  defp access_findings(file, owners, by_module, {qualifier, table, access}) do
    case Map.get(owners, table) do
      nil ->
        unowned_findings(file, qualifier, table)

      {module, schema} ->
        owned_findings(file, Map.get(by_module, module), schema, {qualifier, table, access})
    end
  end

  # A table nobody owns is fine unless the SQL names it in one of the areas' schemas.
  defp unowned_findings(file, qualifier, table) when qualifier in @schemas do
    [
      Finding.between(
        :sql_table,
        file,
        file,
        "table #{qualifier}.#{table} has no owning schema module"
      )
    ]
  end

  defp unowned_findings(_file, _qualifier, _table), do: []

  defp owned_findings(_file, nil, _schema, _access), do: []

  defp owned_findings(file, owner, schema, {qualifier, table, access}) do
    cond do
      qualifier == nil ->
        [
          Finding.between(
            :sql_table,
            file,
            owner,
            "table #{table} is unqualified, and no search_path resolves it: write #{schema}.#{table}"
          )
        ]

      qualifier not in [:schema, schema] ->
        [
          Finding.between(
            :sql_table,
            file,
            owner,
            "table #{table} is in schema #{schema}, not #{qualifier}"
          )
        ]

      cross_schema?(file, schema, table) ->
        [
          Finding.between(
            :sql_table,
            file,
            owner,
            "table #{schema}.#{table} is in another area's schema than #{file.area}: " <>
              "#{access} in a SQL string; only the area's own tables, Platform's and the fleet directory views"
          )
        ]

      foreign?(file, owner, access) ->
        [
          Finding.between(
            :sql_table,
            file,
            owner,
            "table #{table} belongs to #{owner.feature}; #{access} in a SQL string"
          )
        ]

      true ->
        []
    end
  end

  # A file with an area names only its own schema's tables, Platform's, and the fleet directory's views.
  defp cross_schema?(file, schema, table) do
    area = Map.get(file, :area)

    area != nil and schema not in [area, "platform"] and
      {schema, table} not in AreaMap.directory_views()
  end

  defp foreign?(file, owner, access) do
    cond do
      file.feature == owner.feature -> false
      access == :read and directory?(owner) -> false
      access == :read and same_area?(file, owner) -> false
      reader?(file) -> access == :write and not reader?(owner)
      true -> true
    end
  end

  # Both features are in one area (the schema name): a statement may join all of the area's tables.
  defp same_area?(file, owner) do
    area = Map.get(file, :area)
    area != nil and area == Map.get(owner, :area)
  end

  # A feature the area map gives the `read` role: it may write the other read features' tables.
  defp reader?(file), do: Map.get(file, :read?, false)

  defp directory?(owner), do: AreaMap.directory_feature?(owner.feature)

  @doc """
  The `{qualifier, table, access}` triples a source file names, deduplicated; writes win over
  reads.
  """
  @spec accesses(String.t()) :: [{qualifier(), String.t(), access()}]
  def accesses(source) do
    case Code.string_to_quoted(source) do
      {:ok, ast} -> ast |> collect() |> Enum.reduce(%{}, &merge_access/2) |> flatten()
      {:error, _} -> []
    end
  end

  defp merge_access({qualifier, table, access}, acc) do
    Map.update(acc, {qualifier, table}, access, fn old ->
      if :write in [old, access], do: :write, else: :read
    end)
  end

  defp flatten(acc), do: for({{qualifier, table}, access} <- acc, do: {qualifier, table, access})

  defp collect(ast) do
    {_ast, found} =
      Macro.prewalk(ast, [], fn
        {:@, _, [{attribute, _, _}]}, acc when attribute in @doc_attributes ->
          {nil, acc}

        node, acc ->
          {node, taken} = take_sources(node)
          {node, acc ++ taken ++ node_accesses(node)}
      end)

    found
  end

  # `from(x in "t", prefix: "s", ...)`, `join(q, :left, [a], b in "t", prefix: "s", on: ...)` and
  # the keyword joins `left_join: b in "t", prefix: "s"`: a source is read together with its
  # `prefix:` option, then replaced by its binding so the plain `in` rule does not see it again.
  defp take_sources({name, meta, [_ | _] = args}) when name in [:from, :join] do
    prefix = args |> Enum.filter(&Keyword.keyword?/1) |> Enum.find_value(&keyword_prefix/1)

    {args, taken} =
      Enum.map_reduce(args, [], fn
        {:in, _, [binding, source]}, taken -> {binding, taken ++ source_accesses(source, prefix)}
        arg, taken -> {arg, taken}
      end)

    {{name, meta, args}, taken}
  end

  defp take_sources(list) when is_list(list), do: keyword_join_sources(list, [], [])
  defp take_sources(node), do: {node, []}

  defp keyword_join_sources([], done, taken), do: {Enum.reverse(done), taken}

  defp keyword_join_sources([{key, {:in, _, [binding, source]}} | rest], done, taken)
       when key in @join_keys do
    {options, rest} = Enum.split_while(rest, &join_option?/1)
    accesses = source_accesses(source, keyword_prefix(options))
    keyword_join_sources(rest, Enum.reverse(options, [{key, binding} | done]), taken ++ accesses)
  end

  defp keyword_join_sources([item | rest], done, taken),
    do: keyword_join_sources(rest, [item | done], taken)

  defp join_option?({key, _value}), do: key in @join_options
  defp join_option?(_other), do: false

  defp keyword_prefix(keyword) when is_list(keyword) do
    case List.keyfind(keyword, :prefix, 0) do
      {:prefix, prefix} when is_binary(prefix) -> prefix
      _ -> nil
    end
  end

  defp node_accesses({:in, _, [_binding, source]}), do: source_accesses(source, nil)

  defp node_accesses({{:., _, [{:__aliases__, _, segments}, :insert_all]}, _, [source | rest]}) do
    if List.last(segments) == :Repo do
      prefix = rest |> Enum.filter(&Keyword.keyword?/1) |> Enum.find_value(&keyword_prefix/1)
      for {qualifier, table, _} <- source_accesses(source, prefix), do: {qualifier, table, :write}
    else
      []
    end
  end

  defp node_accesses({:sigil_SQL, _, [{:<<>>, _, parts}, _]}), do: sql_accesses(parts)
  defp node_accesses({:<<>>, _, parts}), do: sql_accesses(parts)
  defp node_accesses(text) when is_binary(text), do: sql_accesses([text])
  defp node_accesses(_node), do: []

  defp source_accesses(table, prefix) when is_binary(table), do: [{prefix, table, :read}]

  defp source_accesses({table, _schema}, _prefix) when is_binary(table),
    do: [{:schema, table, :read}]

  defp source_accesses(_other, _prefix), do: []

  defp sql_accesses(parts) do
    text = parts |> Enum.filter(&is_binary/1) |> Enum.join("\u0000")

    if Regex.match?(@verb, text) do
      Enum.map(tables(@write, text), fn {qualifier, table} -> {qualifier, table, :write} end) ++
        Enum.map(tables(@mention, text), fn {qualifier, table} -> {qualifier, table, :read} end)
    else
      []
    end
  end

  defp tables(regex, text) do
    regex
    |> Regex.scan(text)
    |> Enum.map(fn [_, qualifier, table] -> {qualifier(qualifier), String.downcase(table)} end)
  end

  defp qualifier(""), do: nil
  defp qualifier(name), do: String.downcase(name)
end
