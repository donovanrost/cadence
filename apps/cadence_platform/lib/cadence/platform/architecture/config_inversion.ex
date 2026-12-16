defmodule Cadence.Platform.Architecture.ConfigInversion do
  @moduledoc """
  The config-inversion check (DEC-SP-4, DEC-ORCH-13.4). A `config <app>, :key, Module`
  value (`<app>` is `:cadence` or a layer app such as `:cadence_platform`) that a lower layer reads
  with `Application.get_env(<app>, :key)` hides a dependency from the compiler. It is allowed only as a documented inversion:

    * the reader's layer, or Platform (which every layer may use, so a key two layers read has one
      shared port), owns a behaviour (a module with `@callback`s) whose `@moduledoc` carries the
      exact line `Inversion (DEC-SP-4): config <app>, :<key>`.

  A key read by two layers needs a Platform behaviour; each layer's own behaviour covers only its
  own readers. A behaviour of the contribution package (`Cadence.Contribution.*`, a library every
  area may use) documents a key as well. The behaviour is a documented port: the check does not require every configured
  module to declare `@behaviour` (dispatch is by function name, and a module may serve several keys).

  The reader names only the behaviour (the direction and surface rules already fail a file that
  references the implementation). The check applies to a key only when the configured module's
  layer is one the reader's layer may not depend on (`Layer.allowed?/2`); configuration that names
  a module in an allowed direction needs no inversion.

  Pure over its inputs: the config values, the file facts and a function that describes a module
  (`describe/1` is the real one; tests pass a map lookup).
  """

  alias Cadence.Boundary.Modules
  alias Cadence.Platform.Architecture.{AreaMap, Finding, Layer}

  @readers ~w(get_env fetch_env fetch_env! compile_env compile_env!)a

  # The application namespaces of the configuration: the root's, each plane app's and each area
  # app's (`config :cadence_<area>`, X0 design 5.2).
  @apps Enum.uniq(
          ~w(cadence cadence_platform cadence_management cadence_data cadence_control cadence_reads)a ++
            for(area <- AreaMap.areas(), do: :"cadence_#{area}")
        )

  @type described :: %{doc: String.t() | nil, callbacks?: boolean()}

  @doc "`{app, key} => [module names]` from the `config <app>` calls of config source files."
  @spec config_values([String.t()]) :: %{{atom(), atom()} => [String.t()]}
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
        {:config, _, [app, key, value]} = node, acc when app in @apps and is_atom(key) ->
          {node, [{{app, key}, modules(value)} | acc]}

        {:config, _, [app, keyword]} = node, acc when app in @apps and is_list(keyword) ->
          {node,
           for({key, value} <- keyword, is_atom(key), do: {{app, key}, modules(value)}) ++ acc}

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
          %{{atom(), atom()} => [String.t()]},
          (String.t() -> String.t() | nil),
          (String.t() -> described() | nil),
          (map(), map() -> boolean())
        ) :: [Finding.t()]
  def findings(files, values, read_source, describe, allowed? \\ &layer_allowed?/2) do
    by_module = Map.new(files, &{&1.module, &1})

    reads =
      for file <- files,
          file.module != nil and file.layer not in [nil, :composition],
          {app, name} = key <- keys_read(read_source.(file.path) || ""),
          Map.has_key?(values, key),
          do: {file, {app, name}}

    violations =
      for {file, key} <- reads,
          impl <- values[key] |> Enum.uniq() |> Enum.map(&by_module[&1]) |> Enum.reject(&is_nil/1),
          impl.layer not in [nil, :composition],
          not allowed?.(file, impl),
          do: {file, key, impl}

    Enum.flat_map(violations, fn {file, key, impl} ->
      problem(file, key, impl, files, describe)
    end)
  end

  @doc "The layer rule: the reader's layer may depend on the implementation's (`Layer.allowed?/2`)."
  @spec layer_allowed?(map(), map()) :: boolean()
  def layer_allowed?(file, impl), do: Layer.allowed?(file.layer, impl.layer)

  defp problem(file, key, impl, files, describe) do
    if find_behaviour(file.layer, key, files, describe) do
      []
    else
      [
        finding(
          file,
          impl,
          key,
          "#{file.layer} reads a #{impl.layer} module through config; add a #{file.layer} or " <>
            "platform behaviour whose moduledoc has `#{marker(key)}`"
        )
      ]
    end
  end

  defp find_behaviour(layer, key, files, describe) do
    marker = Regex.compile!("^\\s*" <> Regex.escape(marker(key)) <> "\\b", "m")

    Enum.find(files, fn candidate ->
      candidate.layer in [layer, :platform, :library] and candidate.module != nil and
        match?(%{doc: doc, callbacks?: true} when is_binary(doc), describe.(candidate.module)) and
        Regex.match?(marker, describe.(candidate.module).doc)
    end)
  end

  @doc "The moduledoc line that documents an inversion of `key` (`{app, name}`)."
  @spec marker({atom(), atom()}) :: String.t()
  def marker({app, name}), do: "Inversion (DEC-SP-4): config :#{app}, :#{name}"

  defp finding(file, impl, {app, name} = _key, label),
    do: Finding.between(:config_inversion, file, impl, "config :#{app}, :#{name}: #{label}")

  defp keys_read(source) do
    case Code.string_to_quoted(source) do
      {:ok, ast} ->
        {_ast, keys} =
          Macro.prewalk(ast, [], fn
            {{:., _, [{:__aliases__, _, [:Application]}, function]}, _, [app, key | _]} = node,
            acc
            when function in @readers and app in @apps and is_atom(key) ->
              {node, [{app, key} | acc]}

            node, acc ->
              {node, acc}
          end)

        Enum.uniq(keys)

      {:error, _} ->
        []
    end
  end

  @doc "Describes a compiled module: its moduledoc, and whether it declares callbacks."
  @spec describe(String.t()) :: described() | nil
  def describe(name) do
    module = Module.concat([name])

    if Code.ensure_loaded?(module) do
      %{
        doc: moduledoc(module),
        callbacks?:
          Modules.exports?(module, :behaviour_info, 1) and
            module.behaviour_info(:callbacks) != []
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
