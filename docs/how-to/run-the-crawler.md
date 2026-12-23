# Run the crawler

The crawler visits every console route once per persona, measures each visit and judges it against
`docs/qa/targets.json`. It is the instrument for slow screens, serial request chains, whole-fleet
reads, layout shift, rendering faults and unexpected errors. It is not part of the routine Playwright
suite. The strategy it belongs to is [QA strategy](../qa/strategy.md); the mechanics of a visit are in
[the e2e guide](../apogee/qa/e2e.md#the-crawler-d2a).

## Before you run

You need a measurement stack that is up, and for any timing a quiet machine.

```sh
dev/stack up --measure --profile=reference     # production console build, every spacecraft active
dev/stack status                               # the Phoenix URL and database
```

For an aged mission restore a snapshot as well: [aged snapshots](aged-snapshots-and-timing-sweeps.md).
The crawler reads `var/stack/measure.json` and applies the aged known entries only when its history is
`aged-<days>d`.

## Run it

From `frontend/apps/console`, under `mise exec --`:

```sh
mise exec -- corepack pnpm test:crawl                          # sweep mode: indicative, 3 workers
CRAWL_MODE=timing mise exec -- corepack pnpm test:crawl        # timing mode: 1 worker, quiet check
CRAWL_VIEWPORT=phone mise exec -- corepack pnpm test:crawl     # 390x844 instead of 1512x1000
CRAWL_ONLY=ops.fleet,ops.now mise exec -- corepack pnpm test:crawl   # visit ids or route-name prefixes
```

`pnpm test:crawl` runs `e2e/crawl/run.sh`: preflight (production build, quiet check), the route table
from the real router, `crawl-prepare` (fills every route parameter over REST and writes
`e2e/.crawl/inventory.json`), the visits, then the merge. A new route is crawled with no edit. A route
parameter with no filler, or an entity the seed lacks, fails prepare and names it.

| Mode | Workers | Cold loads | Use |
| --- | --- | --- | --- |
| `sweep` (default) | 3 | 1 | A correctness pass; timings are indicative. With `CRAWL_WORKERS=1` it is the **graded strict crawl** (below) |
| `timing` | 1 | 3 for the ops class | Numbers you quote. Refuses to start above load1 of 0.25 x cores unless `CRAWL_ALLOW_BUSY=1` (the report then says so) |

**Which run is graded.** A strict crawl judges the max of the loads, and three workers plus a browser
each push the machine's load average up (13 to 47 at the end of the MS3e and MS3f runs), so single
requests show 0.4 to 2.3 s of statement time that is not the product. On this laptop a strict crawl is
graded only with `CRAWL_WORKERS=1` at quiet (DEC-ORCH-30, DEC-ORCH-26). A three-worker strict crawl
is diagnostic: read its offenders through the report's slowest-load column, and count one only if it
reproduces at one worker (`CRAWL_ONLY=<visit ids>` reruns it) or under `EXPLAIN (ANALYZE, BUFFERS)`.
Wait for quiet first: `scripts/qa/measure/quiet_wait.sh <database> <out-file>`.

**The busy preflight.** In `timing` mode the crawl refuses to start above a load average of
0.25 x cores, and lists busy runners (`mix test`, `playwright test` and the like) using CPU. It skips its
own process lineage and shells whose command line merely mentions those words (BUG-MS3e-1), so an
agent's own shell no longer makes the run report `quiet: false`. Do not set `CRAWL_ALLOW_BUSY=1` to
get past a real neighbour; the report says so when you do.

Other variables: `CRAWL_PERSONAS` (comma list of `orgAdmin`, `operator`, `admin`, `anonymous`),
`CRAWL_WARM_LOADS`, `CRAWL_COLD_LOADS`, `CRAWL_COLD_CLASSES`, `CRAWL_CONDITION` (`reference` or
`stress`, default from the spacecraft count), `CRAWL_WORKERS`, `CRAWL_OUT`, `CRAWL_RAW`,
`CRAWL_COMPARE` and `CRAWL_COMPARE_FORCE`.

## Read the result

The report is `var/qa/crawl/crawl-<UTC>-<condition>-<mode>.json` with a readable `.md` beside it
(`CRAWL_OUT` moves it). Raw per-visit files, one per load, go to `~/qa-artifacts/crawl/<id>/`
(`CRAWL_RAW`), outside git. The report ends with a comparison against the newest earlier report of
the same condition and mode. The crawler exits non-zero when any visit is red.

The report's offender table names, for each offender, the **slowest load's request** with its chain
(`queries`, `db_ms`, `queue_ms`, `wall_ms`): the slowest load of any kind, cold or warm, with its own
requests (BUG-R157-1; an older report showed the warm hop's request beside a cold offender). Read
`db_ms` against `wall_ms` to tell statement time from a slow client.

Each visit is judged on these checks:

| Check | Fails when |
| --- | --- |
| `warmReady`, `coldReady`, `boot` | Ready time or boot is over the class target (max of the loads taken) |
| `longTask`, `tbt`, `inp` | Longest long task, total blocking time or lab INP is over target |
| `cls` | Layout shift on a cold load is over 0.1 |
| `serialDepth` | A spacecraft detail visit's requests chain deeper than 1 (warm loads) |
| `fleetReads` | A request reads the whole fleet outside Fleet and Now (`/fleet` without `ids`, `plane`, `limit=1`) |
| `fanout` | One endpoint is read with 5 or more different URLs, or 5 or more distinct spacecraft are named in request URLs |
| `errors`, `rendering`, `loadingText`, `wrote` | Console or page errors, failed requests, `[object Object]` and relatives, a stuck loading word, a write request during the visit |
| `degraded`, `stale`, `neverReady`, `visit` | The screen came up degraded or stale, never became ready, or the visit itself failed |
| `markDrift`, `unexpectedGate` | The ready mark drifted from the probe, or the persona saw a gate the gating table (`GATES`) does not predict, or missed one it does |

When a route is correctly gated for a persona, change `GATES` in `e2e/crawl/personas.ts`, not the visit.

## Confirm an offender

One slow load is noise until it repeats. Re-run only a report's offenders with 20 warm and 20 cold
loads:

```sh
sh e2e/crawl/run.sh --confirm var/qa/crawl/crawl-<UTC>-<condition>-<mode>.json
```

It writes `confirm-<UTC>-<condition>-<mode>.json`. An offender is `confirmed` when the p95 of its 20
loads is over the limit, `not-confirmed` otherwise (noise, not a finding).

## Grade at the median

A strict crawl judges the max of the loads, so one slow load on a loaded server fails a visit. On the
aged mission grade the median of the warm and the cold loads instead:

```sh
python3 scripts/qa/measure/median_grade.py var/qa/crawl/crawl-<UTC>-aged-timing.json \
  --condition reference --raw ~/qa-artifacts/crawl/<id> --out var/qa/crawl/median.md
```

(from the repo root; `--sweep` takes a timed sweep's `summary.json` to tell a slow read from a read
that waited). For each visit over at the median it names the slowest request.

## Known findings

`e2e/crawl/known-findings.ts` (`CRAWL_KNOWN`) holds what fails today because of a
finding in [the audit](../qa/AUDIT.md). An entry is `{finding, visit, persona, class, check}` plus a
`ceiling` (numeric checks) or a `match` (list checks), and optionally `viewport: "phone"`,
`history: "aged"` and `intermittent`. The rules:

- **Strict.** A numeric entry holds while the value is at or under its `ceiling` and fails above it.
  When the check passes again the entry is `stale` and the visit fails until you remove it. A list
  check covers only the messages its `match` covers. `intermittent` entries (a race) are never stale.
- **An entry for a visit not in the inventory fails prepare.**
- **Never add an entry without a finding** in the audit, and never skip a visit.

**Add an entry** (a new failure you have recorded as a finding):

1. Record the finding in the audit and note the worst value over several loads.
2. Add the entry to `CRAWL_KNOWN` with `ceiling` = the worst value plus 25%.
3. Run the unit tests, then the crawl for that visit:

```sh
cd frontend/apps/console
../../node_modules/.bin/vp test --run e2e/crawl/known-findings.test.ts
CRAWL_ONLY=<visit id> mise exec -- corepack pnpm test:crawl
```

**Retire an entry** (the fix landed): remove it. The crawl reports `stale` for it as soon as the check
passes, which is your signal; remove the entry in the same change as the fix.

`CRAWL_KNOWN` is empty today. QA-MS3f01 (an intermittent `/command-groups` statement spike on the aged
phone `ops.commands` visit) is open and has no entry yet; until one is registered or the finding is
fixed, a strict aged phone crawl can fail on that visit.
