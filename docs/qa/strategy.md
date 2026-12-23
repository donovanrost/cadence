# QA strategy

How Cadence checks that it is fast, scales, and renders correctly. Written for an engineer or agent
who joins later. The effort that built these instruments, audited the product with them and fixed the
findings is recorded in [the audit](AUDIT.md) and [its decisions](DECISIONS.md).

Three rules sit under everything:

- **Performance is the target.** A screen is ready quickly at the reference fleet, an endpoint answers
  quickly, and neither gets slower as the fleet grows. Query counts are a diagnostic and a scaling
  proxy, never a limit to enforce.
- **Correct rendering is the floor.** No `[object Object]`, `undefined`, `NaN` or `Invalid Date` on
  screen, and no uncaught error.
- **Tests are fast.** Nobody runs a slow suite, so every browser test has a time budget and so does
  every run.

500 spacecraft is the floor (CLAUDE.md). A change that touches a read proves it scales with a
scaling test; time is graded at a checkpoint, not by each change (see "How to measure").

## Which instrument catches what

| Problem | Instrument | Where it runs |
| --- | --- | --- |
| Formatting, compile, credo, architecture, test files that do not compile, frontend lint and types | `scripts/gate backend\|frontend\|all` | Every change, before a push |
| A wrong result in one area | The area's suite: `mix test.<area>`, `mix test.root`, `mix test.planes` | The area you touched; CI runs all |
| Every suite at once | `scripts/qa/milestone_suites.sh` | A milestone, on a quiet machine |
| Cost that grows with the fleet or with history | Scaling tests, `apps/cadence_web/test/cadence_web/scaling/` | `cd apps/cadence_web && mise exec -- mix test test/cadence_web/scaling` |
| A new GET route that grows | `endpoint_sweep_scaling_test.exs` reads every GET route from the router at two sizes ("The endpoint sweep") | Same suite; the gate does not run it |
| A list cap that fails a read, a cut list read as the whole | `frontend/tools/strict-caps.mjs` (`// bound:`), `frontend/tools/cut-notes.mjs` ("Bounds on lists") | `pnpm test:tools`, in the gate |
| A baseline that needs another area's table | `scripts/db/verify_baselines.sh`, part D | The gate (backend) |
| One request's cost | `x-cadence-db` response header, `cadence.db.*` span attributes | Dev stack and test (never production) |
| Which SQL a run spends its time on | `pg_stat_statements` through `scripts/db/top_statements.sh` | One stack's database |
| An endpoint over its time target | Timed sweep `scripts/qa/measure/time_sweep.py` | A quiet laptop, measurement stack |
| A screen over its time target, a request chain, a whole-fleet read, an unexpected error | The crawler `pnpm test:crawl` | A measurement stack |
| `[object Object]` and its relatives | Rendering sweep (`SWEEP_PATTERNS`), run in every Playwright test and in each crawl visit | Browser suite and crawler |
| Layout shift | Cold-load CLS in the crawler (desktop and `CRAWL_VIEWPORT=phone`) | Crawler |
| A user journey, accessibility, scale probes | Playwright projects | Measurement stack |
| A slow or sleepy test | Test budgets, the budget reporter, six ast-grep bans | Every Playwright run |
| A string built from `undefined` or an object | `typescript/restrict-template-expressions`, `no-base-to-string`, `restrict-plus-operands` in `vp lint` | The gate |
| A screen reading the whole fleet | ast-grep rule `fleet-roster-outside-fleet-now`; crawler check `fleetReads` | The gate; the crawler |
| What happened in a live stack | LGTM (Loki, Grafana, Tempo, Mimir) and Faro | Local; Faro off in production |
| A slow screen on real data | Aged 30-day snapshots | Measurement stack |

### The gate

`scripts/gate backend|frontend|all` mirrors CI's quality job. Backend steps: `format.all`, compile
every project with warnings as errors, `credo --strict`, `workspace.check`, the extension check, the
architecture check, dev-script compile, test homes and test files compile per project. Frontend
steps: `vp lint`, `vp fmt --check`, workspace typecheck, `test:structure`, `lint:structure`,
`test:tools`, and the tests and build of the projects the diff touches. `GATE_BASE` sets the diff
base, `GATE_ALL_TESTS=1` tests every project. Every step runs, nothing is truncated, the exit code is
non-zero if any step failed. Run it with `env -u OTEL_EXPORTER_OTLP_ENDPOINT` when a stack's OTLP
variables are in your shell. Run it in the foreground and read every `FAIL` line.

