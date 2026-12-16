#!/usr/bin/env elixir
# The module move tool: rename Elixir modules, move their files, rewrite every reference.
#
#   mise exec -- elixir scripts/refactor/move.exs [--dry-run] [--no-format] [--no-hoist] [--quiet] <manifest>
#
# Run it from anywhere inside the worktree; it works on the git toplevel of the current
# directory. Full documentation: scripts/refactor/MOVES.md.
#
# MANIFEST FORMAT. One rule per line, `old -> new` (the arrow may also be the unicode arrow).
# `#` starts a comment (to end of line); blank lines are ignored.
#
#   Cadence.Runtime.ProcessNamespace -> Cadence.Data.ProcessNamespace   exact: only that module
#   Cadence.Notifications.*          -> Cadence.Platform.Notifications.*  prefix: that module and
#                                                                          every module under it
#   Cadence.Data.Foo.*  -> Cadence.MissionRuntime.Foo.* @ cadence_mission_runtime
#                                    a rule may end with `@ <app>`: the files land in apps/<app>
#                                    (the app must exist) and the area map entry is rekeyed
#
# Both sides of a rule must be of the same kind (both `.*` or neither). The longest matching rule
# wins; at equal length an exact rule beats a prefix rule. `<Old>Test` -> `<New>Test` is derived
# for every rule, so a module's test module follows it. A rule whose new name is itself matched
# by a rule (a chain) is rejected, which is what keeps replaying a manifest a no-op.
#
# WHAT IT DOES
#   1. inventories every module under apps/*/{lib,test,plane_test} and packages/*/{...};
#   2. `git mv`s each moved module's file to the path its new name implies (never overwriting);
#   3. rewrites references in every text file (see MOVES.md for the forms);
#   4. runs `mix format` on the changed Elixir files, per mix project.
#
# Exit status is non-zero when something needs a human: file collisions, alias collisions,
# unresolved Module.concat calls, nested modules renamed away from their parent, rules that
# match nothing, files that do not parse. Notes (exit 0) are informational.

defmodule Planes.Move.Names do
  @moduledoc false
  def join(segs), do: Enum.join(segs, ".")
  def split(name), do: String.split(name, ".")
  def underscore(segs), do: segs |> join() |> Macro.underscore()
  def last(segs), do: List.last(segs)
  def init(segs), do: Enum.drop(segs, -1)
end

