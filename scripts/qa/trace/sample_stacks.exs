# Samples the stacks of request-handling processes on a running dev stack node while a request runs.
# usage: mise exec -- elixir --sname probe_$$ --cookie $CADENCE_ERLANG_COOKIE scripts/qa/trace/sample_stacks.exs <node> <seconds> <match>
#
# Why not every process: at 500 craft the node holds on the order of 100,000 processes, and
# Process.info(pid, :current_stacktrace) over all of them took seconds per pass (BUG-MS3c-2: 4 samples in
# 10 s). Request code runs in the web server's connection processes, so each pass samples only the
# processes under CadenceWeb.Endpoint's supervision tree (found again every 250 ms, the connections come and
# go) and keeps the stacks whose text contains <match>. It reports how many passes it made.
[node, secs, match] = System.argv()
node = String.to_atom(node)
true = Node.connect(node)
secs = String.to_integer(secs)

sampler = """
fn match, secs ->
  walk = fn walk, sup, depth ->
    children =
      try do
        Supervisor.which_children(sup)
      catch
        _, _ -> []
      end

    Enum.flat_map(children, fn
      {_id, pid, :supervisor, _} when is_pid(pid) and depth < 6 -> [pid | walk.(walk, pid, depth + 1)]
      {_id, pid, _type, _} when is_pid(pid) -> [pid]
      _ -> []
    end)
  end

  candidates = fn ->
    case Process.whereis(CadenceWeb.Endpoint) do
      nil -> []
      sup -> [sup | walk.(walk, sup, 0)]
    end
  end

  started = System.monotonic_time(:millisecond)
  until = started + secs * 1000

  loop = fn loop, acc, pids, refreshed, passes ->
    now = System.monotonic_time(:millisecond)

    if now > until do
      {acc, passes}
    else
      {pids, refreshed} = if now - refreshed > 250, do: {candidates.(), now}, else: {pids, refreshed}

      acc =
        Enum.reduce(pids, acc, fn pid, acc ->
          case Process.info(pid, [:current_stacktrace, :status]) do
            [current_stacktrace: st, status: status] when st != [] ->
              text = Enum.map_join(st, "\\n", fn {m, f, a, loc} -> "  \#{inspect(m)}.\#{f}/\#{if is_list(a), do: length(a), else: a} \#{loc[:file]}:\#{loc[:line]}" end)
              if String.contains?(text, match), do: Map.update(acc, {status, text}, 1, &(&1 + 1)), else: acc
            _ -> acc
          end
        end)

      Process.sleep(10)
      loop.(loop, acc, pids, refreshed, passes + 1)
    end
  end

  loop.(loop, %{}, [], started - 1000, 0)
end
"""

code = "(" <> sampler <> ").(#{inspect(match)}, #{secs})"
{{res, passes}, _} = :erpc.call(node, Code, :eval_string, [code], 60_000)
IO.puts("passes: #{passes} in #{secs} s; distinct stacks: #{map_size(res)}")
res = res |> Enum.sort_by(&elem(&1, 1), :desc) |> Enum.take(12)
for {{status, stack}, n} <- res, do: IO.puts("#{n} samples (#{status})\n#{stack}\n")
