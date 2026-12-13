defmodule Cadence.Platform.Architecture.ConfigInversion do
  @moduledoc """
  The config-inversion check (DEC-SP-4, DEC-ORCH-13.4). A `config :cadence, :key, Module`
  value that a lower layer reads with `Application.get_env(:cadence, :key)` hides a dependency
  from the compiler. It is allowed only as a documented inversion:

    * the reader's layer owns a behaviour (a module with `@callback`s) whose `@moduledoc` carries
      the exact line `Inversion (DEC-SP-4): config :cadence, :<key>`;
    * the configured module implements that behaviour (`@behaviour`);
    * one layer reads the key: a key read by two layers needing the inversion is a finding.

  The reader names only the behaviour (the direction and surface rules already fail a file that
  references the implementation). The check applies to a key only when the configured module's
  layer is one the reader's layer may not depend on (`Layer.allowed?/2`); configuration that names
  a module in an allowed direction needs no inversion.

  Pure over its inputs: the config values, the file facts and a function that describes a module
  (`describe/1` is the real one; tests pass a map lookup).
  """

  alias Cadence.Platform.Architecture.{Finding, Layer}

  @readers ~w(get_env fetch_env fetch_env! compile_env compile_env!)a

  @type described :: %{doc: String.t() | nil, callbacks?: boolean(), behaviours: [String.t()]}

  @doc "`key => [module names]` from the `config :cadence` calls of config source files."
  @spec config_values([String.t()]) :: %{atom() => [String.t()]}
  def config_values(sources) do
    Enum.reduce(sources, %{}, fn source, acc ->
      case Code.string_to_quoted(source) do
        {:ok, ast} -> merge(acc, ast_values(ast))
        {:error, _} -> acc
      end
    end)
  end

  defp ast_values(ast) do
    {_ast, values} =
      Macro.prewalk(ast, [], fn
        {:config, _, [:cadence, key, value]} = node, acc when is_atom(key) ->
          {node, [{key, modules(value)} | acc]}

        {:config, _, [:cadence, keyword]} = node, acc when is_list(keyword) ->
          {node, for({key, value} <- keyword, is_atom(key), do: {key, modules(value)}) ++ acc}

        node, acc ->
          {node, acc}
      end)

    values
  end

  defp modules(value) do
    {_ast, names} =
      Macro.prewalk(value, [], fn
        {:__aliases__, _, segments} = node, acc ->
          {node, [Enum.map_join(segments, ".", &to_string/1) | acc]}

        node, acc ->
          {node, acc}
      end)

    names
  end

  defp merge(into, pairs),
    do: Enum.reduce(pairs, into, fn {k, v}, acc -> Map.update(acc, k, v, &(&1 ++ v)) end)

  @doc """
  Findings for `files` (maps with `:path`, `:module`, `:layer`, `:feature`), the `config_values/1`
  map, a source reader and a `describe` function.
  """
  @spec findings(
          [map()],
          %{atom() => [String.t()]},
          (String.t() -> String.t() | nil),
          (String.t() -> described() | nil)
        ) :: [Finding.t()]
  def findings(files, values, read_source, describe) do
    by_module = Map.new(files, &{&1.module, &1})

    reads =
      for file <- files,
          file.module != nil and file.layer not in [nil, :composition],
          key <- keys_read(read_source.(file.path) || ""),
          Map.has_key?(values, key),
          do: {file, key}

    violations =
      for {file, key} <- reads,
          impl <- values[key] |> Enum.uniq() |> Enum.map(&by_module[&1]) |> Enum.reject(&is_nil/1),
          impl.layer not in [nil, :composition],
          not Layer.allowed?(file.layer, impl.layer),
          do: {file, key, impl}

    layers_by_key =
      violations |> Enum.group_by(&elem(&1, 1), fn {file, _, _} -> file.layer end)

    Enum.flat_map(violations, fn {file, key, impl} ->
      problem(file, key, impl, files, describe, Enum.uniq(layers_by_key[key]))
    end)
  end

  defp problem(file, key, impl, files, describe, layers) do
    cond do
      length(layers) > 1 ->
        [
          finding(
            file,
            impl,
            key,
            "read by #{length(layers)} layers; one layer owns the behaviour"
          )
        ]

      behaviour = find_behaviour(file.layer, key, files, describe) ->
        if behaviour.module in (describe.(impl.module) || %{behaviours: []}).behaviours,
          do: [],
          else: [
            finding(file, impl, key, "#{impl.module} does not implement #{behaviour.module}")
          ]

      true ->
        [
          finding(
            file,
            impl,
            key,
            "#{file.layer} reads a #{impl.layer} module through config; add a #{file.layer} " <>
              "behaviour whose moduledoc has `#{marker(key)}`"
          )
        ]
    end
  end

  defp find_behaviour(layer, key, files, describe) do
    marker = Regex.compile!("^\\s*" <> Regex.escape(marker(key)) <> "\\b", "m")

    Enum.find(files, fn candidate ->
      candidate.layer == layer and candidate.module != nil and
        match?(%{doc: doc, callbacks?: true} when is_binary(doc), describe.(candidate.module)) and
        Regex.match?(marker, describe.(candidate.module).doc)
    end)
  end

  @doc "The moduledoc line that documents an inversion of `key`."
  @spec marker(atom()) :: String.t()
  def marker(key), do: "Inversion (DEC-SP-4): config :cadence, :#{key}"

  defp finding(file, impl, key, label),
    do: Finding.between(:config_inversion, file, impl, "config :cadence, :#{key}: #{label}")

  defp keys_read(source) do
    case Code.string_to_quoted(source) do
      {:ok, ast} ->
        {_ast, keys} =
          Macro.prewalk(ast, [], fn
            {{:., _, [{:__aliases__, _, [:Application]}, function]}, _, [:cadence, key | _]} =
                node,
            acc
            when function in @readers and is_atom(key) ->
              {node, [key | acc]}

            node, acc ->
              {node, acc}
          end)

        Enum.uniq(keys)

      {:error, _} ->
        []
    end
  end

  @doc "Describes a compiled module: its moduledoc, whether it declares callbacks, its behaviours."
  @spec describe(String.t()) :: described() | nil
  def describe(name) do
    module = Module.concat([name])

    if Code.ensure_loaded?(module) do
      %{
        doc: moduledoc(module),
        callbacks?:
          function_exported?(module, :behaviour_info, 1) and
            module.behaviour_info(:callbacks) != [],
        behaviours:
          :attributes
          |> module.module_info()
          |> Keyword.get_values(:behaviour)
          |> List.flatten()
          |> Enum.map(&inspect/1)
      }
    end
  end

  defp moduledoc(module) do
    case Code.fetch_docs(module) do
      {:docs_v1, _, _, _, %{"en" => doc}, _, _} -> doc
      _ -> nil
    end
  end
end