defmodule Planes.Move.Rules do
  @moduledoc false
  alias Planes.Move.Names

  @name ~r/^[A-Z][A-Za-z0-9_]*(\.[A-Z][A-Za-z0-9_]*)*$/

  defstruct exact: %{}, prefix: %{}, apps: %{}, rules: [], skip: MapSet.new()

  @doc "Parse manifest text. Returns {:ok, rules} or {:error, [message]}."
  def parse(text) do
    {rules, errors} =
      text
      |> String.split("\n")
      |> Enum.with_index(1)
      |> Enum.reduce({[], []}, fn {line, no}, {rules, errors} ->
        case parse_line(line) do
          :skip -> {rules, errors}
          {:ok, rule} -> {[Map.put(rule, :line, no) | rules], errors}
          {:error, msg} -> {rules, ["manifest line #{no}: #{msg}" | errors]}
        end
      end)

    rules = Enum.reverse(rules)

    case {errors, build(rules)} do
      {[], {:ok, built}} -> {:ok, built}
      {[], {:error, errs}} -> {:error, errs}
      {errs, {:error, more}} -> {:error, Enum.reverse(errs) ++ more}
      {errs, _} -> {:error, Enum.reverse(errs)}
    end
  end

  # `old -> new` or `old -> new @ <app>`: the app (a directory under apps/) receives the moved files.
  defp parse_line(line) do
    line = line |> String.replace(~r/#.*$/, "") |> String.trim()
    {line, app} = split_app(line)

    cond do
      line == "" ->
        :skip

      true ->
        case String.split(line, ~r/\s*(?:→|->)\s*/) do
          [old, new] -> with {:ok, rule} <- parse_pair(old, new), do: {:ok, Map.put(rule, :app, app)}
          _ -> {:error, "expected `old -> new` or `old -> new @ app`, got: #{line}"}
        end
    end
  end

  defp split_app(line) do
    case Regex.run(~r/^(.*?)\s+@\s+([a-z][a-z0-9_]*)$/, line) do
      [_, rest, app] -> {rest, app}
      _ -> {line, nil}
    end
  end

  defp parse_pair(old, new) do
    {old_star, old} = strip_star(old)
    {new_star, new} = strip_star(new)

    cond do
      old_star != new_star ->
        {:error, "both sides must be exact or both prefix (`.*`): #{old} -> #{new}"}

      not Regex.match?(@name, old) or not Regex.match?(@name, new) ->
        {:error, "not a module name: #{old} -> #{new}"}

      old == new ->
        {:error, "old and new are the same: #{old}"}

      true ->
        {:ok, %{old: Names.split(old), new: Names.split(new), prefix?: old_star}}
    end
  end

  defp strip_star(name) do
    if String.ends_with?(name, ".*"),
      do: {true, String.trim_trailing(name, ".*")},
      else: {false, name}
  end

  defp build(rules) do
    dup_errors =
      rules
      |> Enum.group_by(&{&1.old, &1.prefix?})
      |> Enum.filter(fn {_, v} -> length(v) > 1 end)
      |> Enum.map(fn {{old, _}, v} ->
        "manifest lines #{Enum.map_join(v, ", ", & &1.line)}: duplicate rule for #{Names.join(old)}"
      end)

    {exact, prefix} =
      Enum.reduce(rules, {%{}, %{}}, fn r, {e, p} ->
        if r.prefix?, do: {e, Map.put(p, r.old, r.new)}, else: {Map.put(e, r.old, r.new), p}
      end)

    # Derived test rules: <Old>Test -> <New>Test, unless the manifest already says something.
    exact =
      Enum.reduce(rules, exact, fn r, e ->
        key = List.update_at(r.old, -1, &(&1 <> "Test"))
        Map.put_new(e, key, List.update_at(r.new, -1, &(&1 <> "Test")))
      end)

    # The target app of every rule key, the derived test keys included.
    apps =
      Enum.reduce(rules, %{}, fn r, acc ->
        acc = Map.put(acc, {r.old, r.prefix?}, r.app)
        test_key = List.update_at(r.old, -1, &(&1 <> "Test"))
        Map.put_new(acc, {test_key, false}, r.app)
      end)

    built = %__MODULE__{exact: exact, prefix: prefix, apps: apps, rules: rules}

    chain_errors =
      for r <- rules, resolve(built, r.new) != nil do
        "manifest line #{r.line}: new name #{Names.join(r.new)} is itself moved by another rule (a chain); " <>
          "state the final name directly"
      end

    case dup_errors ++ chain_errors do
      [] -> {:ok, built}
      errs -> {:error, errs}
    end
  end

  @doc "New segments for `segs`, or nil if no rule moves it (or the rule is skipped/identity)."
  def resolve(%__MODULE__{} = r, segs) do
    if skipped?(r, segs), do: nil, else: resolve_raw(r, segs)
  end

  def resolve_raw(%__MODULE__{} = r, segs) do
    case match(r, segs) do
      {found, _app} when found != segs -> found
      _ -> nil
    end
  end

  @doc "The target app (a name under apps/) of the rule that moves `segs`, or nil when it has none."
  def app_of(%__MODULE__{} = r, segs) do
    case match(r, segs) do
      {_, app} -> app
      nil -> nil
    end
  end

  # {new segments, target app} of the longest matching rule, or nil.
  defp match(%__MODULE__{exact: e, prefix: p, apps: apps}, segs) do
    len = length(segs)

    Enum.find_value(len..1//-1, fn n ->
      {head, tail} = Enum.split(segs, n)

      cond do
        n == len and Map.has_key?(e, head) -> {Map.fetch!(e, head), Map.get(apps, {head, false})}
        Map.has_key?(p, head) -> {Map.fetch!(p, head) ++ tail, Map.get(apps, {head, true})}
        true -> nil
      end
    end)
  end

  defp skipped?(%__MODULE__{skip: skip}, segs) do
    MapSet.size(skip) > 0 and
      Enum.any?(1..length(segs), &MapSet.member?(skip, Enum.take(segs, &1)))
  end

  def with_skip(%__MODULE__{} = r, segs_list), do: %{r | skip: MapSet.new(segs_list)}
end

defmodule Planes.Move.Inventory do
  @moduledoc false
  # Every module under apps/*/ and packages/*/ {lib,test,plane_test}, found by parsing the files.

  @file_re ~r{^((?:apps|packages)/[^/]+)/(lib|test|plane_test)/(.+)\.(exs?)$}

  def scan(root) do
    root
    |> tracked_files()
    |> Enum.flat_map(fn path ->
      case Regex.run(@file_re, path) do
        [_, proj, dir, rest, ext] -> [analyse(root, path, proj, dir, rest, ext)]
        _ -> []
      end
    end)
  end

  def tracked_files(root) do
    {out, 0} =
      System.cmd("git", [
        "-C",
        root,
        "ls-files",
        "-z",
        "--cached",
        "--others",
        "--exclude-standard"
      ])

    out
    |> String.split("\0", trim: true)
    |> Enum.filter(&File.regular?(Path.join(root, &1)))
    |> Enum.sort()
  end

  defp analyse(root, path, proj, dir, rest, ext) do
    base = %{
      path: path,
      proj: proj,
      dir: dir,
      rest: rest <> "." <> ext,
      ext: "." <> ext,
      kind: if(dir == "lib", do: :lib, else: :test),
      modules: [],
      primary: nil,
      error: nil
    }

    text = File.read!(Path.join(root, path))

    case Code.string_to_quoted(text, columns: true, file: path) do
      {:ok, ast} ->
        mods = modules_of(ast)
        top = Enum.filter(mods, &(&1.parent == nil))
        %{base | modules: mods, primary: top |> List.first() |> then(&(&1 && &1.segs))}

      {:error, {meta, msg, tok}} ->
        %{base | error: "line #{meta[:line] || "?"}: #{inspect(msg)}#{inspect(tok)}"}
    end
  end

  @doc "Modules defined in a parsed file, in source order."
  def modules_of(ast), do: ast |> collect(nil, []) |> Enum.reverse()

  # Collects modules, newest first: %{segs, parent} (parent = enclosing module segs or nil).
  defp collect({form, _, [name_ast | rest]} = node, parent, acc)
       when form in [:defmodule, :defprotocol] do
    case module_name(name_ast, parent) do
      {:ok, segs} ->
        acc = [%{segs: segs, parent: parent} | acc]
        Enum.reduce(rest, acc, &collect(&1, segs, &2))

      :error ->
        collect_children(node, parent, acc)
    end
  end

  defp collect(node, parent, acc), do: collect_children(node, parent, acc)

  defp collect_children({_, _, args}, parent, acc) when is_list(args),
    do: Enum.reduce(args, acc, &collect(&1, parent, &2))

  defp collect_children({l, r}, parent, acc), do: collect(r, parent, collect(l, parent, acc))

  defp collect_children(list, parent, acc) when is_list(list),
    do: Enum.reduce(list, acc, &collect(&1, parent, &2))

  defp collect_children(_, _, acc), do: acc

  defp module_name({:__aliases__, _, [{:__MODULE__, _, _} | rest]}, parent)
       when is_list(parent) do
    if Enum.all?(rest, &is_atom/1),
      do: {:ok, parent ++ Enum.map(rest, &Atom.to_string/1)},
      else: :error
  end

  defp module_name({:__aliases__, _, segs}, parent) do
    if Enum.all?(segs, &is_atom/1) do
      names = Enum.map(segs, &Atom.to_string/1)
      {:ok, (parent || []) ++ names}
    else
      :error
    end
  end

  defp module_name(_, _), do: :error
end

defmodule Planes.Move.Rewrite do
  @moduledoc false
  # Pure text rewriting: given a file's text and the rules, produce edits on the original bytes.
  alias Planes.Move.{Names, Rules}

  @seg "[A-Z][A-Za-z0-9_]*"
  @token Regex.compile!("(?<![\\w.])((?:Elixir\\.)?#{@seg}(?:\\.#{@seg})*)")
  @group Regex.compile!("\\balias\\s+(#{@seg}(?:\\.#{@seg})*)\\.\\{([^}]*)\\}")
  @alias_name Regex.compile!("^#{@seg}(?:\\.#{@seg})*$")
  @path ~r{(?<![\w.\-/])((?:(?:apps|packages)/[\w\-]+/)?(?:lib|test|plane_test)/[\w./\-]*\.exs?)(?![\w/\-])}

  def resolve_token(rules, token) do
    {prefix, name} =
      if String.starts_with?(token, "Elixir."),
        do: {"Elixir.", String.replace_prefix(token, "Elixir.", "")},
        else: {"", token}

    case Rules.resolve(rules, Names.split(name)) do
      nil -> nil
      new -> prefix <> Names.join(new)
    end
  end

  # ---- edits -------------------------------------------------------------------------------

  @doc """
  All edits for `text`. `opts`: rules, pathmap (%{old_path => new_path}), relmap, ext, file.
  Returns {edits, issues}; an edit is %{start, len, repl}; an issue is {:error | :note, line, msg}.
  """
  def edits(text, opts) do
    rules = opts.rules
    ls = line_starts(text)

    {group_edits, group_spans, gi} = group_edits(text, rules, ls)
    {concat_edits, concat_spans, ci} = concat_edits(text, rules, ls)
    protected = group_spans ++ concat_spans

    token_edits =
      for [{s, l}] <- Regex.scan(@token, text, return: :index, capture: :first),
          not inside?(protected, s),
          new = resolve_token(rules, binary_part(text, s, l)),
          do: %{start: s, len: l, repl: new}

    {short_edits, si} =
      if opts.ext in [".ex", ".exs"], do: short_edits(text, rules, ls, opts), else: {[], []}

    path_edits = path_edits(text, opts)

    {group_edits ++ concat_edits ++ token_edits ++ short_edits ++ path_edits, gi ++ ci ++ si}
  end

  defp inside?(spans, pos), do: Enum.any?(spans, fn {s, e} -> pos >= s and pos < e end)

  def apply_edits(text, edits) do
    edits = edits |> Enum.uniq() |> Enum.sort_by(&{&1.start, &1.len})

    {kept, issues, _} =
      Enum.reduce(edits, {[], [], 0}, fn e, {kept, issues, upto} ->
        if e.start < upto do
          msg =
            "overlapping edits at byte #{e.start}; kept the earlier one (#{inspect(e.repl)} dropped)"

          {kept, [{:error, nil, msg} | issues], upto}
        else
          {[e | kept], issues, e.start + e.len}
        end
      end)

    {new, pos} =
      kept
      |> Enum.reverse()
      |> Enum.reduce({[], 0}, fn e, {out, pos} ->
        {[out, binary_part(text, pos, e.start - pos), e.repl], e.start + e.len}
      end)

    {IO.iodata_to_binary([new, binary_part(text, pos, byte_size(text) - pos)]),
     Enum.reverse(issues)}
  end

  # ---- alias groups ------------------------------------------------------------------------

  defp group_edits(text, rules, ls) do
    Regex.scan(@group, text, return: :index)
    |> Enum.reduce({[], [], []}, fn [{s, l}, {ps, pl}, {bs, bl}], {edits, spans, issues} ->
      parent = text |> binary_part(ps, pl) |> Names.split()
      body = binary_part(text, bs, bl)
      span = {s, s + l}
      line = line_of(ls, s)

      members =
        body
        |> String.replace(~r/#[^\n]*/, "")
        |> String.split(",")
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))

      cond do
        not Enum.all?(members, &Regex.match?(@alias_name, &1)) ->
          {edits, [span | spans],
           [{:error, line, "alias group not understood: #{String.slice(body, 0, 60)}"} | issues]}

        true ->
          plan =
            Enum.map(members, fn m -> {Names.split(m), regroup(rules, parent, Names.split(m))} end)

          cond do
            Enum.all?(plan, fn {tail, {p, t}} -> p == parent and t == tail end) ->
              {edits, [span | spans], issues}

            String.contains?(body, "#") ->
              {edits, [span | spans],
               [
                 {:error, line, "alias group has comments and members that move; rewrite by hand"}
                 | issues
               ]}

            true ->
              indent = indent_of(text, s)
              repl = render_groups(plan, indent)
              {[%{start: s, len: l, repl: repl} | edits], [span | spans], issues}
          end
      end
    end)
  end

  # For one member of `alias parent.{member}`: {new_parent, new_tail}.
  defp regroup(rules, parent, tail) do
    full = parent ++ tail

    case Rules.resolve(rules, full) do
      nil ->
        {parent, tail}

      new ->
        if List.ends_with?(new, tail) and length(new) > length(tail) do
          {Enum.take(new, length(new) - length(tail)), tail}
        else
          {Names.init(new), [Names.last(new)]}
        end
    end
  end

  defp render_groups(plan, indent) do
    plan
    |> Enum.map(fn {_, {p, t}} -> {p, t} end)
    |> Enum.reduce([], fn {p, t}, acc ->
      case List.keyfind(acc, p, 0) do
        nil -> acc ++ [{p, [t]}]
        {^p, ts} -> List.keyreplace(acc, p, 0, {p, ts ++ [t]})
      end
    end)
    |> Enum.map_join("\n" <> indent, fn
      {[], [t]} ->
        "alias " <> Names.join(t)

      {p, [t]} ->
        "alias " <> Names.join(p ++ t)

      {p, ts} ->
        "alias " <> Names.join(p) <> ".{" <> Enum.map_join(ts, ", ", &Names.join/1) <> "}"
    end)
  end

  defp indent_of(text, pos) do
    line_start = text |> binary_part(0, pos) |> String.split("\n") |> List.last()
    Regex.run(~r/^\s*/, line_start) |> hd()
  end

  # ---- Module.concat literals --------------------------------------------------------------

  defp concat_edits(text, rules, ls) do
    Regex.scan(~r/Module\.(?:safe_)?concat\(/, text, return: :index)
    |> Enum.reduce({[], [], []}, fn [{s, l}], {edits, spans, issues} ->
      open = s + l

      case close_of(text, open) do
        :error ->
          {edits, spans, [{:error, line_of(ls, s), "Module.concat call not understood"} | issues]}

        {:ok, close} ->
          handle_concat(text, rules, ls, s, open, close, {edits, spans, issues})
      end
    end)
  end

  defp handle_concat(text, rules, ls, call_start, open, close, {edits, spans, issues}) do
    inner = binary_part(text, open, close - open)
    args = split_top(inner)

    {mode, items, base} =
      case args do
        [one] ->
          t = String.trim(one)

          if String.starts_with?(t, "[") and String.ends_with?(t, "]") do
            lead = byte_size(one) - byte_size(String.trim_leading(one))
            lst_open = open + lead + 1
            lst_inner = binary_part(t, 1, byte_size(t) - 2)
            {:list, split_top(lst_inner), {lst_open, byte_size(lst_inner)}}
          else
            {:call, args, {open, byte_size(inner)}}
          end

        _ ->
          {:call, args, {open, byte_size(inner)}}
      end

    classified = Enum.map(items, &classify/1)
    literal = Enum.take_while(classified, &(&1 != :dynamic))
    segs = Enum.flat_map(literal, fn {_, s} -> s end)
    line = line_of(ls, call_start)

    cond do
      literal == [] ->
        {edits, spans, issues}

      length(literal) == length(classified) ->
        case Rules.resolve(rules, segs) do
          nil ->
            {edits, spans, issues}

          new ->
            {bs, bl} = base
            repl = render_concat(mode, literal, new)

            {[%{start: bs, len: bl, repl: repl} | edits], [{call_start, close + 1} | spans],
             issues}
        end

      Rules.resolve(rules, segs) != nil or proper_prefix?(rules, segs) ->
        msg =
          "Module.concat builds #{Names.join(segs)}.<dynamic>, which the move may affect; check by hand"

        {edits, spans, [{:error, line, msg} | issues]}

      true ->
        {edits, spans, issues}
    end
  end

  defp proper_prefix?(rules, segs) do
    n = length(segs)

    Enum.any?(rules.rules, fn r -> length(r.old) > n and Enum.take(r.old, n) == segs end)
  end

  defp classify(item) do
    t = String.trim(item)

    cond do
      Regex.match?(@alias_name, t) ->
        {:alias, Names.split(t)}

      m = Regex.run(~r/^"([A-Za-z0-9_.]*)"$/, t) ->
        {:string, m |> Enum.at(1) |> String.split(".", trim: true)}

      true ->
        :dynamic
    end
  end

  defp render_concat(mode, literal, new) do
    all_single_alias = Enum.all?(literal, fn {k, s} -> k == :alias and length(s) == 1 end)
    all_string = Enum.all?(literal, fn {k, _} -> k == :string end)

    cond do
      all_single_alias -> Enum.map_join(new, ", ", & &1)
      all_string -> Enum.map_join(new, ", ", &~s("#{&1}"))
      mode == :list -> Enum.map_join(new, ", ", & &1)
      true -> Names.join(new)
    end
  end

  # index of the `)` matching an already-consumed `(` at text[open-1]
  defp close_of(text, open), do: scan_close(text, open, 1, nil)

  defp scan_close(text, i, _depth, _q) when i >= byte_size(text), do: :error

  defp scan_close(text, i, depth, q) do
    c = :binary.at(text, i)

    cond do
      q != nil and c == ?\\ -> scan_close(text, i + 2, depth, q)
      q != nil and c == q -> scan_close(text, i + 1, depth, nil)
      q != nil -> scan_close(text, i + 1, depth, q)
      c == ?" -> scan_close(text, i + 1, depth, ?")
      c in [?(, ?[, ?{] -> scan_close(text, i + 1, depth + 1, nil)
      c in [?], ?}] -> scan_close(text, i + 1, depth - 1, nil)
      c == ?) and depth == 1 -> {:ok, i}
      c == ?) -> scan_close(text, i + 1, depth - 1, nil)
      true -> scan_close(text, i + 1, depth, nil)
    end
  end

  defp split_top(text) do
    {parts, cur, _, _} =
      text
      |> String.to_charlist()
      |> Enum.reduce({[], [], 0, nil}, fn c, {parts, cur, depth, q} ->
        cond do
          q != nil and c == q -> {parts, [c | cur], depth, nil}
          q != nil -> {parts, [c | cur], depth, q}
          c == ?" -> {parts, [c | cur], depth, ?"}
          c in [?(, ?[, ?{] -> {parts, [c | cur], depth + 1, nil}
          c in [?), ?], ?}] -> {parts, [c | cur], depth - 1, nil}
          c == ?, and depth == 0 -> {[Enum.reverse(cur) | parts], [], depth, nil}
          true -> {parts, [c | cur], depth, nil}
        end
      end)

    [Enum.reverse(cur) | parts]
    |> Enum.reverse()
    |> Enum.map(&to_string/1)
    |> Enum.reject(&(String.trim(&1) == ""))
  end

  # ---- short names (alias uses) ------------------------------------------------------------

  defp short_edits(text, rules, ls, opts) do
    case Code.string_to_quoted(text, columns: true) do
      {:error, _} ->
        {[], [{:error, nil, "#{opts.file}: does not parse; short alias names were not checked"}]}

      {:ok, ast} ->
        {table, uses} = alias_table(ast)

        Enum.reduce(uses, {[], []}, fn {segs, line, col}, {edits, issues} ->
          [first | rest] = segs

          case Map.fetch(table, first) do
            :error ->
              {edits, issues}

            {:ok, {:ambiguous, fulls}} ->
              if Enum.any?(fulls, &Rules.resolve(rules, &1 ++ rest)) do
                msg =
                  "alias `#{first}` names different modules in this file; rewrite its uses by hand"

                {edits, [{:error, nil, msg} | issues]}
              else
                {edits, issues}
              end

            {:ok, {full, kind}} ->
              short_use_edit(
                text,
                rules,
                ls,
                {first, rest, line, col},
                {full, kind},
                {edits, issues}
              )
          end
        end)
    end
  end

  defp short_use_edit(text, rules, ls, {first, rest, line, col}, {full, kind}, {edits, issues}) do
    old_full = full ++ rest

    case Rules.resolve(rules, old_full) do
      nil ->
        {edits, issues}

      new_full ->
        alias_new = Rules.resolve(rules, full) || full
        start = byte_at(text, ls, line, col)

        cond do
          new_full == alias_new ++ rest and
              (kind == :as or Names.last(alias_new) == Names.last(full)) ->
            {edits, issues}

          new_full == alias_new ++ rest ->
            if binary_part(text, start, byte_size(first)) == first do
              {[%{start: start, len: byte_size(first), repl: Names.last(alias_new)} | edits],
               issues}
            else
              {edits,
               [{:error, line, "short name #{first} not at its expected position"} | issues]}
            end

          true ->
            old_text = Names.join([first | rest])

            if start + byte_size(old_text) <= byte_size(text) and
                 binary_part(text, start, byte_size(old_text)) == old_text do
              {[%{start: start, len: byte_size(old_text), repl: Names.join(new_full)} | edits],
               issues}
            else
              {edits,
               [{:error, line, "alias use #{old_text} not at its expected position"} | issues]}
            end
        end
    end
  end

  @doc "Alias table of a parsed file: {%{short => {full_segs, kind}}, [{use_segs, line, col}]}."
  def alias_table(ast) do
    {_, {table, uses}} =
      Macro.prewalk(ast, {%{}, []}, fn
        {:alias, _, args} = _node, acc when is_list(args) ->
          {:ok, add_aliases(args, acc)}

        {:__aliases__, meta, [first | _] = segs}, {table, uses} = acc when is_atom(first) ->
          if (Enum.all?(segs, &is_atom/1) and meta[:line]) && meta[:column] do
            node = {:__aliases__, meta, segs}

            {node,
             {table, [{Enum.map(segs, &Atom.to_string/1), meta[:line], meta[:column]} | uses]}}
          else
            {{:__aliases__, meta, segs}, acc}
          end

        node, acc ->
          {node, acc}
      end)

    {table, Enum.reverse(uses)}
  end

  @doc "All alias entries of a parsed file: [{short, full_segs, kind, line}]."
  def alias_entries(ast) do
    {_, entries} =
      Macro.prewalk(ast, [], fn
        {:alias, meta, args}, acc when is_list(args) -> {:ok, entries_of(args, meta[:line], acc)}
        node, acc -> {node, acc}
      end)

    Enum.reverse(entries)
  end

  defp entries_of([{:__aliases__, _, segs} | opts], line, acc) do
    if Enum.all?(segs, &is_atom/1) do
      full = Enum.map(segs, &Atom.to_string/1)

      case as_option(opts) do
        nil -> [{Names.last(full), full, :plain, line} | acc]
        short -> [{short, full, :as, line} | acc]
      end
    else
      acc
    end
  end

  defp entries_of([{{:., _, [{:__aliases__, _, pre}, :{}]}, _, members} | _], line, acc) do
    if Enum.all?(pre, &is_atom/1) do
      pre = Enum.map(pre, &Atom.to_string/1)

      Enum.reduce(members, acc, fn
        {:__aliases__, _, segs}, acc ->
          if Enum.all?(segs, &is_atom/1) do
            full = pre ++ Enum.map(segs, &Atom.to_string/1)
            [{Names.last(full), full, :group, line} | acc]
          else
            acc
          end

        _, acc ->
          acc
      end)
    else
      acc
    end
  end

  defp entries_of(_, _, acc), do: acc

  defp add_aliases(args, {table, uses}) do
    entries = entries_of(args, nil, [])

    table =
      Enum.reduce(entries, table, fn {short, full, kind, _}, t ->
        case Map.get(t, short) do
          nil -> Map.put(t, short, {full, kind})
          {:ambiguous, fulls} -> Map.put(t, short, {:ambiguous, Enum.uniq([full | fulls])})
          {^full, _} -> t
          {other, _} -> Map.put(t, short, {:ambiguous, [full, other]})
        end
      end)

    {table, uses}
  end

  defp as_option([opts | _]) when is_list(opts) do
    case Keyword.get(opts, :as) do
      {:__aliases__, _, [short]} when is_atom(short) -> Atom.to_string(short)
      _ -> nil
    end
  end

  defp as_option(_), do: nil

  # ---- file paths --------------------------------------------------------------------------

  defp path_edits(text, %{pathmap: pathmap, relmap: relmap}) when map_size(pathmap) > 0 do
    for [{s, l}] <- Regex.scan(@path, text, return: :index, capture: :first),
        old = binary_part(text, s, l),
        new = Map.get(pathmap, old) || Map.get(relmap, old),
        new != old,
        do: %{start: s, len: l, repl: new}
  end

  defp path_edits(_, _), do: []

  # ---- positions ---------------------------------------------------------------------------

  def line_starts(text) do
    [0 | for({pos, _} <- :binary.matches(text, "\n"), do: pos + 1)] |> List.to_tuple()
  end

  def line_of(ls, pos) do
    # binary search: last line start <= pos
    do_line(ls, pos, 0, tuple_size(ls) - 1) + 1
  end

  defp do_line(_ls, _pos, lo, hi) when lo >= hi, do: lo

  defp do_line(ls, pos, lo, hi) do
    mid = div(lo + hi + 1, 2)
    if elem(ls, mid) <= pos, do: do_line(ls, pos, mid, hi), else: do_line(ls, pos, lo, mid - 1)
  end

  # 1-based line and (codepoint) column -> byte offset
  def byte_at(text, ls, line, col) do
    start = elem(ls, line - 1)
    rest = binary_part(text, start, byte_size(text) - start)
    prefix = rest |> String.codepoints() |> Enum.take(col - 1) |> IO.iodata_length()
    start + prefix
  end
