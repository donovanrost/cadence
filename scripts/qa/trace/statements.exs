# Runs an Elixir expression on the running dev stack node inside RequestCost.measure_block and prints
# the statements it ran (runs / rows), largest rows first. `org` and `mission` are bound.
# usage: mise exec -- elixir --sname probe_$$ --cookie $CADENCE_ERLANG_COOKIE scripts/qa/trace/statements.exs <node> '<expr>'
[node, expr] = System.argv()
node = String.to_atom(node)
true = Node.connect(node)
org = System.get_env("E2E_ORG_ID")
mission = System.get_env("E2E_MISSION_ID")

code = """
Logger.configure(level: :error)
org = "#{org}"; mission = "#{mission}"
{_r, cost} = CadenceWeb.Observability.RequestCost.measure_block(fn -> #{expr} end)
Logger.configure(level: :debug)
cost
"""

{cost, _} = :erpc.call(node, Code, :eval_string, [code], 60_000)

IO.puts(
  "queries=#{cost.queries} rows=#{cost.rows} db_ms=#{Float.round(cost.db_ms * 1.0, 1)} wall_ms=#{Float.round(cost.wall_ms * 1.0, 1)}"
)

cost.statements
|> Enum.map(fn {sql, runs} -> {sql, runs, Map.get(cost.statement_rows, sql, 0)} end)
|> Enum.sort_by(&elem(&1, 2), :desc)
|> Enum.take(8)
|> Enum.each(fn {sql, runs, rows} ->
  IO.puts(
    "#{String.pad_leading("#{runs}x", 4)} #{String.pad_leading("#{rows}", 6)} rows  #{String.slice(sql, 0, 150)}"
  )
end)