The backend step `baselines migrate per area stack` is `scripts/db/verify_baselines.sh` (17 to 24 s).
Its part D migrates, for every area app, a database that holds only that app's baseline and those of
the areas it depends on, so a baseline that names a table of an area outside its stack fails. Its
parts A to C (`--adr026-proof`) are the one-off comparison with the pre-ADR-026 tree; every later
migration makes them differ, so they are not run routinely.

The gate compiles test files but does not run them. A change to a contract runs the specs that name it
(Playwright specs, scaling tests, the test of each known entry), not only the gate; several R nodes
left specs stale because nobody ran them (BUG-MS2-3).

**Commit through the precommit hook.** Never `git commit --no-verify`: the hook (`hk.pkl`) formats the
Elixir files and runs `mix precommit.checks` (format, compile, credo, the architecture checks), and a
node skipped it once (R122). If the hook is slow under load, wait for it. In a worktree with a stack, `mise.local.toml` carries the
stack's admin variables and a plain shell does not, so the hook stops on "admin email and password
together"; commit with `mise exec -- env -u CADENCE_ADMIN_EMAIL -u CADENCE_ADMIN_PASSWORD git commit`.
After a migration, run `mix db.setup.test` in the app you test (`apps/cadence` for `cadence_web`).
`mise exec` puts `OTEL_EXPORTER_OTLP_ENDPOINT` back, and with it set four web span tests in
`observability/` fail (BUG-H1-1, BUG-MS2-1), so run suites as
`mise exec -- env -u OTEL_EXPORTER_OTLP_ENDPOINT mix test`.

### Scaling tests

`CadenceWeb.Scaling.assert_scales/3` builds two worlds from one recipe (default 4 and 40
spacecraft, or the same history at two lengths), runs the request once to warm up and twice to
measure, and compares:

| Class | Statements | Rows returned |
| --- | --- | --- |
| `:constant` (default) | exactly equal | grows by at most 8 |
| `:page` (a list with `limit:`) | exactly equal; page 2 costs what page 1 costs | as constant |
| `:output` (one row per spacecraft by design, a reviewed list) | exactly equal | at most `ceil(rows(N1) * N2 / N1) + 8` |

Channel joins and first snapshots are measured the same way. A failure names the statement that
grew. The suite budget is 60 s (`targets.json`, `scaling.suite_budget_s`), so a scaling test never
seeds the reference fleet.

**Known entries.** `CadenceWeb.Scaling.known_findings/0` maps `{endpoint, quantity}` to the finding
ids that explain the failure. An entry must fail: if the endpoint starts to pass, the test fails
until the entry is removed, so the list only shrinks. Today it is empty: the last entries (`GET /contact-planning` and its templates,
QA-1902; `GET /fleet [limit=5]`, QA-5001) were removed when their fixes landed.

**Listen ports.** A scaling world that stages transports needs listen ports that never collide with
another world's or another worktree's. `CadenceWeb.Scaling.listen_port_base(n)` returns
`20_000 + n * 1_000` for a world of `n` things (n from 1 to 45, so every port stays under 65,535); use
it, never `:rand` (a random draw gave a port over 65,535 and an invalid `setup_all` three times: BUG-MS3c-1,
BUG-MS3d-1, BUG-MS3d-2).

### The endpoint sweep

`endpoint_sweep_scaling_test.exs` reads every GET route of the console API at two fleet sizes (12 and 40
spacecraft: a bounded first page must be full in the small world) and two history lengths, with the
same statement and row rules as above. The routes come from the router through
`CadenceWeb.ScalingEndpoints` (`apps/cadence_web/test/support/scaling_endpoints.ex`), so a new route is
swept with no edit. Run it after `mix db.setup.test` in `apps/cadence`:

```sh
cd apps/cadence_web && mise exec -- env -u OTEL_EXPORTER_OTLP_ENDPOINT mix test test/cadence_web/scaling/endpoint_sweep_scaling_test.exs
```

The gate does not run it, so run it when you add or change a route (R124 missed this). A route that
needs a query answers 422 in the sweep until it has a line in `@queries` in that file; a query that
names the craft writes `:spacecraft_id` (filled from the world). A list that takes `?limit=` is checked
as a page at a limit under the sizes. Three lists that are one row per spacecraft by design
(`/fleet/layout`, `/fleet/ids`, the directory) are `:output`. A route the worlds cannot reach (it needs
a command group, a pass, a plan) is listed with its reason in `ScalingEndpoints.not_exercised/0`, a
strict list, and is timed on a stack instead.