end

defmodule Planes.Move.Hoist do
  @moduledoc false
  # Credo (AliasUsage, if_nested_deeper_than: 2) flags a call through a module name of three or
  # more segments. A move that lengthens `Cadence.Repo` to `Cadence.Platform.Repo` would turn every
  # inline call red. For names that grew from at most two segments to three or more, add
  # `alias New.Name` to the module and use the short name in code. Whatever it cannot do safely is
  # reported.
  alias Planes.Move.{Names, Rewrite}

  @attr_directives [:moduledoc, :behaviour, :compile]
  @scope_forms [:defmodule, :defimpl, :defprotocol]

  @doc "Returns {new_text, issues}."
  def run(text, old_text, _file) do
    with {:ok, ast} <- Code.string_to_quoted(text, columns: true, token_metadata: true),
         {:ok, old_ast} <- Code.string_to_quoted(old_text, columns: true) do
      hoist(text, ast, old_ast)
    else
      _ -> {text, []}
    end
  end

  # Targets: names called inline in the new text that were not called inline in the old text.
  # (A name that was already called inline in the old text passed credo then.)
  defp hoist(text, ast, old_ast) do
    before = old_ast |> call_names() |> MapSet.new()

    targets =
      ast
      |> call_names()
      |> Enum.uniq()
      |> Enum.filter(&(length(&1) >= 3 and not MapSet.member?(before, &1)))

    if targets == [] do
      {text, []}
    else
      ls = Rewrite.line_starts(text)
      scopes = scopes(ast)
      {table, uses} = Rewrite.alias_table(ast)
      quoted = ast |> quote_uses() |> MapSet.new()
      calls = ast |> call_positions() |> MapSet.new()

      ctx = %{
        text: text,
        ls: ls,
        scopes: scopes,
        table: table,
        uses: uses,
        quoted: quoted,
        calls: calls
      }

      {edits, issues} =
        Enum.reduce(targets, {[], []}, fn full, {edits, issues} ->
          {e, i} = hoist_one(ctx, full)
          {e ++ edits, i ++ issues}
        end)

      {new, overlap} = Rewrite.apply_edits(text, edits)
      {new, issues ++ overlap}
    end
  end

  defp hoist_one(ctx, full) do
    short = Names.last(full)
    mine = for {^full, l, c} <- ctx.uses, do: {l, c}
    in_quote = Enum.filter(mine, &MapSet.member?(ctx.quoted, &1))

    calls =
      Enum.filter(mine, &(MapSet.member?(ctx.calls, &1) and not MapSet.member?(ctx.quoted, &1)))

    bound = Map.get(ctx.table, short)

    cond do
      calls == [] ->
        {[], []}

      # credo does not flag it when the short name is taken by another alias: leave it
      bound != nil and not match?({^full, _}, bound) ->
        {[], []}

      bound == nil and
          Enum.any?(ctx.uses, fn {segs, _, _} -> hd(segs) == short and segs != full end) ->
        {[],
         [
           {:error, line(hd(calls)),
            "cannot alias #{Names.join(full)}: `#{short}` already names something else in this file; alias it by hand"}
         ]}

      in_quote != [] ->
        {[],
         [
           {:error, line(hd(in_quote)),
            "#{Names.join(full)} is also used inside a quote; alias it by hand"}
         ]}

      true ->
        owners = owners(ctx.scopes, calls)

        Enum.reduce(owners, {[], []}, fn scope, {edits, issues} ->
          here = for {^full, l, c} <- ctx.uses, within?(scope, {l, c}), do: {l, c}
          replace = Enum.flat_map(here, &use_edit(ctx, &1, full, short))

          if visible?(ctx.scopes, scope, full) do
            {replace ++ edits, issues}
          else
            case insertion(ctx, scope, full) do
              {:ok, ins} ->
                {[ins | replace] ++ edits, issues}

              :error ->
                {edits,
                 [
                   {:error, scope.line,
                    "no place to add `alias #{Names.join(full)}`; add it by hand"}
                   | issues
                 ]}
            end
          end
        end)
    end
  end

  defp line({l, _}), do: l

  defp use_edit(ctx, {l, c}, full, short) do
    start = Rewrite.byte_at(ctx.text, ctx.ls, l, c)
    old = Names.join(full)

    if start + byte_size(old) <= byte_size(ctx.text) and
         binary_part(ctx.text, start, byte_size(old)) == old,
       do: [%{start: start, len: byte_size(old), repl: short}],
       else: []
  end

  # ---- collecting ----------------------------------------------------------------------------

  defp call_names(ast), do: for({names, _} <- call_nodes(ast), do: names)
  defp call_positions(ast), do: for({_, pos} <- call_nodes(ast), do: pos)

  defp call_nodes(ast) do
    {_, found} =
      Macro.prewalk(ast, [], fn
        {:alias, _, args}, acc when is_list(args) ->
          {:ok, acc}

        {:quote, _, _}, acc ->
          {:ok, acc}

        {{:., _, [{:__aliases__, meta, segs}, fun]}, _, _} = node, acc when is_atom(fun) ->
          if Enum.all?(segs, &is_atom/1) and meta[:line] do
            {node, [{Enum.map(segs, &Atom.to_string/1), {meta[:line], meta[:column]}} | acc]}
          else
            {node, acc}
          end

        node, acc ->
          {node, acc}
      end)

    found
  end

  defp quote_uses(ast) do
    {_, acc} =
      Macro.prewalk(ast, [], fn
        {:quote, _, _} = q, acc ->
          {_, inner} =
            Macro.prewalk(q, [], fn
              {:__aliases__, meta, segs} = n, a ->
                if is_list(segs) and meta[:line],
                  do: {n, [{meta[:line], meta[:column]} | a]},
                  else: {n, a}

              n, a ->
                {n, a}
            end)

          {:ok, inner ++ acc}

        n, acc ->
          {n, acc}
      end)

    acc
  end

  # ---- scopes --------------------------------------------------------------------------------

  defp scopes(ast) do
    {_, acc} =
      Macro.prewalk(ast, [], fn
        {form, meta, args} = node, acc when form in @scope_forms and is_list(args) ->
          with {:ok, body} <- body_of(args),
               from when from != nil <- pos(meta[:do]),
               to when to != nil <- pos(meta[:end]) do
            stmts = statements(body)

            scope = %{
              from: from,
              to: to,
              line: meta[:line],
              stmts: stmts,
              aliases: direct_aliases(stmts)
            }

            {node, [scope | acc]}
          else
            _ -> {node, acc}
          end

        node, acc ->
          {node, acc}
      end)

    acc
  end

  defp body_of(args) do
    case List.last(args) do
      kw when is_list(kw) ->
        if Keyword.keyword?(kw) and Keyword.has_key?(kw, :do),
          do: {:ok, Keyword.fetch!(kw, :do)},
          else: :error

      _ ->
        :error
    end
  end

  defp statements({:__block__, _, stmts}), do: stmts
  defp statements(nil), do: []
  defp statements(stmt), do: [stmt]

  defp direct_aliases(stmts) do
    for {:alias, _, _} = s <- stmts, {_, full, _, _} <- Rewrite.alias_entries(s), do: full
  end

  defp pos(nil), do: nil
  defp pos(kw), do: {kw[:line], kw[:column]}

  defp within?(scope, p), do: scope.from <= p and p <= scope.to
  defp contains?(outer, inner), do: outer.from <= inner.from and inner.to <= outer.to

  # the outermost of the innermost scopes of the calls
  defp owners(scopes, calls) do
    inner =
      calls
      |> Enum.map(fn call ->
        scopes |> Enum.filter(&within?(&1, call)) |> Enum.min_by(&size/1, fn -> nil end)
      end)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq_by(& &1.from)

    Enum.reject(inner, fn s -> Enum.any?(inner, &(&1.from != s.from and contains?(&1, s))) end)
  end

  defp size(%{from: {fl, fc}, to: {tl, tc}}), do: (tl - fl) * 1000 + (tc - fc)

  defp visible?(scopes, scope, full) do
    scopes |> Enum.filter(&contains?(&1, scope)) |> Enum.any?(&(full in &1.aliases))
  end

  # ---- insertion -----------------------------------------------------------------------------

  defp insertion(ctx, scope, full) do
    text = "alias #{Names.join(full)}\n"

    case Enum.find(scope.stmts, &match?({:alias, _, _}, &1)) do
      {:alias, meta, _} ->
        {:ok,
         %{start: elem(ctx.ls, meta[:line] - 1), len: 0, repl: indent(ctx, meta[:line]) <> text}}

      nil ->
        case Enum.find(scope.stmts, &(not directive?(&1))) do
          {_, meta, _} when is_list(meta) ->
            line = skip_comments_up(ctx, meta[:line])
            prev = if line > 1, do: String.trim(line_text(ctx, line - 1)), else: ""
            lead = if prev == "" or String.ends_with?(prev, " do"), do: "", else: "\n"

            {:ok,
             %{
               start: elem(ctx.ls, line - 1),
               len: 0,
               repl: lead <> indent(ctx, meta[:line]) <> text <> "\n"
             }}

          _ ->
            :error
        end
    end
  end

  defp directive?({form, _, _}) when form in [:use, :import, :require], do: true
  defp directive?({:@, _, [{name, _, _}]}) when name in @attr_directives, do: true
  defp directive?(_), do: false

  defp skip_comments_up(ctx, line) do
    if line > 1 and String.starts_with?(String.trim_leading(line_text(ctx, line - 1)), "#"),
      do: skip_comments_up(ctx, line - 1),
      else: line
  end

  defp line_text(%{text: text, ls: ls}, line) do
    start = elem(ls, line - 1)
    stop = if line < tuple_size(ls), do: elem(ls, line) - 1, else: byte_size(text)
    binary_part(text, start, max(stop - start, 0))
  end

  defp indent(ctx, line), do: ~r/^\s*/ |> Regex.run(line_text(ctx, line)) |> hd()
