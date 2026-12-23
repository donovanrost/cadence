# Find slow SQL with statement stats

When an endpoint is slow, the question is which SQL the time went to. `pg_stat_statements` answers
it: calls, total time, mean time, rows and buffer hits per normalised statement. This guide covers
turning it on, getting the statement report for one request or one sweep, and reading it. The
strategy around it is [QA strategy](../qa/strategy.md#server-cost-diagnostics). Background on the
server settings is in [the dev environment](../dev-environment.md#postgres-statement-statistics).

Use it after the cheaper signals point at a route: the `x-cadence-db` header gives the query count,
`db_ms`, rows and `repeated` for one request, and a scaling test names the statement that grows. The
statement report gives the cost of each statement over many calls.

## One-time setup

Every stack shares one Homebrew Postgres, with one database per stack. The extension needs
`shared_preload_libraries`, so enabling it is one clean restart of the shared server. Do it once, in a
quiet window: every worktree's stack and test run loses its connections for a few seconds.

```sh
scripts/db/enable_statement_stats.sh                  # print the plan, change nothing
scripts/db/enable_statement_stats.sh --apply          # ALTER SYSTEM, clean restart, extension, verify
scripts/db/enable_statement_stats.sh --revert --apply # undo it
```

It also turns on `auto_explain` for statements over 200 ms (plans go to the server log).

## Report one stack

`dev/stack status` prints the stack's `database=cadence_dev_<slug>__<slot>`.

```sh
scripts/db/top_statements.sh reset  --db cadence_dev_<slug>__<slot>
# ... run the sweep, the crawl or the request against that stack ...
scripts/db/top_statements.sh report --db cadence_dev_<slug>__<slot> --out var/qa/statements/<name> \
  [--limit 20] [--min-calls 1]
```

`reset` clears only that database's rows, so other stacks' traffic never shows. `report` writes
`top-statements.txt` and `top-statements.json`: the top statements by total time, by calls and by mean
time, each with calls, total, mean and max ms, rows, shared blocks hit and read, hit percentage and
the normalised SQL (`$1` for literals), plus the window (time of the last reset) and the count of
evicted entries. A non-zero eviction count means `pg_stat_statements.max` is too small for the window.

## Attribute one route

`scripts/qa/measure/attribute.sh` resets the statistics, makes 5 untimed requests as the
administrator and writes the top 10 statements. Run it from the repo root under `mise exec --`, in the
stack's environment (`CADENCE_ADMIN_EMAIL`, `CADENCE_ADMIN_PASSWORD`, `E2E_MISSION_ID`, `BASE_URL`):

```sh
QA_DB=cadence_dev_<slug>__<slot> scripts/qa/measure/attribute.sh <name> /command-groups
```

The second argument is the path under `/api/v1/missions/<mission>`, query included. The output lands
in `$QA_ARTIFACTS/statements/<name>/` (default `~/qa-artifacts/measure/statements/<name>/`), outside
git.

## Read it

1. Look at the top statement by **total time**. A statement with a high mean and few calls is one
   expensive read; a low mean with thousands of calls is an N+1 (the response's `repeated` count says
   the same).
2. Look at **rows**. A statement that returns thousands of rows for a screen that shows 25 reads too
   much, whatever its time.
3. Look at the **hit percentage**. Reads off disk on a warm stack point at a missing index or a scan.
4. For the top statements take the plan by hand on the stack's database:
   `EXPLAIN (ANALYZE, BUFFERS) <statement>`. To replay what a request ran, with its bound
   parameters, use the probes (read-only expressions; the first rolls its plans back):

```sh
mise exec -- elixir --sname probe_$$ --cookie $CADENCE_ERLANG_COOKIE \
  scripts/qa/measure/explain_capture.exs <node> '<regex of the SQL>' '<elixir expression>'
mise exec -- elixir --sname probe_$$ --cookie $CADENCE_ERLANG_COOKIE \
  scripts/qa/trace/statements.exs <node> '<elixir expression>'
```

`<node>` is the stack's BEAM node (`cadence_<slot>@<host>`); the expression runs on it with `org` and
`mission` bound. `statements.exs` prints the statements the expression ran, largest rows first.

Quote plan shape and rows from an `EXPLAIN`, never a timing claim: a plan on a loaded machine proves
the shape, not the time.

## Gotchas

- The report is per database. Reset before the run, report right after; a long window hides the run
  you care about under background work.
- `pg_stat_statements` normalises literals, so two calls with different ids are one row. That is what
  you want.
- Grafana does not show the statistics (it has no Postgres datasource). It shows the per-request cost
  on the Endpoints dashboard instead ([observability stack](local-observability-stack.md#finding-things-quickly)).
