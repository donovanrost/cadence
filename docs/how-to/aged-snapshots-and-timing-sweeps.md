# Aged snapshots and timing sweeps

A fresh seed has 500 spacecraft and almost no history, so most data screens look fast on it. The
**aged mission** is the same fleet with 30 days of contacts, commands, alarms, events and
observations. This guide builds one, restores it, and takes the timing sweep that grades endpoints on
it. The strategy is [QA strategy](../qa/strategy.md#how-to-measure-on-a-laptop); the stack itself is
[the dev environment](../dev-environment.md#the-aged-mission-30-days-of-history).

## Build and restore

Run from the repo root of a worktree with its own stack. Building takes about 10 minutes; restoring
takes about 20 seconds. The build refuses to start with less than 30 GiB free on the data volume.

```sh
dev/stack up --measure --aged            # restore today's snapshot if there is one, else seed, build, snapshot
dev/stack up --measure --aged=30         # the same, with the number of days named
```

Or step by step on a stack that is already up with the reference profile:

```sh
dev/stack up --measure --profile=reference      # every spacecraft active (history needs it)
dev/stack aged build [--days D]                 # age the seed, write the history, check invariants
dev/stack aged snapshot                         # Postgres template database + APFS clone of var/questdb
dev/stack aged status                           # key, anchor, row counts, whether the recipe still matches
dev/stack aged drop                             # remove every snapshot and its template database
```

To use an existing snapshot in another worktree (same Postgres cluster), bring up an empty stack and
restore it by path:

```sh
dev/stack up --measure --profile=reference --no-seed
dev/stack aged restore --from <worktree>/var/aged/<spacecraft>-<days>-<digest>
```

`restore` replaces the slot's database and QuestDB data, rewrites `E2E_ORG_ID` and `E2E_MISSION_ID`,
checks the row counts against the manifest, sets the `qa-*` persona passwords from this slot, and writes
`history: aged-<days>d` into `var/stack/measure.json`. The crawler reads that marker to apply the
aged known entries. Then `restore` warms the stack (see `aged_warm` below).

**Where a snapshot lives.** The snapshot directory is under the building worktree's `var/aged/`; its
Postgres template database (`cadence_aged_*`) is on the shared server. Removing that worktree removes the
directory and leaves the template orphaned (BUG-ORCH-7: two worktrees' snapshots were lost this way), so
before removing a worktree look in its `var/aged/` and move or keep any snapshot still wanted. `--from
<dir>` restores from any directory that holds a `manifest.json`; the QuestDB copy is made with `cp -c`
(an APFS clone) and the source is never written. Without `--from`, `restore` takes the newest snapshot
in this worktree's `var/aged/`.

**`aged_warm`.** A restored database has cold shared buffers, and the first visit of each route cost
1 to 2 s of statements (QA-MS3d01: the same plans take 100 ms warm). `dev/stack` therefore runs
`aged_warm` after `aged restore` and after `up --measure --aged`: one warm-up and one measured request
of every route in `scripts/qa/measure/routes.ms3b.txt`, printing `warmed 172 routes (10 s)`.
`AGED_WARM=0` skips it. It is in `dev/stack` and not in `dev/aged/aged.sh` on purpose: the snapshot key
is a digest of the recipe (`dev/aged/profile.json`, `*.exs`, `*.sql`, `*.sh`, `packages/cadence_history/lib`
and the baselines), so editing a file under `dev/aged/` orphans every snapshot.

**A snapshot is valid for one UTC day.** Windows such as "the last 24 hours" are relative to the
moment of the build. `restore` warns when the day has changed; a timed run on a later day rebuilds
first. The directory name carries a digest of the profile, the recipe and the schema baselines, so a
change to any of them makes a new key.

**Disk.** The Postgres database is about 1.1 GB (the template copy is another 1.1 GB). QuestDB is about
4 GB after a restore and 5.5 GB at the end of a build. The snapshot's QuestDB copy is an APFS clone,
which costs space only where the two diverge. Keep 30 GiB free to build.

## What the history holds

The recipe is `packages/cadence_history` (pure: no repo, no processes), its rates are in
`dev/aged/profile.json`, and `dev/aged/` loads it (`build.exs`, `postgres_stage.exs`,
`observation_stage.exs`) and checks it (`invariants.sql`, `invariants_questdb.py`, `smoke.exs`,
`verify_counts.py`). What it is, and what it is not, matters when you read a number from it:

- About 5.1 million observations, 0.2% of a production rate. The frame and byte counters and the
  per-pass observation counts carry production-rate numbers; they do not reconcile with the stores, and
  an observation's `evidence_id` resolves to nothing.
- Timestamps inside the seed's own JSON documents stay at the seed's moment (today), so the seed's
  events sit inside the last 24 hours of an otherwise 30-day-old mission.
- Ports and endpoints stored in seeded rows (transports, delivery) belong to the slot that built the
  snapshot. Read-only screens do not care; anything that dials a provider does.
- Hand-built shapes: the document wrappers (`{"value": ...}`, `{"items": ...}`), lifecycle vocabularies
  and decoders were read from the product's code and exercised by its own reads, not captured from a
  live flow. Re-check the vocabularies when the schema changes: scheduled contact (`completed`,
  `expired`), reservation (`completed`, `failed`, `closed`, `ended`), request, queue, attempt and
  verifier states, alarm episode (`ground_limit`, `active` or `cleared`, `caution` or `critical`) and
  operational event kinds. `packages/cadence_history/test/schema_drift_test.exs` fails when a column the
  recipe writes disappears.
- The builder writes decision and approval tables by `COPY`, which the dev-seed guard forbids; three
  strict known entries in the guard's test cover it (QA-MS201, open).

## Take a timing sweep

Run it on a quiet machine, with Faro off (a measurement stack has it off). The sweep signs in once,
resolves every path parameter from live data, discards 3 warm-ups per route and measures 30, reading
the server's own `wall_ms` from the `x-cadence-db` header.

1. **Wait for quiet, and be alone.** Nothing else of yours or another agent's builds, tests or runs a
   stack while a checkpoint is timed (DEC-ORCH-26: a neighbour's test database and autovacuum on the
   shared Postgres made single requests slow). Load1 below 4 and no other active backend on the
   stack's database, held 2 minutes, bounded at 45 minutes (exit 1 if the bound is reached):

```sh
scripts/qa/measure/quiet_wait.sh cadence_dev_<slug>__<slot> /tmp/quiet.txt
```

2. **Three sweeps**, run from the repo root under the stack's environment. The label names the
   condition; the routes file is the route list (`routes.ms3b.txt` is every GET route of the current
   tree, 171 graded on the aged mission; `routes.stress.txt` and `routes.queue.txt` are short lists; the
   `ms2` and `ms3` files are earlier lists); the profile picks the targets (`reference` or `stress`); a
   fourth word `admin` signs in as the environment administrator, otherwise `qa-org-admin`:

```sh
env -u OTEL_EXPORTER_OTLP_ENDPOINT mise exec -- \
  scripts/qa/measure/run_sweeps.sh aged500 scripts/qa/measure/routes.ms3b.txt reference admin
```

   That writes `aged500-s1`, `-s2`, `-s3` and `load.txt` (the load before and after each sweep) under
   `$QA_ARTIFACTS` (default `~/qa-artifacts/measure`). A route whose warm-up median is over 1 s takes
   10 measured requests per sweep instead of 30, so 30 pooled. One sweep alone is
   `python3 scripts/qa/measure/time_sweep.py --label <name> [--only SUBSTR]`.

3. **Pool** the three sweeps: 90 samples per route, p95 of `wall_ms`, against the targets:

```sh
python3 scripts/qa/measure/pool.py --dirs aged500-s1 aged500-s2 aged500-s3 --out var/qa/aged500-pooled.md
python3 scripts/qa/measure/pool.py --dirs aged500-s1 aged500-s2 aged500-s3 --before EARLIER.md --out var/qa/aged500-pooled.md
```

   (`--before` takes an earlier pooled table to show the change.) Each row says pass or FAIL against
   the route's class target and gives queries and rows of the last request.

4. **Attribute** a route that fails: [find slow SQL](find-slow-sql-with-statement-stats.md).

Take the same sweep on the fresh reference seed and on a 1,000-spacecraft stack
(`EARENDIL_SPACECRAFT_COUNT=1000 dev/stack up --measure --profile=reference`, profile `stress`) to see
whether a miss is about history or about the fleet. Screens are graded by the crawler on the same
mission: [run the crawler](run-the-crawler.md), `CRAWL_MODE=timing`, then `median_grade.py`.

Record the conditions with every number: the commit, the snapshot key, `uptime` before and after, and
the `quiet_wait.sh` output. Keep raw files out of git.