The **timed** endpoint sweep is a different instrument:
`scripts/qa/measure/time_sweep.py` reads a routes file (`route|query|class` per line, `#` comments),
signs in, resolves every path parameter from live data, discards 3 warm-ups and measures 30 requests
per route. `routes.ms3b.txt` is the current full list (171 routes graded on the aged mission; it is also
the list `aged_warm` reads); `routes.ms2.txt` and `routes.ms3.txt` are earlier lists;
`routes.stress.txt`, `routes.queue.txt` and `routes.cpa.txt` are short ones; `routes.ms3b-extra.txt` is
the one route (`awaiting-go` with `target={spacecraft_id}`) added after the others. A new route that no
file lists is not timed: add its line to `routes.ms3b.txt`.

### Bounds on lists

Two console checks keep a read from failing on a list the server does not bound, and keep a thinned
list from reading as the whole. Both run in `pnpm test:tools` (so in the gate), and both come from QA-2416.

- **`// bound:`** (`frontend/tools/strict-caps.mjs`). A strict `d.array(reader, max)` throws when the
  server sends more than `max`, and the screen then reads "The server sent data this console does not
  understand". A strict cap above 20, or with no explicit cap, carries a comment on its line or the
  two above, `// bound: <the server bound> (<file:line>)`, that names what bounds the list. A list
  that grows with the fleet or history is read with `cut`, `capped` or `perItem` instead, which
  degrade past their cap.
- **Cut notes** (`frontend/tools/cut-notes.mjs`). A list read with `cut` keeps the count of what it
  left out, and some view of its feature must read that count (`omittedOf`, `withOmitted`, `joinCut`,
  `cutTotal`, `cutSuffix`, `firstOfText`, or `<OmittedNote>`) and say "first N of M". A cut whose count
  is deliberately not drawn says why in an `// omitted: <where the whole count comes from>` comment.
  `KNOWN` in that file is empty.

**Change-set bounds.** The server bounds every list a change set, its preview and a rollback derive
from, and the console readers are strict at exactly those bounds (`features/changes/server-bounds.test.ts`):
1,000 ops in a stored set and in one stage call (`Cadence.Fleet.ChangeSets.Limits.max_set_ops/0`),
1,000 ledger entries one rollback undoes, 500 leaf paths in one document, 50 keeps named per effect, 64
verifiers per command. A stage past the bound is refused (`change_set_full`, 409), a rollback past it is
`rollback_too_large` (422). A bound is a number to keep honest, not only a reader cap: a preview of
1,000 ops is graded against the `data` class (500 ms), and the R136 timing at 1,000 ops is create 381,
update 397, delete 435 ms (max of 6, MS3e).

### Server cost diagnostics

In dev and test every console request carries
`x-cadence-db: queries=N; db_ms=N; queue_ms=N; wall_ms=N; rows=N; repeated=N`. `wall_ms` is the
server time the endpoint targets are graded on. `repeated` counts executions of statements run more
than three times (an N+1 shows up here). The same numbers are span attributes
`cadence.db.queries|ms|rows|repeated` in Tempo, and channel joins and first snapshots report them
too. In test mode the cost also carries the full statement histogram, which is how a scaling failure
names a statement. Production builds do not send the header.

`pg_stat_statements` tells which SQL the time went to; see
[the statement report](../how-to/find-slow-sql-with-statement-stats.md).

### The crawler

`pnpm test:crawl` visits every console route once per persona, from a route table generated from the
real router, so a new route is crawled with no edit. Each visit measures ready time (warm hops and
cold loads), boot, long tasks and total blocking time, layout shift, the `/api/v1` requests of the
load (count, bytes, serial depth, repeated endpoints, spacecraft in URLs), `fleetReads` (a read of the
whole fleet outside Fleet and Now), errors, rendering faults and the persona's gates, and judges them
against `targets.json`. Modes: `sweep` (indicative; 3 workers unless
`CRAWL_WORKERS` says otherwise) and `timing` (one worker, quiet-machine check, the numbers a timing
report quotes).

On this laptop a **strict** crawl (the max of the loads, no known entry hiding a miss) is graded only
with `CRAWL_WORKERS=1` at quiet (DEC-ORCH-30). A three-worker strict crawl is still run at a checkpoint
but is diagnostic: its offenders are read through the report's slowest-load column, and an offender
counts only if it reproduces at one worker or under `EXPLAIN (ANALYZE, BUFFERS)`. The three-worker
offenders of MS3e and MS3f were single requests of statement time while the load average rose to 13 to
47, and none reproduced at one worker. The report names, for every offender, the request of its **slowest load**, cold or warm
(`Stats.slowestLoad`, BUG-R157-1); before that fix a cold offender showed a warm hop's request.

