# Captures the statements (SQL and bound params) an expression runs on the running dev stack node, then replays
# those whose SQL matches PATTERN as EXPLAIN (ANALYZE, BUFFERS) inside a transaction that is rolled back.
# Read-only expressions only. `org` and `mission` are bound in the expression.
# usage: mise exec -- elixir --sname probe_$$ --cookie $CADENCE_ERLANG_COOKIE scripts/qa/measure/explain_capture.exs <node> '<regex>' '<expr>'
# example pattern: 'open_idx|command_requests' ; the expression is Elixir run on the node.
[node, pattern, expr] = System.argv()
node = String.to_atom(node)
true = Node.connect(node)
org = System.get_env("E2E_ORG_ID")
mission = System.get_env("E2E_MISSION_ID")

code = """
org = "#{org}"; mission = "#{mission}"
{:ok, agent} = Agent.start_link(fn -> [] end)
id = "cpa-explain-" <> Integer.to_string(System.unique_integer([:positive]))
:telemetry.attach(id, [:cadence, :repo, :query], fn _e, _m, meta, agent ->
  Agent.update(agent, fn acc -> [{meta[:query], meta[:params]} | acc] end)
end, agent)
Logger.configure(level: :error)
result = try do
  #{expr}
after
  :telemetry.detach(id)
end
statements = agent |> Agent.get(& &1) |> Enum.reverse()
Agent.stop(agent)
re = Regex.compile!(~S{#{pattern}})
picked = statements |> Enum.filter(fn {sql, _} -> is_binary(sql) and Regex.match?(re, sql) and not String.starts_with?(sql, "EXPLAIN") end) |> Enum.uniq_by(&elem(&1, 0))
plans =
  Enum.map(picked, fn {sql, params} ->
    {:ok, plan} =
      Cadence.Platform.Repo.transaction(fn ->
        Cadence.Platform.Repo.query!("SET LOCAL statement_timeout = '60s'")
        r = Cadence.Platform.Repo.query!("EXPLAIN (ANALYZE, BUFFERS) " <> sql, params, timeout: 60_000)
        Cadence.Platform.Repo.rollback(Enum.map(r.rows, &hd/1))
      end) |> case do {:error, p} -> {:ok, p}; other -> other end
    {sql, plan}
  end)
{length(statements), plans}
"""

{total, plans} = :erpc.call(node, Code, :eval_string, [code], 300_000) |> elem(0)
IO.puts("statements run: #{total}; matching and explained: #{length(plans)}")

for {sql, plan} <- plans do
  IO.puts("\n---- " <> String.slice(sql, 0, 400) <> "\n" <> Enum.join(plan, "\n"))
end
