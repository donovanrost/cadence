defmodule Cadence.Platform.Architecture.LibraryPurity do
  @moduledoc """
  Keeps `packages/*/lib` pure (ADR-025 section 1, DEC-L1-4). Nothing in Mix stops a package
  calling `Application.get_env/2`, so this scan is the only enforcement.

  A library file may not use:

    * a Repo or any `Ecto` module (so no schemas and no queries);
    * a process: `GenServer`, `Agent`, `Task`, `Supervisor`, `DynamicSupervisor`, `Registry`,
      `Process`, `spawn*`, `send/2`, `receive`, or the `:erlang`/`:gen_server`/`:proc_lib`/`:global` forms;
    * ETS (`:ets`, `:dets`, `:mnesia`);
    * `:persistent_term`;
    * Application environment (`Application.get_env`, `fetch_env`, `compile_env`, `put_env`, ...);
    * PubSub (`Phoenix.PubSub`) or the platform `EventBus`;
    * any module defined under `apps/` (a library depends on nothing above it).

  It may not define a module whose name starts with a layer segment (`Cadence.Management`,
  `.Control`, `.Data`, `.Platform`, `.Reads`): library names never collide with a layer prefix rule.

  There is no baseline. The one allowance is the boot nonce in `Cadence.Boundary.Ids`, which
  keeps a per-boot random prefix in `:persistent_term` (`get/2` and `put/2`, nothing else):
  an id built before a restart can never repeat one built after it, and a process or ETS table
  would make id generation depend on a running application. DEC-ORCH-6.6.

  The scan works on the parsed source of each file. Module references are resolved through the
  file's `alias` forms (per file, not per nested module), so `alias Cadence.Catalog.Registry`
  followed by `Registry.get/1` is not mistaken for `Elixir.Registry`.
  """

  @layer_segments ~w(Management Control Data Platform Reads)
  @process_roots ~w(GenServer Agent Task Supervisor DynamicSupervisor Registry Process PartitionSupervisor)
  @process_erlang ~w(erlang gen_server gen_statem gen_event proc_lib global supervisor)a
  @process_calls ~w(spawn spawn_link spawn_monitor spawn_opt send)a
  @definitions [:def, :defp, :defmacro, :defmacrop, :defdelegate]
  @ets ~w(ets dets mnesia)a
  @env_functions ~w(get_env fetch_env fetch_env! get_all_env put_env put_all_env delete_env
                    compile_env compile_env! set_env)a

  # The single allowance: the boot nonce of Cadence.Boundary.Ids.
  @persistent_term_allowed %{
    "packages/cadence_boundary/lib/cadence/boundary/ids.ex" => [:get, :put]
  }

  @type finding :: %{path: String.t(), line: pos_integer(), rule: atom(), detail: String.t()}

  @doc "Every purity violation in `packages/*/lib`, ordered by path and line."
  @spec scan(Path.t()) :: [finding()]
  def scan(repo_root) do
    app_modules = defined_modules(repo_root, "apps/*/lib/**/*.ex")
    package_modules = defined_modules(repo_root, "packages/*/lib/**/*.ex")
    # A name that a package also defines is the package's own; only app-only names are forbidden.
    forbidden = MapSet.difference(app_modules, package_modules)

    repo_root
    |> Path.join("packages/*/lib/**/*.ex")
    |> Path.wildcard()
    |> Enum.sort()
    |> Enum.flat_map(fn file ->
      relative = Path.relative_to(file, repo_root)
      check_source(File.read!(file), relative, forbidden)
    end)
  end

  @doc "The violations in one source text; `path` is its repo-relative path."
  @spec check_source(String.t(), String.t(), MapSet.t(String.t())) :: [finding()]
  def check_source(source, path, forbidden_modules \\ MapSet.new()) do
    case Code.string_to_quoted(source, columns: false) do
      {:ok, ast} -> findings(ast, path, forbidden_modules)
      {:error, _} -> [finding(path, 1, :unparsable, "file does not parse")]
    end
  end

  @spec format_finding(finding()) :: String.t()
  def format_finding(%{path: path, line: line, rule: rule, detail: detail}),
    do: "#{path}:#{line}: library purity (#{rule}): #{detail}"

  defp findings(ast, path, forbidden_modules) do
    aliases = collect_aliases(ast)

    {_ast, found} =
      Macro.prewalk(ast, [], fn node, acc ->
        node = anonymize_head(node)
        {node, check_node(node, aliases, path, forbidden_modules) ++ acc}
      end)

    found |> Enum.uniq() |> Enum.sort_by(&{&1.line, &1.rule, &1.detail})
  end

  defp check_node(
         {:defmodule, meta, [{:__aliases__, _, segments} | _]},
         _aliases,
         path,
         _forbidden
       ) do
    case segments do
      [:Cadence, layer | _] when is_atom(layer) ->
        if Atom.to_string(layer) in @layer_segments,
          do: [
            finding(
              path,
              meta[:line],
              :layer_name,
              "#{dotted(segments)} starts with the layer segment #{layer}"
            )
          ],
          else: []

      _ ->
        []
    end
  end

  defp check_node({:__aliases__, meta, [first | _] = segments} = node, aliases, path, forbidden)
       when is_atom(first) do
    full = expand(segments, aliases)
    reference(node, full, meta[:line] || 1, path, forbidden)
  end

  defp check_node({{:., meta, [{:__aliases__, _, segments}, function]}, _, _}, aliases, path, _)
       when is_atom(function) do
    if expand(segments, aliases) == [:Application] and function in @env_functions,
      do: [finding(path, meta[:line] || 1, :application_env, "Application.#{function}")],
      else: []
  end

  defp check_node({{:., meta, [module, function]}, _, _}, _aliases, path, _forbidden)
       when is_atom(module) and is_atom(function) do
    erlang_call(module, function, meta[:line] || 1, path)
  end

  defp check_node({:receive, meta, _}, _aliases, path, _forbidden),
    do: [finding(path, meta[:line] || 1, :process, "receive")]

  defp check_node({function, meta, args}, _aliases, path, _forbidden)
       when function in @process_calls and is_list(args) and args != [] do
    [finding(path, meta[:line] || 1, :process, "#{function}/#{length(args)}")]
  end

  defp check_node(_node, _aliases, _path, _forbidden), do: []

  # Module references. A reference is judged by its expanded name, and `Application.get_env`
  # and friends need the function, which the call node below supplies.
  defp reference(_node, full, line, path, forbidden) do
    [root | _] = full
    name = dotted(full)

    []
    |> add(root == :Ecto, finding(path, line, :ecto, name))
    |> add(:Repo in full, finding(path, line, :repo, name))
    |> add(Atom.to_string(root) in @process_roots, finding(path, line, :process, name))
    |> add(full == [:Phoenix, :PubSub], finding(path, line, :pubsub, name))
    |> add(List.last(full) == :EventBus, finding(path, line, :pubsub, name))
    |> add(MapSet.member?(forbidden, name), finding(path, line, :app_module, name))
  end

  defp add(list, true, finding), do: [finding | list]
  defp add(list, false, _finding), do: list

  defp erlang_call(module, function, line, path) do
    cond do
      module in @ets ->
        [finding(path, line, :ets, ":#{module}.#{function}")]

      module == :persistent_term and function in allowed_persistent_term(path) ->
        []

      module == :persistent_term ->
        [finding(path, line, :persistent_term, ":persistent_term.#{function}")]

      module in @process_erlang and process_function?(module, function) ->
        [finding(path, line, :process, ":#{module}.#{function}")]

      true ->
        []
    end
  end

  defp allowed_persistent_term(path), do: Map.get(@persistent_term_allowed, path, [])

  # `:erlang` is mostly arithmetic and conversions; only its process functions count. The OTP
  # behaviour modules are processes wholesale.
  defp process_function?(:erlang, function), do: function in @process_calls
  defp process_function?(_module, _function), do: true

  # `alias A.{B, C}` names `A.B` and `A.C`; the base `A` alone is not a reference.
  defp anonymize_head({:alias, meta, [{{:., _, [{:__aliases__, ameta, base}, :{}]}, _, members}]}) do
    {:__block__, meta,
     for({:__aliases__, _, tail} <- members, do: {:__aliases__, ameta, base ++ tail})}
  end

  # A function head such as `def send(a, b)` is a definition, not a call to `send/2`.
  defp anonymize_head({kind, meta, [{:when, wmeta, [{_name, hmeta, args}, guard]} | rest]})
       when kind in @definitions and is_list(args),
       do: {kind, meta, [{:when, wmeta, [{:__head__, hmeta, args}, guard]} | rest]}

  defp anonymize_head({kind, meta, [{name, hmeta, args} | rest]})
       when kind in @definitions and is_atom(name) and is_list(args) and name != :when,
       do: {kind, meta, [{:__head__, hmeta, args} | rest]}

  defp anonymize_head(node), do: node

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

  defp expand([first | rest] = segments, aliases) do
    case Map.fetch(aliases, first) do
      {:ok, expanded} -> expanded ++ rest
      :error -> segments
    end
  end

  defp dotted(segments), do: Enum.map_join(segments, ".", &to_string/1)

  defp finding(path, line, rule, detail),
    do: %{path: path, line: line, rule: rule, detail: detail}

  defp defined_modules(repo_root, glob) do
    repo_root
    |> Path.join(glob)
    |> Path.wildcard()
    |> Enum.flat_map(fn file ->
      case Code.string_to_quoted(File.read!(file)) do
        {:ok, ast} -> module_names(ast, [])
        {:error, _} -> []
      end
    end)
    |> MapSet.new()
  end

  # Full names of every `defmodule`, nested ones included.
  defp module_names({:defmodule, _, [{:__aliases__, _, segments}, [do: body]]}, parent) do
    full = parent ++ segments
    [dotted(full) | module_names(body, full)]
  end

  defp module_names({_form, _meta, args}, parent) when is_list(args),
    do: Enum.flat_map(args, &module_names(&1, parent))

  defp module_names(list, parent) when is_list(list),
    do: Enum.flat_map(list, &module_names(&1, parent))

  defp module_names({left, right}, parent),
    do: module_names(left, parent) ++ module_names(right, parent)

  defp module_names(_other, _parent), do: []
end