end

defmodule Planes.Move.AliasSort do
  @moduledoc false
  # Credo's AliasOrder: a contiguous block of `alias` lines must be in alphabetical order (case
  # insensitive; a group sorts by its first member, and its members sort among themselves). After a
  # rewrite, re-sort the blocks the rewrite touched. Blocks the move did not touch are left alone.
  @start ~r/^(\s*)alias\s+[A-Z]/

  def run(old_text, new_text) do
    seen = old_text |> String.split("\n") |> MapSet.new(&String.trim/1)

    new_text
    |> String.split("\n")
    |> Enum.map(fn line ->
      if MapSet.member?(seen, String.trim(line)), do: line, else: sort_members(line)
    end)
    |> rebuild(seen)
  end

  # list of {first_index, [line, ...]} for each alias statement
  defp statements(lines) do
    lines |> Enum.with_index() |> collect([])
  end

  defp collect([], acc), do: Enum.reverse(acc)

  defp collect([{line, i} | rest], acc) do
    if Regex.match?(@start, line) do
      {stmt, rest} = take_statement(line, rest)
      collect(rest, [{i, [line | Enum.map(stmt, &elem(&1, 0))]} | acc])
    else
      collect(rest, acc)
    end
  end

  defp take_statement(line, rest) do
    if String.contains?(line, "{") and not String.contains?(line, "}") do
      {taken, [closing | tail]} =
        Enum.split_while(rest, fn {l, _} -> not String.contains?(l, "}") end)

      {taken ++ [closing], tail}
    else
      {[], rest}
    end
  end

  defp blocks(stmts) do
    stmts
    |> Enum.chunk_while(
      [],
      fn {i, ls} = s, acc ->
        case acc do
          [] ->
            {:cont, [s]}

          [{pi, pls} | _] ->
            if i == pi + length(pls) and indent(ls) == indent(pls),
              do: {:cont, [s | acc]},
              else: {:cont, Enum.reverse(acc), [s]}
        end
      end,
      fn
        [] -> {:cont, []}
        acc -> {:cont, Enum.reverse(acc), []}
      end
    )
  end

  defp indent([line | _]), do: Regex.run(~r/^\s*/, line) |> hd()

  defp rebuild(lines, seen) do
    stmts = lines |> statements() |> blocks()
    arr = List.to_tuple(lines)

    out =
      Enum.reduce(stmts, arr, fn block, arr ->
        touched =
          Enum.any?(block, fn {_, ls} ->
            Enum.any?(ls, &(not MapSet.member?(seen, String.trim(&1))))
          end)

        sorted = Enum.sort_by(block, fn {i, ls} -> {key(ls), i} end)

        if touched and sorted != block do
          start = block |> hd() |> elem(0)
          flat = sorted |> Enum.flat_map(fn {_, ls} -> ls end)

          flat
          |> Enum.with_index(start)
          |> Enum.reduce(arr, fn {l, i}, a -> put_elem(a, i, l) end)
        else
          arr
        end
      end)

    out |> Tuple.to_list() |> Enum.join("\n")
  end

  defp key([line | _] = stmt) do
    joined = stmt |> Enum.join(" ")

    case Regex.run(~r/alias\s+([A-Za-z0-9_.]+)\.\{\s*([A-Za-z0-9_.]+)/, joined) do
      [_, parent, first] ->
        String.downcase(parent <> "." <> first)

      _ ->
        [_, name] = Regex.run(~r/alias\s+([A-Za-z0-9_.]+)/, line)
        String.downcase(name)
    end
  end

  defp sort_members(text) do
    Regex.replace(~r/(alias\s+[A-Za-z0-9_.]+\.\{)([^}\n]*)(\})/, text, fn _, open, body, close ->
      members = body |> String.split(",") |> Enum.map(&String.trim/1)
      sorted = Enum.sort_by(members, &String.downcase/1)
      open <> Enum.join(sorted, ", ") <> close
    end)
  end
