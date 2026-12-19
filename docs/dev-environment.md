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
EARENDIL-500 through second-person review for commanding screens. It books one future
confirmed uplink pass, then creates a pending command group and a second-admin GO-approved
armed group through `/api/v1`. The other 499 drafts stay unactivated for the director
11-18 specs. Normal `dev/stack up` approves and applies the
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

See [console e2e](apogee/qa/e2e.md) for test commands and shared-state rules. For the
simulator's provider workflow, see [Reflect Orbital demo](how-to/run-reflect-orbital-demo.md).
