# Per-worktree development environment

Each worktree owns a stable slot, database, QuestDB container and data directory, simulator,
Phoenix server, and console Vite server. All HTTP and database ports bind to `127.0.0.1`.
The slot registry is under `${XDG_STATE_HOME:-$HOME/.cache}/cadence/dev-slots` and is
keyed by the worktree's absolute path. Slots 1–40 are available. Port and database settings,
plus random administrator, QA persona, provider, and Erlang cookie credentials, live in the
gitignored, mode-600 `mise.local.toml` at the worktree root. No command prints the credentials.

Prerequisites: local PostgreSQL, Docker, mise,
Elixir dependencies (`mise exec -- mix workspace.run -t deps.get`), and frontend dependencies
(`cd frontend && corepack pnpm install`).

```sh
dev/stack up       # create and migrate both stores, start services, seed data
dev/stack up --no-seed     # start services without any data seeds
dev/stack up --review      # build the console and serve it over this laptop's tailnet
dev/stack up --measure     # the CI console-e2e shape on loopback (no Tailscale); see below
dev/stack seed-rest        # rerun the REST Earendil and QA seeds against a running stack
dev/stack status   # show this slot's names, ports, and process state
dev/stack down     # stop this worktree's processes and QuestDB container
dev/stack reset    # drop this worktree's DB and QuestDB data, then rebuild
dev/stack reset --no-seed  # rebuild empty stores and start services for the REST harness
dev/stack env      # create/refresh mise.local.toml and show non-secret settings
```

`mise run stack up` and the other subcommands are equivalent. Default `up` is safe to rerun.
It starts the simulator, Phoenix and the Console dev server, then runs the standalone REST
seeds in order: Earendil, QA people, planning and two QA missions. `reset` deletes only this
slot's dev data. The scripts in `dev/seed/` use HTTP sessions and the simulator's HTTP API;
they never call Cadence domain modules.

For a tailnet review, run `dev/stack up --review` or add `--no-seed`. It builds the console
into Phoenix's `priv/static/console`, starts no console Vite server, and serves the built
console through `tailscale serve` over HTTPS to tailnet members only. `status` prints the
review URL; `down` removes this worktree's Serve listener. Each slot uses its own HTTPS
port, so another worktree's Serve configuration is left alone. Tailscale must be running,
and its CLI must be on `PATH` or available in `/Applications/Tailscale.app`. For another
CLI location, set `CADENCE_TAILSCALE_BIN`; to select an explicit tailnet origin, set
`CADENCE_DEV_REVIEW_ORIGIN=https://host.tailnet.ts.net:port` when starting the stack.
The endpoint allows that origin for the console socket and uses its host, scheme, and port
in generated URLs. Plain `up` clears the review origin and starts the console dev server.
The seed still calls Phoenix on loopback. Review mode uses known development credentials,
so use Tailscale Serve only; never enable Funnel for this stack.

For measurement and for running the browser suite the way CI does, run `dev/stack up --measure`
(also `reset --measure`). It is CI's console-e2e shape on loopback, with no Tailscale: it builds
the console into `priv/static/console` and sets `CONSOLE_VITE_ORIGIN=""` (Phoenix serves the
build, no Vite server), sets `CADENCE_CI_SERVER=1` in `mise.local.toml` (no code reloader, no
Tidewave) and compiles before the server starts, and runs the REST seeds with CI's seed env
(`EARENDIL_SEED_APPROVE_CONFIGURATION=0`, `EARENDIL_SEED_COMMAND_FIXTURE=1`).
Seed variables from the caller's environment override these defaults
(`EARENDIL_SEED_APPROVE_CONFIGURATION`, `EARENDIL_SEED_COMMAND_FIXTURE`,
`EARENDIL_SPACECRAFT_COUNT`). CI's values activate only EARENDIL-500; for measurement runs use
`dev/stack up --measure --profile=reference`, which approves the configuration so every spacecraft is
active and, like `ci`, seeds the command fixture (one command group and one pass, booked on the last spacecraft, the one the ci profile activates, at its first uplink-capable pass in the next six days; the pass can be a day or two ahead, so the seed does not depend on the time of day; an exported variable still wins). The reference profile also seeds the alarm fixture (`EARENDIL_SEED_ALARM_FIXTURE=1`, `dev/seed/earendil_alarm_fixture.exs`): one downlink pass of 100 s, booked over REST, on the spacecraft whose pass begins soonest. The simulator streams telemetry only during a booked pass, so without it no alarm exists on a fresh stack; with it the craft has active alarms and an alarm history, and the seed waits for the pass to end (it adds 100 s plus the wait for the pass to begin, usually 15 to 120 s, to the reset). The strict crawl crawls the spacecraft that has an alarm (`CRAWL_EXPECT_ALARM=0` turns that off for a stack seeded without it). The default profile is
`ci`. A profile seeds a fresh database: to switch profile use `dev/stack reset --measure --profile=<name>`
(a plain `up --profile=reference` over a `ci`-seeded database fails with 409
`spacecraft_catalog_set_by_profile`). `status` shows `mode=measure profile=<name>`. Bringing the mode up writes `var/stack/measure.json`
(`mode`, `profile`, `spacecraftCount`, `startedAt` in UTC, `commit`, and `history`, which is `"fresh"`
until a restore of the aged mission sets it to `aged-<days>d` and adds an `aged` block with the snapshot key,
profile digest, anchor and history end); the crawler and the audits read it to label what they measured,
and a plain `up` removes it.
`EARENDIL_SPACECRAFT_COUNT` passes through: 500 by default, up to 1,000 for stress
(`EARENDIL_SPACECRAFT_COUNT=1000 dev/stack up --measure`). `status` prints `mode=measure`, `mode=review`
or `mode=dev`. A plain `up` after it returns to dev mode (it recompiles with the reloader). The
mode is recorded in `var/stack/measure.mode`. `--measure` and `--review` are exclusive.
If another process holds the slot's QuestDB HTTP port, set `CADENCE_DEV_QUESTDB_HTTP_PORT`
(on every `dev/stack` command of that stack).