The timing-mode preflight refuses to start above a load average of 0.25 x cores unless
`CRAWL_ALLOW_BUSY=1`, and lists "busy" runners (`mix test`, `playwright test`, and so on) that use CPU.
It ignores the crawl's own process lineage and idle shells whose command line only mentions those words
(`busyProcesses` in `e2e/crawl/conditions.ts`; BUG-MS3e-1: an agent's own shell used to make every
timing crawl report `quiet: false`). Details and known-entry handling:
[run the crawler](../how-to/run-the-crawler.md).

### Playwright projects and budgets

| Project | What it is | Wall budget |
| --- | --- | --- |
| `setup` | Signs each persona in once | n/a |
| `desktop`, `desktop-serial` | Journeys; serial stages a change set, one worker | 30 s, 15 s |
| `a11y-desktop-{admin,member}`, `a11y-phone-{admin,member}` | axe and keyboard passes at 1440 and 390 px | 50 s, 40 s |
| `scale` | Fleet push and render at 500 and 1,000 spacecraft | 60 s routine, 120 s full |
| `crawl-prepare`, `crawl` | The crawler | 150 s target, 240 s fail (a timing grade may take 600 s) |

`pnpm test:e2e` is the routine run (180 s budget), `pnpm test:e2e:full` the milestone run (300 s).
Traces are off locally (recording costs about a tenth of every test's time, R154) and on in CI;
`E2E_TRACE=on` records again when a local failure needs one.
Per-test budgets, the worker rule and the bans are in
[the e2e guide](../apogee/qa/e2e.md#speed).

### Observability

The shared LGTM stack and Faro are described in
[the local observability stack](../how-to/local-observability-stack.md). Three provisioned dashboards
serve QA (`Cadence / Screens`, `Endpoints`, `Database`) and a generated alert file carries the
targets. **Faro is off in production**: the server renders its meta tag only when `CADENCE_FARO_URL`
is set and production does not set it. Timed runs have Faro off; one Faro-on run is taken to check
its overhead.

### Aged snapshots

A 30-day mission at 500 spacecraft (5.1 million observations, contacts, commands, alarms, events) is
built once by `dev/stack aged build` and restored in seconds with `dev/stack aged restore`. A
snapshot is valid for the UTC day it was built, because windows such as "the last 24 hours" are
relative to the build. [How to build and use one](../how-to/aged-snapshots-and-timing-sweeps.md).

- **Where it lives.** A snapshot directory (`<spacecraft>-<days>-<digest>/`, with `manifest.json` and
  the QuestDB clone) is written under the building worktree's `var/aged/`; its Postgres template
  database (`cadence_aged_*`) is on the shared server. Removing the worktree removes the directory and
  orphans the template (BUG-ORCH-7: two worktrees' snapshots were lost this way). Restore from another
  worktree's directory with `dev/stack aged restore --from <dir>`; the QuestDB copy is an APFS clone
  and the source is never written. Before removing a worktree, check its `var/aged/`.
- **The key** is a digest of the recipe: `dev/aged/profile.json`, `dev/aged/*.exs`, `*.sql` and `*.sh`,
  `packages/cadence_history/lib` and the area baselines. Any change to one makes a new key and orphans
  the old snapshots, so a recipe change is a rebuild, and `aged status` says whether the recipe still
  matches.
- **`aged_warm`.** A restored database has cold shared buffers: the first read of each route paid 1 to
  2 s of statements (QA-MS3d01, rejected as environment). `dev/stack` runs `aged_warm` after
  `aged restore` and after `up --measure --aged`: it reads every route of `routes.ms3b.txt` twice
  through `time_sweep.py` and prints `warmed 172 routes (10 s)`. `AGED_WARM=0` skips it. It lives in
  `dev/stack`, not in `dev/aged/aged.sh`, because editing that file would change the key.

## Known findings

Every instrument that can fail on the product has one mechanism for "this fails today because of
QA-n":

- it names the finding id at the exact place (a scaling entry, a crawl entry, a budget allowlist
  entry, a rendering entry);
- it is **strict**: when the product starts to pass, the check fails until the entry is removed, so
  the list only shrinks;
- nobody adds an entry without a finding in [the audit](AUDIT.md), and nobody skips, weakens or
  deletes a test to make it pass.

| List | File |
| --- | --- |
| Scaling | `CadenceWeb.Scaling.known_findings/0` |
| Crawl (fresh, aged, phone) | `frontend/apps/console/e2e/crawl/known-findings.ts` (`CRAWL_KNOWN`) |
| Rendering | `frontend/apps/console/e2e/support/rendering-known.ts` |
| Test over budget | `frontend/apps/console/e2e/support/budget-allowlist.ts` |
| Dev-seed guard | none: `dev_seed_guard_test.exs` exempts the aged builder (`dev/aged/`, three tables) by rule |

Every list is empty today (the guard has no list). QA-MS3f01 (open, mitigated by R158) has no entry: R158's
four single-worker aged phone runs were clean, so a strict crawl that shows it again is the evidence to capture.

**Recording.** A finding is a `## QA-<id>: <title>` block in [the audit](AUDIT.md) with `Class`, `Where`,
`Evidence`, `Impact`, `Suspected cause` and a `Found by: <node> · Status:` line. The id is `QA-` and a
node's number plus a two-digit counter (`QA-15501`), or `QA-MS3f01` for a milestone. The status is
`open`, `suspected` (read in code, never measured over target), `rejected (<node>): <the test that
shows it does not hold>`, `fixed (<node>)` with the test, `deferred` or `closed`. A decision is
`DEC-<node>-<n>` in [the decisions](DECISIONS.md). A fix that makes an entry stale removes the entry in
the same change. Reference seeds and scripts say why in a comment, not in a node report: no
code comment points into a work folder that will not last.

## Targets

The numbers live in [`targets.json`](targets.json). It is the single source for the crawler, the
scale and budget tests, the timed sweep and the generated Grafana alerts; only the user changes a
number. `grafana_qa_targets_test.exs` and `budget.test.ts` fail when a copy drifts from it. The
file is at `docs/qa/targets.json`.

| Quantity | Reference (500) | Stress (1,000) |
| --- | --- | --- |
| Endpoint, detail (p95, server time) | 100 ms | 100 ms |
| Endpoint, list page | 150 ms | 200 ms |
| Endpoint, aggregate (`/counts`, `/action-queue`, `/fleet`) | 250 ms | 400 ms |
| Endpoint, data (history, passes, events) | 500 ms | 750 ms |
| Write | 300 ms | 300 ms |
| Channel join | 100 ms | 150 ms |
| First snapshot | 300 ms | 500 ms |
| Screen ready, warm p95: ops / setup / admin / data | 800 / 1,200 / 1,200 / 2,000 ms | 1,500 / 2,000 / 1,200 / 3,000 ms |
| Screen ready, cold p95: ops / setup / admin / data | 2,000 / 2,400 / 2,400 / 3,200 ms | same |

Every screen also holds: boot 1,000 ms, never-ready 15,000 ms, longest long task 200 ms, total
blocking time 200 ms (data 300 ms), INP 200 ms, CLS 0.1, heap after GC 150 MB, a full-fleet push
applied in 100 ms. A screen is **ready** when its route resolved, the shell is ready, no remote read is
pending, the first live frame is applied (or the screen is marked stale) and a frame was presented
(`body[data-screen-ready]`).

Server time is the duration of the Phoenix endpoint span, p95 over n >= 30 after 3 discarded
warm-ups (writes: n = 10, max). The endpoint class of a route is decided by rule in
`scripts/qa/measure/time_sweep.py` (`DATA`, `AGGREGATE`, the route list). `targets.json` also
names a 2,000-spacecraft client-only stress size.

Test budgets (seconds, fail / warn): journey 5 / 3, a11y 8 / 5, scale 10 / 6, setup 5 / 1, mutate
20 / 10, confirm 120 / 60, crawl visit 20 / 5. Run
budgets: routine 180 s, full 300 s.

## How to measure on a laptop

A time measured carelessly is worse than none.

- **A quiet machine, and alone on it.** No other build, test suite or stack is running, yours or
  another agent's (DEC-ORCH-26). Single slow requests in a timing run came from neighbours: another
  node's test database and autovacuum on the shared Postgres (QA-14101), which `quiet_wait.sh` cannot
  see. So a checkpoint's timing steps (the sweep, the timing crawls, the change-set timing) run with
  nothing else started. `scripts/qa/measure/quiet_wait.sh <database> <out-file>` waits for load1 below
  4 and no other active backend on the stack's database, held for 2 minutes (bounded at 45 minutes; it
  exits 1 when the bound is reached). The crawler's own preflight in `timing` mode refuses to run above
  load1 of 0.25 x cores unless `CRAWL_ALLOW_BUSY=1`, and the report says so. Record `uptime` before and
  after, and the load each number was taken at.
- **The measurement stack.** `dev/stack up --measure` serves the production console build from
  Phoenix with CI's shape (`CADENCE_CI_SERVER=1`, no code reloader). `--profile=reference` makes every
  spacecraft active (needed for history) and seeds two fixtures that the crawls and sweeps read:
  the command fixture (one command group and one pass, `EARENDIL_SEED_COMMAND_FIXTURE`) and the alarm
  fixture (`EARENDIL_SEED_ALARM_FIXTURE`, `dev/seed/earendil_alarm_fixture.exs`: one 100 s downlink pass
  booked over REST on the spacecraft whose pass begins soonest, so the crawled craft has an active
  alarm and an alarm history; the seed waits for the pass to end, which adds 100 s plus the wait for the
  pass to begin, usually 15 to 120 s, to a reset). A variable already set in your shell wins, so unset `EARENDIL_*` before a reference reset.
  Faro off. Never time the Vite-served dev stack.
  - **Switching a stack from dev to measure** (or back) needs `CADENCE_CI_SERVER=1 mix compile --force`
    in `apps/cadence_web` first: `code_reloader` and Tidewave are read at compile time, and a build
    compiled under the other setting fails the boot-time compile-env check (R137, R138).
  - **Port 10010 on slot 10.** Docker cannot bind `127.0.0.1:10010` (the slot's QuestDB HTTP port) on
    this machine though nothing on the host holds it (BUG-R50c-1, BUG-R141-2, open). Set
    `CADENCE_DEV_QUESTDB_HTTP_PORT=10910` (any free port) for every `dev/stack` call of that stack,
    or move the worktree's entry in the slot registry (`~/.cache/cadence/dev-slots`) to another slot.
- **Three data sets.** Fresh reference: 500 spacecraft and 15 minutes of simulator. Aged: the same
  with 30 days of history (restore a snapshot). Stress: `EARENDIL_SPACECRAFT_COUNT=1000`.
- **Endpoints.** Discard 3 warm-ups, take n = 30 per sweep, run 3 sweeps and pool: 90 samples, p95
  of `wall_ms`. (`n` drops to 10 per sweep for a route whose warm-up median is over 1 s.)
  `scripts/qa/measure/run_sweeps.sh` and `pool.py` do this.
- **Screens.** A strict crawl grades the max of 3 loads, which is sensitive to one slow load, so on
  this laptop it is graded only with `CRAWL_WORKERS=1` at quiet (DEC-ORCH-30); a three-worker strict
  crawl is diagnostic (see "The crawler"). For timing, run `CRAWL_MODE=timing` and grade the
  **median** of the warm and of the cold loads with `scripts/qa/measure/median_grade.py`. Confirm an
  offender with 20 loads (`run.sh --confirm`): `confirmed` when its p95 is over, `not-confirmed` when
  it was noise. A spike that appears in one run in three at one worker (QA-MS3f01) is an intermittent
  finding: capture the statement with `auto_explain` (`log_min_duration` 100 ms, analyze, buffers,
  `log_lock_waits`, this database only) while it happens, or show with `EXPLAIN (ANALYZE, BUFFERS)`
  what pages it reads that the warm sweep does not.
- **Disk.** An aged build refuses to start with less than 30 GiB free. The snapshot is a Postgres
  template database (about 1.1 GB, twice with its template) and an APFS clone of QuestDB (about
  4 to 6 GB, shared until the two diverge). Raw run data goes to `~/qa-artifacts/`, never into git;
  commit only summaries.
- **R-style fixes prove themselves with scaling tests; time is graded at checkpoints.** Several
  fixes build at once, so none can take a quiet timed measurement. A fix is proven by its scaling
  test (statements equal at 4 and 40) and targeted unit tests, optionally `EXPLAIN (ANALYZE,
  BUFFERS)` quoted as plan shape and rows, never as a timing claim. The time targets are graded by
  one person on a quiet machine on a freshly built aged snapshot, at a checkpoint (DEC-ORCH-12).
- **Cite evidence you opened.** A number in a report is quoted from output you produced and read in
  the same step, with the command.

## Where the results stand

State at MS3e and MS3f (2026-12-22), on an aged snapshot of the same UTC day (500 spacecraft, 30 days),
a fresh reference stack and, for change sets, 1,000 spacecraft. Every number below says its load in the
node's own record; none was taken on a hosted runner.

**Endpoints.** The aged sweep (171 routes from `routes.ms3b.txt`, n = 90 pooled, quiet held 120 s, load1
2.64 at the start) passes 171 of 171 (MS3d: 1 over). First audit (AU1, 2026-12-17) against the milestone
re-measure MS2 (2026-12-19) and MS3e, server p95 in ms, aged 500 as the administrator:

| Route | Target | First audit | MS2 | MS3e | Fresh 500 (MS2) | Stress 1,000 (MS2) |
| --- | --- | --- | --- | --- | --- | --- |
| `/action-queue` | 250 | 9,312.8 | 54.5 | under target | 15.5 | 21.0 |
| `/counts` | 250 | 8,576.8 | 153.9 | 75.8 | 17.2 | 26.5 |
| `/fleet` | 250 | 3,594.7 | 165.1 | under target | 17.9 | 22.6 |
| `/contact-plans/days` | 250 | 3,774.1 | 31.0 | under target | 13.9 | 16.5 |
| `/contact-plans` | 150 | 2,565.0 | 5.7 | under target | 4.2 | 4.5 |
| `/spacecraft/:id/uplink` | 250 | 2,508.7 | 13.9 | under target | 8.2 | 8.7 |
| `/command-groups?limit=25&tab=` (4 tabs) | 150 | 2,201.1 (unpaged) | 10.1 to 76.7 | under target | 9.3 to 14.5 | 6.6 to 14.8 |
| `/contact-plans/:plan_id` | 100 | 324.8 | 59.2 | 82.0 | n/a | n/a |
| `/passes` 7-day window, 500 rows | 500 | n/a | 111.1 | under target | 5.0 | 4.9 |

MS3e's record lists six watched routes (`/counts` 75.8, `current?day=` 84.8, `/contact-plans/:plan_id`
82.0, `awaiting-go` 138.7 against 150, `command-groups/:id` 72.3, `provider-accounts/:id` 12.0) and the
total; "under target" means the route passed in that sweep without its own number in the record. The
unpaged `/command-groups` that was 226.6 ms at MS2 is no longer a finding: no console screen calls it,
and the groups waiting on a pass come from `/command-groups/waiting` (QA-5501, R80). At MS2 the fresh 500
and stress 1,000 sweeps were 137 of 137 each; the MS3b stress sweep of the six fleet routes was 9.5 to
20.4 ms against 200 to 400.

**Screens.** Strict crawls at one worker (DEC-ORCH-30, MS3f): fresh reference desktop and phone 196
visits each, 0 offending; aged desktop 196 visits, 0 offending; aged phone 1 offending visit
(`ops.commands`, orgAdmin, `/command-groups` 1,983 ms; QA-MS3f01, below); after R158's fixes the graded aged
phone crawl at one worker is 196 visits, 0 offending (`ops.commands` orgAdmin cold 146 ms, warm 46 to 62 ms),
and three `ops.commands` reruns are 0 offending. The median-graded timing
crawls are 0 over on all four runs (fresh and aged, desktop and phone). The first audit had 124 of 190
visits over on the aged mission.

**Browser suite** (MS3e, fresh ci 500 stack, `E2E_WORKERS=3`, `--repeat-each=3`, wall divided by 3):
`desktop` 25.0 s against 30; the four a11y walls 34.3 / 28.0 / 24.7 / 26.7 s against 50 / 50 / 40 / 40.

**Change sets and the lock.** The all-fleet review holds the mission's configuration lock for 341 ms at
500 craft (limit 1 s; MS3d 320 to 367 ms at 500 and 556 to 584 ms at 1,000, DEC-ORCH-29). A preview of
1,000 ops, max of 6: create 381, update 397, delete 435 ms against 500.

**Suites.** All 28 project suites green at MS3e; `cadence_web` 1,460 passed three runs in a row; console
2,888 tests, `apogee-ui` 244.

**Findings.** [The audit](AUDIT.md) holds 225 findings. All but the ones below are fixed, rejected with
the test that shows it does not hold, or closed.

## Open findings left for later

| Finding | What is left |
| --- | --- |
| QA-MS3f01 | `GET /missions/:id/command-groups` (16 statements) intermittently takes 0.9 to 2.0 s of statement time on the first load of `ops.commands` on a phone, on the aged restore at one worker: 2 of 4 single-worker runs, 0 of 5 with `auto_explain` on. The endpoint alone is 47.6 ms p95. Cause not captured; open and strict, mitigated by R158: three reads whose pages grew with history now cost what is open (the reconcile's settlement sweep, 2,724 buffers to 2 with `realized_contacts_to_settle_idx`; the Commands open-request read, 71.8 to 7.2 ms with `release_uncertain` in `command_release_attempts_live_idx`; the open counts, 164 to 4.6 ms cold with a by-key probe; DEC-R158-1). After it the graded aged phone crawl and three reruns are 0 offending. Left: the group progress statement reads about 1.9k pages cold for a 22-group page (bounded by the page, 29 ms warm). It closes when the next milestone's aged phone crawls at one worker are clean, or an `auto_explain` capture of an offending visit names a statement |
| QA-2309 | Watch. The receipt-time axis of point history and observations scans every partition in QuestDB; cost grows with a point's history and is far under target (page p95 14.0 ms at 30 days against 12.5 at 15; targets 150 to 500). Revisit if a target tightens |
| QA-7301 | Watch. The fleet push builds the whole roster once per push (`FleetStatus.load/3`, at most once a second per mission); p95 41.8 ms at 1,000 craft, 98.8 ms at 500 on the aged mission. The per-socket diff is gone (R105a) |
| `pass-review/daily` | Watch (BUG-R152-1). It aggregates a 30-day window of `contacts.contact_pass_results` by a parallel sequential scan with an external sort (4 MB `work_mem`): about 90 ms warm, 110 to 150 ms cold, 424 to 497 ms at the slowest visit of a loaded three-worker crawl. It reads every row of the window on every visit, so it grows with history. Within target; a roll-up is the shape of the fix if the target tightens |

**Open tooling problems** (formerly the bug register):

- **Docker cannot bind port 10010** (BUG-R50c-1, BUG-K1-1, BUG-R141-2). Workaround above
  (`CADENCE_DEV_QUESTDB_HTTP_PORT`). No container publishes the port and the host has no listener, so
  OrbStack's own forwarder is the suspect (environment, not Cadence); restarting OrbStack with no stack
  running is the untried next step.
- **`pg_stat_statements.max` is 5000** (BUG-AU1-2) and one aged sweep evicts about 138 entries, so the
  long tail of `top_statements.sh report` is incomplete. `STATS_MAX=10000 scripts/db/enable_statement_stats.sh --apply`
  raises it (restart).
- **Shared Playwright cache** (BUG-E1-2). `playwright install chromium` prunes builds that no installed
  Playwright references, so a worktree on another version loses its browser. Keep every worktree on one version.
- **A gate run that failed once and passed twice** (BUG-ORCH-1: `vp lint` and typecheck after a merge,
  output not captured). If it recurs, capture the whole output before rerunning; suspect stale
  incremental build state.
- **A slow aged build** (BUG-CPB-2). Invariant 7 (window) can fire when the build takes longer than its
  10-minute tolerance, because the app cancels expired requests when it starts after the history end.
  It did not fire at MS2 or later; if it fires, rebuild on a quiet machine. Whether the recipe or the
  tolerance is wrong is not decided.
- **No alarm on some craft in the first two minutes of a booked pass** (BUG-R126-2). The in-contact
  crawl books another craft up to 3 times; the simulator's waves per craft are not investigated.
- **Chaos lab** (BUG-L2-1, BUG-L2-2). `capture_observability` in `dev/chaos/lab.py` queries a metric
  that does not exist (`cadence_runtime_partition_checkpoint_recovery_total`; the catalog has
  `cadence.runtime.partition.snapshot.recovery`), and `dev/dashboard_ops_demo.exs` no longer runs after
  the ADR-026 split.

## What is not done yet

- **No CI integration.** Everything above runs on a laptop. The scale workflow and the browser suite
  in CI still use their own commands (the scale job lists projects itself and sets its own sizes).
  Wiring the gate, the scaling tests, the budgets and a hosted measurement run into CI is a later step.
- Timing numbers are laptop numbers, and the laptop is shared with its owner's work (an idle load
  average of 2.2 to 3.5 at MS3e and MS3f, above the crawler's own 2.0 line). A hosted, repeatable
  baseline of the QA targets (the timed sweep, the crawl) does not exist yet; `scale-scorecard.yml` and
  `scale-tests.yml` are dispatch-only workflows for fleet scale.
- The strict statistic (max of 3 loads) is graded on the fresh seed and, since MS3f, on the aged
  restore at one worker; the aged timing crawls are graded at the median. Concurrency (three workers,
  load tests) is not graded: the user deferred fleet load testing (DEC-ORCH-30).
- The change-set preview timing harness is `scripts/qa/measure/change_set_timing.exs` (stage and preview
  100, 500 and 1,000 transport ops; it prints, asserts no time; copy it into the scaling tests to run, as
  its moduledoc says). The lock poll (`lockpoll.py`) was a throwaway script, so a time check of the
  configuration lock needs a harness written under `scripts/qa/measure/`. The statement-count scaling
  tests (`change_set_bound_scaling_test.exs`, `transport_preview_scaling_test.exs`) stay.