end

defmodule Planes.Move.MapRekey do
  @moduledoc false
  # After a move, the area map (`apps/cadence_platform/priv/architecture/area_map.exs`) is rekeyed:
  # an entry whose feature (`Layer.Feature`, the first two segments after `Cadence`) was moved whole
  # to one new feature gets the new key, and loses its third element (the target it was waiting for).
  # `:split` entries are rejected (their moves are written by hand); a feature that is moved in part,
  # or into several features, is a note: the entry needs a decision.
  alias Planes.Move.Rules

  @entry ~r/^  "([^"]+)" => (\{.*\}),?$/

  @doc """
  `modules` are the `lib` modules (segment lists) before the move. Returns `{new_text, issues}`.
  """
  def run(text, modules, %Rules{} = rules) do
    groups = modules |> Enum.group_by(&feature_of/1) |> Map.delete(nil)
    lines = String.split(text, "\n")

    {lines, issues} =
      Enum.map_reduce(lines, [], fn line, issues ->
        case Regex.run(@entry, line) do
          [_, key, value] -> entry(line, key, value, Map.get(groups, key, []), rules, issues)
          _ -> {line, issues}
        end
      end)

    lines = sort_entries(lines)
    {Enum.join(lines, "\n"), duplicate_issues(lines) ++ Enum.reverse(issues)}
  end

  defp entry(line, _key, _value, [], _rules, issues), do: {line, issues}

  defp entry(line, key, value, mods, rules, issues) do
    news = for m <- mods, do: Rules.resolve(rules, m)
    moved = Enum.reject(news, &is_nil/1)

    cond do
      moved == [] ->
        {line, issues}

      String.ends_with?(value, ":split}") ->
        msg = "area map entry #{key} is :split; the map is edited by hand for a split feature"
        {line, [{:error, "area_map.exs", nil, msg} | issues]}

      length(moved) < length(news) or (moved |> Enum.map(&feature_of/1) |> Enum.uniq() |> length()) != 1 ->
        msg =
          "feature #{key} is moved in part or into several features; update its area map entry by hand"

        {line, [{:note, "area_map.exs", nil, msg} | issues]}

      true ->
        new_key = feature_of(hd(moved))
        value = Regex.replace(~r/^\{(:\w+), (:\w+), "([^"]*)"\}$/, value, "{\\1, \\2}")
        issues = target_note(issues, key, new_key, Regex.run(~r/"([^"]*)"\}$/, line))
        {~s(  "#{new_key}" => #{value},), issues}
    end
  end

  defp target_note(issues, _key, _new, nil), do: issues
  defp target_note(issues, _key, new, [_, new]), do: issues

  defp target_note(issues, key, new, [_, target]) do
    msg = "area map target of #{key} was #{target}, the move gives #{new}; the entry now says #{new}"
    [{:note, "area_map.exs", nil, msg} | issues]
  end

  defp feature_of(["Cadence", a, b | _]), do: a <> "." <> b
  defp feature_of(_), do: nil

  # the contiguous block of entry lines, sorted by key
  defp sort_entries(lines) do
    {before, rest} = Enum.split_while(lines, &(not Regex.match?(@entry, &1)))
    {block, tail} = Enum.split_while(rest, &Regex.match?(@entry, &1))
    key = fn l -> l |> then(&Regex.run(@entry, &1)) |> Enum.at(1) end
    before ++ Enum.sort_by(block, key) ++ tail
  end

  defp duplicate_issues(lines) do
    keys = for l <- lines, [_, k, _] <- [Regex.run(@entry, l)], do: k

    for {k, n} <- Enum.frequencies(keys), n > 1 do
      {:error, "area_map.exs", nil, "duplicate area map key #{k} after the rekey"}
    end
  end
end

defmodule Planes.Move do
  @moduledoc false
  alias Planes.Move.{Inventory, Names, Rewrite, Rules}

  @text_ext ~w(.ex .exs .md .tsv .txt .yml .yaml .json .sh .toml .heex .eex .sql .py .pkl .cfg .conf)
  @scan_roots ~w(apps packages config dev scripts docs .github frontend)
  @never_rewrite [
    "scripts/refactor/",
    "docs/architecture/plane-split-decisions.md",
    "docs/decisions/025-"
  ]
  @max_bytes 5_000_000

  def main(argv) do
    {opts, files, _} =
      OptionParser.parse(argv,
        strict: [
          dry_run: :boolean,
          no_format: :boolean,
          no_hoist: :boolean,
          quiet: :boolean,
          map: :string,
          root: :string
        ]
      )

    manifest =
      case files do
        [m] -> m
        _ -> usage()
      end

    root = opts[:root] || git_root()
    :persistent_term.put({__MODULE__, :hoist}, !opts[:no_hoist])
    dry? = !!opts[:dry_run]

    rules =
      case manifest |> File.read!() |> Rules.parse() do
        {:ok, rules} ->
          rules

        {:error, errs} ->
          Enum.each(errs, &IO.puts(:stderr, "error: #{&1}"))
          System.halt(2)
      end

    inv = Inventory.scan(root)
    log = %{issues: [], notes: []}

    {plan, rules, issues} = plan_moves(inv, rules, root)

    issues =
      issues ++ nested_issues(inv, rules) ++ rule_issues(inv, rules) ++ chain_issues(inv, rules)

    issues =
      issues ++ for(f <- inv, f.error, do: {:error, f.path, nil, "does not parse: #{f.error}"})

    print_plan(plan, dry?, opts[:quiet])
    moved_modules = count_moved_modules(inv, rules)

    issues = issues ++ app_issues(rules, root)
    unless dry?, do: execute_moves(plan, root)

    {rewritten, rissues, changed_ex} = rewrite_all(root, plan, rules, dry?)
    issues = issues ++ rissues ++ rekey_map(root, inv, rules, opts[:map], dry?)

    format_failures = if dry? or opts[:no_format], do: [], else: format(root, changed_ex)

    summary(%{
      dry?: dry?,
      rules: length(rules.rules),
      modules: moved_modules,
      files_moved: length(plan),
      rewritten: rewritten,
      issues: issues ++ format_failures,
      log: log
    })
  end

  # Every `@ app` of the manifest names a directory under apps/ or packages/.
  defp app_issues(rules, root) do
    for app <- rules.rules |> Enum.map(& &1.app) |> Enum.reject(&is_nil/1) |> Enum.uniq(),
        not File.dir?(Path.join([root, "apps", app])),
        not File.dir?(Path.join([root, "packages", app])) do
      {:error, "apps/#{app}", nil, "manifest names a target app that does not exist: #{app}"}
    end
  end

  # The area map follows the moved features (a non-dry run only; a dry run reports what it would say).
  defp rekey_map(root, inv, rules, map_opt, dry?) do
    path = map_opt || Path.join(root, "apps/cadence_platform/priv/architecture/area_map.exs")

    if File.regular?(path) do
      text = File.read!(path)
      modules = for f <- inv, f.kind == :lib, m <- f.modules, do: m.segs
      {new_text, issues} = Planes.Move.MapRekey.run(text, modules, rules)
      if not dry? and new_text != text, do: File.write!(path, new_text)
      issues
    else
      []
    end
  end

  defp usage do
    IO.puts(
      :stderr,
      "usage: elixir scripts/refactor/move.exs [--dry-run] [--no-format] [--no-hoist] [--quiet] [--map <area_map.exs>] <manifest>"
    )

    System.halt(2)
  end

  defp git_root do
    {out, 0} = System.cmd("git", ["rev-parse", "--show-toplevel"])
    String.trim(out)
  end

  # ---- planning ----------------------------------------------------------------------------

  defp plan_moves(inv, rules, root) do
    {moves, notes} =
      Enum.reduce(inv, {[], []}, fn f, {moves, notes} ->
        with %{primary: p} when p != nil <- f,
             new when new != nil <- Rules.resolve(rules, p) do
          case target_path(f, p, new, project_for(f, rules, p, root)) do
            {:ok, target} when target == f.path ->
              {moves, notes}

            {:ok, target} ->
              {[%{from: f.path, to: target, file: f, new: new} | moves],
               notes ++ others_note(f, rules)}

            {:note, msg} ->
              {moves, [{:note, f.path, nil, msg} | notes]}
          end
        else
          _ ->
            case f do
              %{primary: p} when p != nil -> {moves, notes ++ late_rename_note(f, rules)}
              _ -> {moves, notes}
            end
        end
      end)

    moves = Enum.reverse(moves)

    # collisions
    {ok, colliding, issues} =
      Enum.reduce(moves, {[], [], []}, fn m, {ok, bad, issues} ->
        taken = Enum.any?(ok, &(&1.to == m.to))

        cond do
          File.exists?(Path.join(root, m.to)) ->
            msg = "target exists, pair skipped: #{m.from} -> #{m.to}"
            {ok, [m | bad], [{:error, m.from, nil, msg} | issues]}

          taken ->
            msg = "two modules map to #{m.to}, pair skipped: #{m.from}"
            {ok, [m | bad], [{:error, m.from, nil, msg} | issues]}

          true ->
            {[m | ok], bad, issues}
        end
      end)

    skip = for m <- colliding, mod <- m.file.modules, do: mod.segs
    rules = Rules.with_skip(rules, skip)
    # skipping may change which files move; recompute moves for the survivors
    ok = Enum.reverse(ok) |> Enum.filter(&Rules.resolve(rules, &1.file.primary))

    {ok, rules, Enum.reverse(issues) ++ Enum.reverse(notes)}
  end

  defp others_note(f, rules) do
    others =
      for m <- f.modules, m.parent == nil, m.segs != f.primary, do: m.segs

    for o <- others,
        new = Rules.resolve(rules, o) || o,
        do:
          {:note, f.path, nil,
           "also defines #{Names.join(o)} (-> #{Names.join(new)}); it moves with the file"}
  end

  defp late_rename_note(f, rules) do
    for m <- f.modules,
        m.parent == nil,
        m.segs != f.primary,
        new = Rules.resolve(rules, m.segs),
        do:
          {:note, f.path, nil,
           "defines #{Names.join(m.segs)} (-> #{Names.join(new)}) but its first module does not move; file stays"}
  end

  # The project that receives a moved file: the rule's `@ app`, else the file's own project.
  defp project_for(f, rules, old, root) do
    case Rules.app_of(rules, old) do
      nil -> f.proj
      app -> target_project(app, root)
    end
  end

  # `@ name` is `apps/name`, or `packages/name` when only that directory exists.
  defp target_project(app, root) do
    if not File.dir?(Path.join([root, "apps", app])) and
         File.dir?(Path.join([root, "packages", app])),
       do: "packages/#{app}",
       else: "apps/#{app}"
  end

  # {:ok, path} | {:note, msg}
  @doc false
  def target_path(%{kind: :lib} = f, _old, new, proj),
    do: {:ok, "#{proj}/lib/#{Names.underscore(new)}#{f.ext}"}

  def target_path(%{kind: :test} = f, old, new, proj) do
    rootless = Path.rootname(f.rest)

    cond do
      String.starts_with?(rootless, "support/") ->
        sub = String.replace_prefix(rootless, "support/", "")

        cond do
          sub == Names.underscore(old) ->
            {:ok, "#{proj}/#{f.dir}/support/#{Names.underscore(new)}#{f.ext}"}

          sub == Macro.underscore(Names.last(old)) ->
            {:ok, "#{proj}/#{f.dir}/support/#{Macro.underscore(Names.last(new))}#{f.ext}"}

          true ->
            {:note,
             "support file for #{Names.join(old)} is not at a conventional path; not moved"}
        end

      rootless == Names.underscore(old) ->
        {:ok, "#{proj}/#{f.dir}/#{Names.underscore(new)}#{f.ext}"}

      true ->
        {:note, "#{Names.join(old)} is not at its conventional path; file not moved"}
    end
  end

  # nested modules must follow their parent
  defp nested_issues(inv, rules) do
    for f <- inv, m <- f.modules, m.parent != nil, bad_nested?(rules, m) do
      new = Rules.resolve(rules, m.segs)

      {:error, f.path, nil,
       "nested module #{Names.join(m.segs)} would become #{Names.join(new || m.segs)} but its parent becomes " <>
         "#{Names.join(Rules.resolve(rules, m.parent) || m.parent)}; a nested defmodule cannot be renamed independently"}
    end
  end

  defp bad_nested?(rules, m) do
    new_parent = Rules.resolve(rules, m.parent) || m.parent
    expected = new_parent ++ Enum.drop(m.segs, length(m.parent))
    (Rules.resolve(rules, m.segs) || m.segs) != expected
  end

  # every rule must match something (or be applied already)
  defp rule_issues(inv, rules) do
    names = for f <- inv, m <- f.modules, do: m.segs

    for r <- rules.rules, not rule_live?(r, names) do
      {:error, "manifest", r.line,
       "rule matches no module and nothing exists at the new name: #{Names.join(r.old)}#{if r.prefix?, do: ".*"} (typo?)"}
    end
  end

  defp rule_live?(%{prefix?: true, old: old, new: new}, names),
    do: Enum.any?(names, &(List.starts_with?(&1, old) or List.starts_with?(&1, new)))

  defp rule_live?(%{old: old, new: new}, names), do: old in names or new in names

  # the new name of any moved module must not be matched by a rule (replay would move it again)
  defp chain_issues(inv, rules) do
    for f <- inv,
        m <- f.modules,
        new = Rules.resolve(rules, m.segs),
        Rules.resolve(rules, new) != nil do
      {:error, f.path, nil,
       "#{Names.join(m.segs)} -> #{Names.join(new)} is matched by another rule again (chain)"}
    end
  end

  defp count_moved_modules(inv, rules) do
    Enum.count(for f <- inv, m <- f.modules, Rules.resolve(rules, m.segs) != nil, do: m)
  end

  defp print_plan(plan, dry?, quiet?) do
    unless quiet? do
      label = if dry?, do: "would move", else: "moving"
      Enum.each(plan, fn m -> IO.puts("#{label}: #{m.from} -> #{m.to}") end)
    end
  end

  defp execute_moves(plan, root) do
    plan
    |> Enum.sort_by(& &1.from)
    |> Enum.each(fn m ->
      to = Path.join(root, m.to)
      File.mkdir_p!(Path.dirname(to))

      case System.cmd("git", ["-C", root, "mv", m.from, m.to], stderr_to_stdout: true) do
        {_, 0} ->
          :ok

        {_, _} ->
          # untracked file: plain rename
          File.rename!(Path.join(root, m.from), to)
      end

      remove_empty_dirs(Path.dirname(Path.join(root, m.from)), root, m.file)
    end)
  end

  defp remove_empty_dirs(dir, root, f) do
    stop = Path.join([root, f.proj, f.dir])

    if dir != stop and String.starts_with?(dir, stop) and File.dir?(dir) and File.ls!(dir) == [] do
      File.rmdir!(dir)
      remove_empty_dirs(Path.dirname(dir), root, f)
    end
  end

  # ---- rewriting ---------------------------------------------------------------------------

  defp rewrite_all(root, plan, rules, dry?) do
    pathmap = Map.new(plan, &{&1.from, &1.to})

    relmap =
      plan
      |> Enum.map(fn m ->
        {String.replace(m.from, ~r{^(apps|packages)/[^/]+/}, ""),
         m.to |> String.replace(~r{^(apps|packages)/[^/]+/}, "")}
      end)
      |> Enum.group_by(&elem(&1, 0))
      |> Enum.filter(fn {_, v} -> length(v) == 1 end)
      |> Map.new(fn {k, [{_, v}]} -> {k, v} end)

    moved_to = Map.new(plan, &{&1.to, &1.from})
    files = scan_files(root, if(dry?, do: Map.keys(pathmap), else: []), pathmap, dry?)

    results =
      files
      |> Task.async_stream(
        fn path ->
          disk = if dry?, do: Map.get(moved_to, path, path), else: path
          rewrite_file(root, disk, path, rules, pathmap, relmap, dry?)
        end,
        timeout: :infinity,
        ordered: true
      )
      |> Enum.map(fn {:ok, r} -> r end)

    changed = for {path, true, _} <- results, do: path
    issues = Enum.flat_map(results, fn {_, _, i} -> i end)
    changed_ex = Enum.filter(changed, &(Path.extname(&1) in [".ex", ".exs"]))
    {changed, issues, changed_ex}
  end

  defp scan_files(root, _extra, pathmap, dry?) do
    listed =
      root
      |> Inventory.tracked_files()
      |> Enum.filter(&scannable?/1)

    # in a dry run the files still sit at their old paths; show them under the new ones
    if dry?, do: Enum.map(listed, &Map.get(pathmap, &1, &1)), else: listed
  end

  defp scannable?(path) do
    top = path |> String.split("/") |> hd()
    ext = Path.extname(path)

    cond do
      Enum.any?(@never_rewrite, &String.starts_with?(path, &1)) ->
        false

      top == "frontend" ->
        ext == ".md" and not String.contains?(path, "node_modules/")

      top in @scan_roots ->
        ext in @text_ext

      not String.contains?(path, "/") ->
        ext in @text_ext or
          Path.basename(path) in [".credo.exs", ".formatter.exs", ".workspace.exs"]

      true ->
        false
    end
  end

  defp rewrite_file(root, disk_path, new_path, rules, pathmap, relmap, dry?) do
    full = Path.join(root, disk_path)

    with {:ok, %{size: size}} <- File.stat(full),
         true <- size <= @max_bytes,
         text = File.read!(full),
         true <- String.valid?(text) and not String.contains?(text, <<0>>) do
      {edits, issues} =
        Rewrite.edits(text, %{
          rules: rules,
          pathmap: pathmap,
          relmap: relmap,
          ext: Path.extname(new_path),
          file: new_path
        })

      edits = drop_kept(text, edits)
      {new_text, overlap} = Rewrite.apply_edits(text, edits)
      {new_text, hoist_issues} = hoist_and_sort(new_text, text, new_path)
      issues = Enum.map(issues ++ overlap ++ hoist_issues, &tag(&1, new_path, text))
      issues = issues ++ alias_collisions(new_path, text, new_text)

      changed? = new_text != text
      if changed? and not dry?, do: File.write!(full, new_text)
      {new_path, changed?, issues}
    else
      _ -> {new_path, false, []}
    end
  end

  # A line carrying `planes:keep-name` (or directly under a comment line that carries it) keeps
  # its text: a deliberate old-prefix string, say, that a replay must not rewrite (L2b's Terms).
  @keep_marker "planes:keep-name"
  defp drop_kept(text, edits) do
    if String.contains?(text, @keep_marker) do
      lines = String.split(text, "\n")

      kept_lines =
        lines
        |> Enum.with_index(1)
        |> Enum.flat_map(fn {line, n} ->
          cond do
            not String.contains?(line, @keep_marker) -> []
            String.starts_with?(String.trim_leading(line), "#") -> [n, n + 1]
            true -> [n]
          end
        end)
        |> MapSet.new()

      Enum.reject(edits, fn e ->
        line = text |> binary_part(0, e.start) |> String.split("\n") |> length()
        MapSet.member?(kept_lines, line)
      end)
    else
      edits
    end
  end

  # Elixir files only: name the long module with an alias where credo would flag the call, then
  # put the touched alias blocks back in order.
  defp hoist_and_sort(new_text, old_text, path) do
    if new_text != old_text and Path.extname(path) in [".ex", ".exs"] do
      {hoisted, issues} =
        if :persistent_term.get({__MODULE__, :hoist}, true),
          do: Planes.Move.Hoist.run(new_text, old_text, path),
          else: {new_text, []}

      {Planes.Move.AliasSort.run(old_text, hoisted), issues}
    else
      {new_text, []}
    end
  end

  defp tag({sev, line, msg}, path, _text), do: {sev, path, line, msg}

  # a short alias name that two different modules now share, which they did not before
  defp alias_collisions(path, old_text, new_text) do
    if Path.extname(path) in [".ex", ".exs"] and old_text != new_text do
      with {:ok, old} <- Code.string_to_quoted(old_text, columns: true),
           {:ok, new} <- Code.string_to_quoted(new_text, columns: true) do
        old_dups = dups(Rewrite.alias_entries(old)) |> Map.keys() |> MapSet.new()

        for {short, entries} <- dups(Rewrite.alias_entries(new)),
            not MapSet.member?(old_dups, short) do
          lines = entries |> Enum.map(&elem(&1, 3)) |> Enum.uniq() |> Enum.join(", ")

          fulls =
            entries |> Enum.map(&Names.join(elem(&1, 1))) |> Enum.uniq() |> Enum.join(" and ")

          {:error, path, nil,
           "alias collision after the move: `#{short}` now names #{fulls} (lines #{lines})"}
        end
      else
        _ -> []
      end
    else
      []
    end
  end

  defp dups(entries) do
    entries
    |> Enum.group_by(&elem(&1, 0))
    |> Enum.filter(fn {_, es} -> es |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() > 1 end)
    |> Map.new()
  end

  # ---- formatting --------------------------------------------------------------------------

  defp format(root, files) do
    files
    |> Enum.group_by(&project_of(root, &1))
    |> Enum.flat_map(fn {proj, fs} ->
      dir = Path.join(root, proj)
      rel = Enum.map(fs, &Path.relative_to(&1, proj))

      rel
      |> Enum.chunk_every(100)
      |> Enum.flat_map(fn chunk ->
        env = [
          {"CADENCE_ADMIN_EMAIL", nil},
          {"CADENCE_ADMIN_DISPLAY_NAME", nil},
          {"CADENCE_ADMIN_PASSWORD", nil}
        ]

        case System.cmd("mise", ["exec", "--", "mix", "format" | chunk],
               cd: dir,
               env: env,
               stderr_to_stdout: true
             ) do
          {_, 0} ->
            []

          {out, code} ->
            [{:error, proj, nil, "mix format exited #{code}: #{String.slice(out, 0, 300)}"}]
        end
      end)
    end)
  end

  defp project_of(root, file) do
    file |> Path.dirname() |> climb(root)
  end

  defp climb(".", _root), do: "."

  defp climb(dir, root) do
    if File.exists?(Path.join([root, dir, "mix.exs"])),
      do: dir,
      else: climb(Path.dirname(dir), root)
  end

  # ---- output ------------------------------------------------------------------------------

  defp summary(s) do
    errors = Enum.filter(s.issues, &(elem(&1, 0) == :error))
    notes = Enum.filter(s.issues, &(elem(&1, 0) == :note))

    Enum.each(Enum.uniq(notes), fn {_, path, line, msg} ->
      IO.puts("note: #{loc(path, line)}: #{msg}")
    end)

    Enum.each(Enum.uniq(errors), fn {_, path, line, msg} ->
      IO.puts("ERROR: #{loc(path, line)}: #{msg}")
    end)

    collisions = Enum.count(errors, fn {_, _, _, m} -> String.contains?(m, "alias collision") end)
    concat = Enum.count(errors, fn {_, _, _, m} -> String.contains?(m, "Module.concat") end)
    skipped = Enum.count(errors, fn {_, _, _, m} -> String.contains?(m, "pair skipped") end)

    IO.puts("""

    #{if s.dry?, do: "DRY RUN: nothing was changed", else: "done"}
      rules:                    #{s.rules}
      modules moved:            #{s.modules}
      files moved:              #{s.files_moved}
      files rewritten:          #{length(s.rewritten)}
      alias collisions:         #{collisions}
      unresolved Module.concat: #{concat}
      skipped pairs:            #{skipped}
      other errors:             #{length(Enum.uniq(errors)) - collisions - concat - skipped}
      notes:                    #{length(Enum.uniq(notes))}
    """)

    if errors != [], do: System.halt(1)
  end

  defp loc(path, nil), do: to_string(path)
  defp loc(path, line), do: "#{path}:#{line}"
end

if System.get_env("PLANES_MOVE_LIB") != "1" do
  Planes.Move.main(System.argv())
end