### The aged mission (30 days of history)

`dev/stack up --measure --aged[=DAYS]` (the reference profile) brings the stack up and restores the
snapshot of today if there is one, else seeds, builds `DAYS` (default 30) days of history and snapshots it.
`dev/stack aged build [--days D]` (the seeded stack is up), `snapshot`, `restore [--from DIR]`, `status` and
`drop` are the steps. A snapshot is a Postgres template database plus an APFS clone of `var/questdb` under
`var/aged/<spacecraft>-<days>-<digest>/` (the digest covers the profile, the recipe and the schema
baselines). It is valid for one UTC day: windows such as "the last 24 hours" are relative to the build.
The recipe is `packages/cadence_history`, the rates `dev/aged/profile.json`; what it holds and what it
cannot is in [aged snapshots and timing sweeps](how-to/aged-snapshots-and-timing-sweeps.md).

If a worktree database predates the per-layer schemas (every table was in `public`), run
`dev/stack reset`. The old migration ledger and schema cannot be upgraded in place; the platform
baseline reports that instruction before applying any DDL. Recreate your own test partition after
dropping its old database too (`dropdb cadence_test<N>`; the next `mix test` makes it).

Tables live in one Postgres schema per product area (`platform`, `mission_runtime`, `models`,
`fleet`, `data_connections`, `ground_network`, `contacts`, `contact_planning`, `telemetry`,
`commanding`, `workspace`); there is no `search_path`, so an unqualified table name fails.
Migrations are one directory per area under `apps/cadence_<area>/priv/repo/<area>/migrations` and run
through `mix cadence.db.migrate` (not `mix ecto.migrate`, which reads only `priv/repo/migrations`).
A new migration goes in its area's directory with a version after `20261217003811`. A test run of one
app migrates that app's area and the areas it depends on, so its test database holds only those
schemas. A database migrated by the per-layer baselines (schemas `management`, `data`, `control`,
`reads`) cannot be upgraded: `dev/stack reset`, or drop the test database.

For a fresh REST harness, use `dev/stack reset --no-seed` then `dev/stack seed-rest`.
The environment admin in `mise.local.toml` is the bootstrap credential; the client signs in
through the console. Set `EARENDIL_SPACECRAFT_COUNT` to 500 (default) or 1,000 and
`EARENDIL_SITE_COUNT` to 2–15 (default 10). Each phase prints wall time.
If you change either value on an existing stack, run `dev/stack reset` before seeding again;
the simulator retains site and profile state across ordinary `up` runs.

The Earendil seed imports and independently approves its command and telemetry catalog,
starts the simulator, provisions and syncs its provider, and probes the QuestDB dashboard
source. A second administrator accepts an invitation through the dev mailbox and approves
the fleet, its routes, and one bulk configuration review. The seed stages a profile pinned
to the catalog composition, station bindings, provider transports, spacecraft sources,
Telemetry Decom installations, configuration drafts, and orbit element sets. It imports
the six dashboards through REST with `identity: "keep"`. The QA seed accepts four people
through invitations, approves the planning policy, creates recurring templates and two
QA missions, and approves their fleets, sources, Telemetry Decom installations, and direct
route. Rerunning `seed-rest` reuses existing records. Its dynamic Earendil IDs are written
to the gitignored `var/stack/seed.ids` and `mise.local.toml` for console e2e.
The console fixtures also save one library widget, issue one mission-scoped service identity
without retaining its token, and leave one synthetic invitation pending.
Configuration approval submits one review for the whole fleet; #1029 makes admitting the
review fixed-query at 1,000 spacecraft.
Console e2e sets `EARENDIL_SEED_APPROVE_CONFIGURATION=0`: the REST seed saves the fleet's
drafts and enables its switches, then `EARENDIL_SEED_COMMAND_FIXTURE=1` activates exactly
EARENDIL-500 through second-person review to prepare the commanding screens. The other 499 drafts stay
unactivated for the director 11-18 specs. Normal `dev/stack up` approves and applies the
configuration for the whole fleet.

Fresh `reset --no-seed` plus `seed-rest` measurements on the Platform worktree
(2026-11-28; totals exclude stack startup and vary with machine load):

| Spacecraft | Sites | Earendil | QA |
| ---: | ---: | ---: | ---: |
| 500 | 10 | 277.23 s | 9.43 s |
| 1,000 | 15 | 560.06 s | 13.17 s |

The 500-spacecraft run preceded concurrent per-spacecraft configuration requests and grouped
reviews. A repeat of the same fleet took 139.75 s for Earendil and 1.81 s for QA.

`mise run earendil-live` imports the shared dashboard documents and playlist through REST. Its
contact setup still uses the fixture and live contact scripts required by the scale harness.

Use `mise exec --` from anywhere under the worktree to load `mise.local.toml`, including when
running `mise run cadence`, `mise run earendil-live`, Mix tasks, and console e2e tests. The
`cadence` and `earendil-live` named nodes use the slot's private cookie and loopback Erlang
distribution interface. The simulator HTTP listener also binds loopback.

The URLs are printed by `dev/stack status`. For the console, open the Phoenix URL followed by
`/console`; Vite is an asset server. `BASE_URL` for Playwright points at that Phoenix URL.
Logs and PID files are under `var/stack/`; QuestDB data is under `var/questdb/`, and the
simulator store under `var/reflect_orbital/`. All are gitignored.

Simulator downlinks use plaintext and the source allowlist by default. A local seed can enroll
an existing provider-managed binding using `Cadence.Dev.Seed.DeliveryTLS.enroll!/5` from
`dev/seed/delivery_tls.exs`, with the mission admin scope and the simulator run ID. Pass the
returned reference as `egress.delivery_credential_ref` when provisioning a downlink profile with
`delivery_auth: "mtls"`. Version the transport to pin that profile before booking. The helper uses
the operator enrollment action and stores the provider key and certificate in the private
`provider/<run id>/` directory under `CADENCE_DEV_DELIVERY_TLS_DIRECTORY`.

The QA personas share a random password within this worktree, loaded from
`E2E_PERSONA_PASSWORD`; the environment admin uses `CADENCE_ADMIN_PASSWORD`. Both are in
`mise.local.toml`. To rotate the personas, replace that local value and run `dev/stack reset`.
Never commit or paste values from `mise.local.toml`.

## Postgres statement statistics

Every stack shares one Homebrew Postgres, with one database per stack (`dev/stack status` prints
`database=cadence_dev_<slug>__<slot>`). To see which SQL a run spends its time on, the server needs
`pg_stat_statements` (counts and time per normalised statement) and `auto_explain` (plans of slow
statements in the server log). Both need `shared_preload_libraries`, so enabling them is one clean
restart of the shared server. Do it once, in a quiet window, because every worktree's stack and test run
loses its connections for a few seconds.

```sh
scripts/db/enable_statement_stats.sh                  # print the plan, change nothing
scripts/db/enable_statement_stats.sh --apply          # ALTER SYSTEM, clean restart, extension, verify
scripts/db/enable_statement_stats.sh --revert --apply # undo it
```

The settings: `shared_preload_libraries = pg_stat_statements, auto_explain`;
`pg_stat_statements.track = top`, `.max` left at 5000 (`STATS_MAX=10000 ... --apply` raises it at the
price of a second restart), `track_utility = off`; `auto_explain.log_min_duration = 200ms` with
`log_analyze` and `log_buffers` off (analyze times every node of every statement, not only the slow
ones, so it is not free; take `EXPLAIN (ANALYZE, BUFFERS)` by hand for the statements that matter).
The extension is created only in database `postgres`; its view lists every database, so no stack
database is touched. The restart is `pg_ctl stop -m fast`, never `brew services stop` (launchd kills a
server with client pools attached uncleanly); launchd then starts it again. `auto_explain` plans land in
the server log, `/opt/homebrew/var/log/postgresql@14.log` (`grep -A30 'duration: .* plan:'`).

Measuring one stack:

```sh
scripts/db/top_statements.sh reset  --db cadence_dev_<slug>__<slot>
# ... run the sweep or suite against that stack ...
scripts/db/top_statements.sh report --db cadence_dev_<slug>__<slot> --out var/qa/statements/<name>
```

`reset` clears only that database's rows. `report` writes `top-statements.txt` and
`top-statements.json` to the directory: the top statements by total time, by calls and by mean time
(`--limit`, default 20; `--min-calls`), each with calls, total, mean and max ms, rows, shared blocks hit
and read, hit percentage and the normalised SQL (`$1` for literals), plus the window (time of the last
reset) and the count of evicted entries (non-zero means `.max` is too small). Everything is filtered to
the one database, so other stacks' traffic never shows. AU1 resets the measuring stack's database before
its sweep, runs the sweep, then reports; the top ten by total time get `EXPLAIN (ANALYZE, BUFFERS)`.

See [console e2e](apogee/qa/e2e.md) for test commands and shared-state rules. For the
simulator's provider workflow, see [Reflect Orbital demo](how-to/run-reflect-orbital-demo.md).
