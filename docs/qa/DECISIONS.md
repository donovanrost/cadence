# Decisions

> **Archive.** This is the register of the QA DAG (2026-12-16 to 12-22). Paths that begin `qa/` in it
> (node reports `qa/nodes/<id>.md`, `qa/measurements/`, `qa/scripts/`, the DAG, AGENT_GUIDE and the bug
> register) name the DAG's working folder, which was removed from the tree. Read them from git history:
> the local tag `qa-dag-archive-2` (commit `67020524a` on `qa/integration`) is the last tree with them
> all (`git show qa-dag-archive-2:qa/<path>`); `qa-dag-archive` (`26d068581`) has the first half's.
> Without the tags, `git log --diff-filter=D --format=%H -1 -- qa/DAG.md` names the removing commit and
> `git show <it>^:qa/<path>` reads the file. The lasting rules are in
> [strategy.md](strategy.md), including how a finding and a decision are recorded.

Decisions made while executing the QA DAG. A decision is `DEC-<node>-<n>` (`DEC-ORCH-n` for the
orchestrator's, `DEC-T5-n` for the triage rulings); format and the rest of the rules are in
[the strategy](strategy.md).

## DEC-ORCH-1: scope and environment (user, 2026-12-16)
- Context: the QA strategy discussion on 2026-12-16.
- Choice: base on local `develop` 01e3cf5fc; LGTM with Mimir, GreptimeDB removed; Grafana Faro for
  the console, off in production; audit first, user-reviewed triage, then repair nodes; no CI and no
  push, everything measured on this machine with the orchestrator as its only user.
- Consequence: measurements are laptop numbers taken under the measurement protocol; they are
  comparable with each other inside this DAG, not with the hosted scale workflow's numbers.

## DEC-ORCH-2: performance is the target, query count a diagnostic (user, 2026-12-16)
- Context: the existing request-cost tests pin query ceilings. The user: the query budget "was a
  hack to ratchet down the 15,000 query issue... Performance is really the thing we want."
- Choice: checks enforce scaling (cost independent of fleet size) and time against P1's targets. Query
  count and DB time are diagnostics on spans and in failure messages. No default query cap.
- Consequence: P3 replaces the three ceiling tests with scaling tests for the same endpoints.

## DEC-ORCH-3: tests must be fast (user, 2026-12-16)
- Context: "as we go and develop the browser tests, we must ensure that the tests themselves are
  performant -- no one runs slow tests."
- Choice: test-performance rules bind every node (AGENT_GUIDE.md); T1 sets budgets from E1's timings
  and T2 enforces them with a reporter and bans; the crawler has its own time budget; Faro is off in
  the e2e suite except one smoke test.
- Consequence: a node that adds a slow test is not done.

## DEC-ORCH-4: known findings are strict and keyed
- Context: instruments must land green while the product still fails them, without hiding anything.
- Choice: one mechanism per instrument, keyed by `QA-<n>`, strict (an entry that starts passing
  fails), shrink-only. Never a blanket skip.
- Consequence: the list of entries is the remaining burn-down, readable from the code.

## DEC-L1-1: orchestrator rulings on the L1 design (2026-12-16)
- Context: `qa/nodes/L1-design.md` section 16.
- Choice:
  1. Retention: Mimir 7 d, Loki 7 d, **Tempo 7 d** (not 3): findings cite trace ids that must still
     resolve at TRIAGE and during R nodes.
  2. `dev/stack` exports OTLP only when `127.0.0.1:4318` answers at `up` (option a); the shared LGTM
     services are started by `docker compose`, not by `dev/stack` (documented).
  3. `faro.receiver` with `cors_allowed_origins = ["*"]`, published on `127.0.0.1` only, rate limited.
  4. Source maps: F1 decides; default is the SDK rewriting frame URLs to one virtual origin.
  5. Experimental Mimir OTLP flags accepted on the pinned image; L2 verifies them and keeps the Alloy
     `transform` fallback ready.
  6. Renames `otel_collector`→`alloy`, `greptimedb`→`mimir` in benchmark overlays, manifests and
     `laptop_compose_profile_test.exs`; `dev/chaos/lab.py` edited too.
  7. **Alloy v1.22.1** (v1.23.0 was two days old).
  8. Stale chaos-lab metric name → BUGS.md (dev tooling). A panel empty because the product emits
     nothing → AUDIT.md; a panel that is wrong → fixed in L2.
- Consequence: L2 implements the design with these rulings.

## DEC-P1-1: performance targets approved (user, 2026-12-16)
- Context: `qa/nodes/P1-design.md`, its 12 open questions, and the orchestrator's recommendations.
- Choice (user approved the targets with the orchestrator's recommendations, and asked for a history
  backfill node):
  1. The numbers in P1 sections 3–5, as written, are the targets. They live in `qa/targets.json`, the
     single source every consumer reads.
  2. Stress: 1,000 spacecraft, real on the server (the seed's maximum). 2,000 only through the browser-side
     scale fixtures, labelled "client at 2,000, server at 500". A real 2,000-spacecraft fleet is a product
     question (SCID range), not QA's.
  3. Ready includes the first live frame. `screen-rest` is recorded beside it as a diagnostic.
  4. **New node H1: an aged mission** (about 30 days of history) for the data-class audit, and history
     length as a scaling quantity. AU3b's QA-2201 (command counts read all command history) is the case:
     its cost grows with mission age, not fleet size.
  5. No job-duration targets in this DAG.
  Orchestrator rulings on the minor questions: warm gates and cold is recorded; no opt-out from the
  ready count in v1; Faro off for timed runs plus one Faro-on run; payload size recorded, not budgeted;
  scripted INP in the crawler, cross-checked against Faro's field INP; long-running write exceptions
  listed by AU1, each approved by the user by name.
  **Amendment:** the scaling tests must be fast. Each area's scaling module builds its two fleets (and
  histories) once and runs all its endpoints against them; the whole scaling suite stays under 60 s
  (`scaling.suite_budget_s`).
- Consequence: P2 extends `RequestCost` (rows, joins, first snapshot, span attributes, repeats); P3
  implements the scaling rule with history as a quantity; F1 implements the ready mark; D1 reads
  `qa/targets.json`; AU1 and AU2 run against the reference and stress conditions on K1's measurement mode
  and H1's aged mission.

## DEC-T1-1: browser-test performance design approved (orchestrator, 2026-12-16)
- Context: `qa/nodes/T1-design.md` section 11; DEC-ORCH-3 ("no one runs slow tests").
- Choice:
  1. Budgets per test (fail / warn): journey 5 s / 3 s, a11y 8 s / 5 s, scale 10 s / 6 s (today's
     offenders allowlisted until fixed), setup 5 s / 1 s, mutate 20 s / 10 s. Project wall budgets as in
     the design (routine run 3 min, full run 5 min). Hard timeouts: 30 s per test, 5 s expect, 15 s for
     the "Loading…" wait, `maxFailures: 10`.
  2. Workers: 4 by default on this machine, 2 when the 1-minute load is above 0.75 × CPUs;
     `workers: 1` on `desktop-serial` and `scale`; `scale` runs alone with its own script.
  3. a11y routine run: the diagonal pair (`a11y-desktop-admin` + `a11y-phone-member`); all four at
     milestones and when a change touches a11y specs, the shell or `@cadence/apogee-ui` (detected from
     the diff, not remembered).
  4. Scale routine run: 1,000 only; 500 and 1,000 for full and measurement runs; a fresh browser
     context per load so the statistic is honest; traces and screenshots off for `scale`.
  5. The skip guard (design 6.5) is T2's; E2 fixes the phone dashboards skip itself.
  6. AGENT_GUIDE's test-performance numbers updated by the orchestrator; `qa/targets.json`
     `test_performance` carries the budgets.
  7. Crawler budgets (2.5 min target, 4 min fail at 4 workers; 10 min fail for a timing-grade run at
     1 worker) are D1's starting point.
  8. T2 gets one ■ quiet-machine window at its end for the worker sweep and three repeated full runs.
- Consequence: T2 implements the fixture, reporter, allowlist, six ast-grep rules and docs; its first
  step is the timed bisect of the scale project's ~10.8 s per load.

## DEC-B1-1: stringification rules run as oxlint type-aware rules under `vp lint`
- Context: B1 needs `restrict-template-expressions`, `no-base-to-string`, `restrict-plus-operands` over `frontend/apps` and `frontend/packages`.
- Choice: oxlint 1.77 with oxlint-tsgolint 7.0 already runs `vp lint` type-aware (`options.typeAware: true` in `frontend/vite.config.ts`) and supports all three as `typescript/<rule>`. They are enabled there, strict: `allowAny`, `allowBoolean`, `allowNullish`, `allowRegExp` false; numbers allowed (and number+string for `+`), so `NaN` is B2's job. `tools/**` (Node scripts) is switched off by an override.
- Rejected: a separate eslint + typescript-eslint pass (second parser, second type-check program, new dependencies, no gain); an ast-grep rule (no types).
- Consequence: no new tooling. `vp lint` time measured unchanged (1.73 s before, 1.75 s after, median of 3). Known findings use `// oxlint-disable-next-line typescript/<rule> -- QA-n`; `reportUnusedDisableDirectives: "error"` makes them strict.

## DEC-F1-1: Faro design approved with rulings (orchestrator, 2026-12-16)
- Context: `qa/nodes/F1-design.md` section 16.
- Choice:
  1. F2 splits: **F2a** the screen-ready mark (deps F1), **F2b** Faro (deps F2a, L2). D2 depends on
     both (trace ids); E2 and T2 use F2a's `waitForScreen` when it has landed, else T2's in-flight
     counter.
  2. `@grafana/faro-web-sdk` and `-web-tracing` 2.16.0.
  3. Source maps option (a): `beforeSend` rewrites `/console/assets/` frames to one virtual origin;
     hidden maps built only with `CADENCE_CONSOLE_SOURCEMAP=1`, moved out of `priv/static`.
  4. Review mode: Faro off unless `CADENCE_DEV_FARO=1`; no `/faro` proxy.
  5. The ready mark ships in every build (DOM attributes and `performance` marks; nothing leaves the
     browser).
  6. Faro's `ErrorsInstrumentation` omitted; B2's handlers are the single error path **and must cover
     the window `error` event** as well as Vue's `errorHandler` and `unhandledrejection`.
  7. Opaque ids (UUIDs) may appear in `/api/v1` span URLs; names and slugs never.
  8. `window.__CADENCE_FARO__` may only turn Faro **off**; it can never load Faro on a page that is not
     configured for it.
  9. **Rejected:** boot does not wait for Faro. The browser span of the first `/session` fetch is lost;
     its server span remains.
  10. F3's screen-ready panels query Loki (LogQL); Mimir for span metrics and `faro_receiver_*`.
- Consequence: DAG rows 13 (F2a) and 31 (F2b); B2 adds the window `error` listener and owns
  `src/observability/errors.ts`.

## DEC-H1-1: aged-mission design, orchestrator rulings (2026-12-16; user decisions pending)
- Context: `qa/nodes/H1-design.md` (on `qa/H1`) section 14.
- Choice:
  - D-1: the shared history recipe is a pure package `packages/cadence_history` (no Repo, processes or
    schemas), a dependency of `cadence_web` tests and dev tooling only (`only: [:dev, :test]`); the
    COPY/ILP writers live in `dev/aged/`, the ExUnit inserts in test support.
  - D-3: K1's measurement mode takes seed variables from the caller (CI's values as default), with a
    reference profile in which every spacecraft is active (sent to K1 while it runs).
  - D-6: raw ingress evidence and archives are excluded from the aged mission; AU1 and AU2 reports state
    the telemetry density limits wherever a number depends on them.
  - D-7: no faked-clock spike; the synthesis approach does not need one.
  - Pending the user: D-2 (decimated telemetry, disk budget, 1,000-spacecraft aged build), D-4 (the
    non-REST paths), D-5 (the assumed rates in `dev/aged/profile.json`).

## DEC-ORCH-8: QA-1901 is repaired before the timed audits (orchestrator, 2026-12-17)
- Context: AU1 phase A found QA-1901: every read that needs the active binding set re-hashes all 5,000
  rules (`BindingSet.content_sha256`, about 2.1 s of a 3.0 s fetch). It puts 3 to 5 s on at least eight
  read endpoints and every spacecraft tab, so a timed sweep would measure this one cause and hide the rest.
- Choice: an exception to "audit first, then burn down", like R1: node R2 (34) fixes QA-1901 now, while
  H1 builds. AU1 phase B and AU2 run on the tree with R2 merged. The "before" numbers are AU1's smoke
  numbers (QA-1901, QA-2101, QA-2301 evidence), kept as the record.
- Consequence: TRIAGE still owns every other repair.

## DEC-ORCH-9: H1 accepted as PARTIAL; tier 2 is node H1b (orchestrator, 2026-12-17)
- Context: H1's report and DEC-H1-3. Built: contacts, commands, alarms, events, Timeline inputs, 5.1 M
  observations; restore 11 s. Not built: DEC-H1-3 item 7.
- Choice:
  - DEC-H1-3 items 1 to 6 accepted (hash pass model, schema-derived row shapes with the product's
    readers as the check, terminal contact states, product vocabularies, past-fact seed shift, rebuild
    per UTC day instead of re-anchoring).
  - H1's out-of-scope edits stay: `dev/aged` excluded from `check_dev_scripts.exs`, P3's
    `ScalingRecipe` moved into `packages/cadence_history`, and the `cadence_history` test step in
    `ci.yml` (inert while CI is set aside; DEC-ORCH-6 lists it for when CI returns).
  - Node H1b (35) builds tier 2 where a read grows with time and a finding waits on it: contact
    planning history (QA-2218 to QA-2222), reservation changes and approvals (QA-2214 to QA-2216),
    configuration change-set and activation history (QA-2106, QA-2107), command-group events and
    approvals, the provider event inbox and evidence. Latest values, limit states and summaries stay
    live-filled; raw ingress evidence stays excluded (D-6).
  - AU1 phase B waits for R2 and H1b and measures once. QA-3001 is very likely QA-1301 (the same
    Timeline decode failure on `refs.subject`); TRIAGE merges them.

## DEC-ORCH-10: the aged snapshot for the audits, and the quiet windows (orchestrator, 2026-12-17)
- Context: H1b's report (PARTIAL: planning repairs not built).
- Choice:
  - Planning repairs are not built: plans, runs, searches and approvals over 30 days already exercise the
    findings that wait on planning history (QA-2218 to QA-2222); a repair plan per window adds rows of
    the same shape. Recorded as a gap; MS2 may add it if a repair finding needs it.
  - AU1 and AU2 use snapshot `500-30-99f96b7606e6` only, restored with `--from` (valid for UTC day
    2026-12-17). H1's `500-30-624227a9b208` carries command-group shapes the console cannot decode.
  - Quiet windows run one at a time, nothing else of ours running: AU1 phase B first, then AU2 phase B.
    Each node's stack bring-up and restore may overlap the other's analysis; the timed runs do not.
  - QA-3501 (first `/events` after boot, `binary_to_existing_atom`) and QA-3002 sit next to QA-1301 and
    QA-3001; TRIAGE groups them.

## DEC-TRIAGE-1: the open questions of TRIAGE, decided under DEC-ORCH-7 (orchestrator, 2026-12-17)
- Context: `qa/TRIAGE.md` section 9. The user reads the register; these stand unless the user overrides.
- Choice:
  1. R36: dashboard configuration changes stay in the Timeline as "Dashboard configuration changed:
     <label>", with no link when the dashboard id is unknown; the server never writes `subject.id = nil`
     into a typed ref (the event either carries a real subject or none).
  2. R49: measure first. The projection is built only if `/action-queue` misses 250 ms p95 on the aged
     mission (500) or 400 ms at the 1,000 stress size after the source nodes and Checkpoint A. There is no
     1,000-spacecraft aged build (DEC-H1-2), so "1,000 aged" in the draft reads as those two conditions.
     The design is still written in wave 1.
  3. R50: approved. `GET /fleet` becomes an aggregate plus a bounded, worst-first page that honours
     `limit`; names and SCIDs come from a lookup by id or SCID and a search read. The console is the only
     client of `/api/v1` (DECISIONS #116), so the contract changes in one node with its decoders.
  4. R46: a history window over the store's raw cap is never shown as complete. The server answers with
     a bucketed aggregate (QuestDB `SAMPLE BY`, min/max/last per bucket) when the raw series would exceed
     the cap, and says so in the payload; the chart labels the resolution. R46 becomes ◆ (short design)
     for this part.
  5. R46: dashboard scope past 1,000 spacecraft: a search-based picker with a point lookup, no cap.
  6. The 12 below-the-line findings stay open in this DAG; MS2 re-measures them on the aged mission and at
     1,000.
- Consequence: waves start after AU2's timed runs; AU2's aged results fill TRIAGE section 8 before the
  first R node is cut.

## DEC-H1-2: aged mission, the decisions left to the user, taken under DEC-ORCH-7 (orchestrator, 2026-12-16)
- Context: `qa/nodes/H1-design.md` section 14, D-2, D-4, D-5; DEC-H1-1 took the rest.
- Choice:
  - D-2: the tiered, decimated telemetry (0.22% of full rate, limits in section 12) with a QuestDB budget
    of 20 GB, built at **500 spacecraft only**. No 1,000-spacecraft aged build: the stress size stays a
    fresh-history measurement (64 GiB free on the data volume at 20:43; a 30 GB stress build would leave
    too little for the stack, snapshots and the other worktrees). The build aborts if free space would
    fall below 25 GiB.
  - D-4: confirmed: Postgres `COPY` for contacts, plans, commands, config history, alarms and event
    sources; QuestDB ILP for observations; the product's own rebuild for `mission_events`; read-only
    SQL for ids. Every row is shaped by a REST-produced exemplar and checked by `invariants.sql`.
  - D-5: the provisional rates in `dev/aged/profile.json` are accepted as written. They decide which
    attention items exist, not the cost model of a read; AU1 and AU2 name the profile's hash in every
    aged-history number, and changing a rate means a rebuild, not a code change.
- Consequence: H1 builds now (no further design review); AU1/AU2 measure data-class screens on it.

## DEC-D1-1: crawler design approved (orchestrator, 2026-12-16)
- Context: `qa/nodes/D1-design.md` section 13.
- Choice:
  1. D2 splits: **D2a** inventory, parameter fill, personas, seed fixtures (deps D1, K1); **D2b** visit,
     measure, judge, report, compare (deps D2a, F2a, F2b, B2, T2).
  2. Cold is graded on 1 load in routine crawls (warm on the max of 3); offenders get the 20-load
     confirmation; AU2's timing-grade run sets `CRAWL_COLD_LOADS=3` for the ops class.
  3. Operator persona at n = 1 warm hop, escalating to 3 above 70% of its limit.
  4. Class readings accepted: the Investigate `telemetry`, `history` and `points` tabs are data class;
     `setup.spacecraft.new` (takeover) takes ops targets.
  5. The client-only 2,000 condition is informational (`graded: false`).
  6. Crawl per-visit fail budget 20 s (class `crawl` in T2's `budget.ts`).
  7. D2a may add a playlist, a dashboard share and a snapshot to `dev/seed/console_coverage.exs`, through
     REST.
  8. Phone pass (`CRAWL_VIEWPORT=phone`, orgAdmin) at AU2 only.
  9. Contracts: F2a exposes the pending components when not ready; B2 exports `renderingSweep(page)`;
     K1 writes `var/stack/measure.json` (spacecraft count, start time, seed profile, history provenance),
     which H1 extends.
## DEC-P2-1: span attribute names for request and channel cost (P2)
- Context: `RequestCost` now puts its measures on the current span so Tempo and the span metrics see them. F3 builds dashboards on these names.
- Choice: on the request's server span (Phoenix/Bandit), set when the response headers are sent, and on a `cadence.channel.join` or `cadence.channel.snapshot` span for each channel step:
  - `cadence.db.queries` (int): repo queries, Tasks included through `$callers`.
  - `cadence.db.ms` (float): query plus decode time, milliseconds.
  - `cadence.db.rows` (int): sum of `result.num_rows`; results without a count add 0.
  - `cadence.db.repeated` (int): executions of statements that ran more than k times (DEC-P2-2); 0 when none.
  - Channel spans only: `cadence.channel.event` (`join` or `snapshot`) and `cadence.channel.name` (fixed word: `mission`, `dashboard`, `spacecraft`, `command_group`, `fleet`, `view`, `points`, `group`). Topics (ids) are never attributes.
  - Channel steps also emit `[:cadence, :channel, :cost]` telemetry (measurements queries, db_ms, queue_ms, wall_ms, rows, repeated; metadata event, name, statements).
- Scope: the measuring is on only where `config :cadence_web, :request_cost` is set (dev and test), exactly as before; production requests are untouched. The dev header becomes `queries=..; db_ms=..; queue_ms=..; wall_ms=..; rows=..; repeated=..`.
- Consequence: F3 may use these names; changing one is a decision.

## DEC-P2-2: the repeat threshold k = 3 (P2)
- Context: a statement repeated within one request is the N+1 signal.
- Choice: a statement is repeated when it runs more than 3 times in one request or channel step (4 or more). Healthy requests run the same statement two or three times (scope lookup, re-checked authorization, read before and after a write); an N+1 repeats once per row, so it crosses 3 at four rows, well under the 2-vs-20 spacecraft sizes P3 compares. Statements are keyed by their text with whitespace collapsed and `$1, $2, $3` runs collapsed to `$*`; parameters are never part of the key. Transaction control (begin, commit, rollback, savepoints) is not counted as a statement. A request keeps at most 128 distinct statements (the rest count in `statements_dropped`); `RequestCost.measure_block/1` keeps all of them.
- Consequence: `repeated` is a diagnostic. Nothing fails on it.

## DEC-P3-1: `:page` scaling rule as built (orchestrator, 2026-12-16)
- Context: P1 section 5 says a page's rows are `<= limit`; P3 found a request's rows include its fixed
  reads (session, scope, lookups), so the literal rule fails every page.
- Choice: `:page` requires statements equal, rows growth `<= 8` between N1 and N2 with `limit < N2`, and
  page 2 running the same statements as page 1. Equivalent in intent (the page is bounded by its limit,
  not by N).
- Consequence: AU1 uses `:page` for list endpoints called with a small explicit limit.
## DEC-L2-1: one fixed compose project name for the shared stack (L2)
- Context: compose derives the project name from the directory, so starting the stack from `qa-l2` would create a `qa-l2` project, a second set of containers fighting for the same host ports.
- Options: keep the file's existing `name: cadence`; set `name: cadence-observability`; per-worktree `-p`.
- Choice: top-level `name: cadence-observability` in `docker-compose.yml`. `cadence` was already fixed but says nothing about what runs under it, and the file's QuestDB services are not part of the shared stack (`dev/stack` runs its own per-slot QuestDB with `docker run`). The stack's services are started by name (`docker compose up -d mimir alloy tempo loki grafana`), so the QuestDB services in the file are never started with it. Any worktree addresses the same containers. Benchmark overlays must run as their own project (`-p ...`), documented in `docs/how-to/local-observability-stack.md`.
- Consequence: config files are bind-mounted from the directory that started the stack, so start it from a long-lived checkout; removing that worktree breaks the next restart (not the data).

## DEC-L2-2: shared stack data lives in named Docker volumes (L2)
- Context: the old services bind-mounted `./var/<svc>` relative to the worktree; a shared stack's data would live in, and vanish with, whichever worktree started it.
- Options: named Docker volumes; a fixed host directory such as `~/.cache/cadence/observability/`.
- Choice: explicitly named volumes `cadence-obs-mimir`, `-tempo`, `-loki`, `-alloy`, `-grafana` (names fixed so they do not depend on the project name). Reasons: independent of every worktree; initialised with the image's own directory ownership (Tempo and Loki run as uid 10001, Grafana as 472, Mimir as root), where a host bind directory would need chown; faster than macOS bind mounts under OrbStack/Docker Desktop. Cost: the files are not browsable from the host (use `docker run --rm -v cadence-obs-mimir:/d alpine ls /d`), and `docker compose down -v` or `docker volume rm` wipes them (documented as the clean-slate command).
- Consequence: `./var/tempo`, `./var/loki`, `./var/grafana` and `./var/greptimedb` of older checkouts are dead data and can be deleted. The Faro source maps stay a read-only bind of `./var/faro-sourcemaps` (input, written by F1's build, not state).

## DEC-L2-3: Mimir needs `otel_metric_suffixes_enabled` beside the translation strategy (L2)
- Context: L1 set only `otel_translation_strategy: UnderscoreEscapingWithSuffixes`; Mimir 3.2.7 refuses to start ("not allowed unless metric suffixes are enabled").
- Choice: `otel_metric_suffixes_enabled: true` as well. Verified on the pinned image; no Alloy `transform` fallback is needed.

## DEC-L2-4: Mimir paths that must sit under /data, and two dashboard queries fixed (L2)
- Context: the ingress benchmark overlays run Mimir and Alloy with a read-only root and tmpfs data.
- Choice: `mimir.yaml` sets `activity_tracker.filepath: /data/metrics-activity.log` and `ruler.rule_path: /data/ruler` (the defaults write to `./` and fail on a read-only root); Alloy's overlay uses `--storage.path=/tmp/alloy`. Both booted read-only (Mimir 65 MiB, Alloy 19 MiB RSS against 512 MiB and 128 MiB limits), so the overlay keeps Alloy at 128 MiB and the simulator test's byte totals do not move.
- Choice: the "HTTP error ratio" panel and the "Cadence HTTP error ratio is high" alert returned no data (the alert sat in NoData) whenever no request had failed, because the numerator had no series. Both now use `(... or vector(0)) / clamp_min(... or vector(0), 1)`; a healthy service reads 0, an idle one reads 0. Only these two expressions changed (rule: a wrong panel is fixed in L2).

## DEC-ORCH-5: raw run data stays out of develop's history (orchestrator, 2026-12-16; user confirms at landing)
- Context: E1, E2 and B2 committed raw Playwright output (about 2 MB, 2 MB and 3.6 MB under
  `qa/scripts/`). It would stay in git history forever.
- Choice: from now on raw data goes to `~/qa-artifacts/<NODE-ID>/` (AGENT_GUIDE). The DAG lands in
  local `develop` as **one squash commit after X1** removes `qa/`, so none of the committed run data
  reaches `develop`'s history. The user confirms the landing form at the time.
- Consequence: `qa/integration` keeps the node-by-node history for the work itself.

## DEC-ORCH-6: CI follow-ups recorded, not done (orchestrator, 2026-12-16)
- Context: CI is set aside for this DAG (DEC-ORCH-1); T2 changed what the scale project runs by default.
- Choice: when CI is taken up again, `.github/workflows/ci.yml` sets `E2E_SCALE_SIZES=500,1000` for the
  scale job, runs the console build step the gate now has, and tags the four `E2E_MUTATE` specs
  `@mutate`. Listed here so DOC carries them into `docs/qa/strategy.md`.
## DEC-ORCH-7: the orchestrator decides and keeps going (user, 2026-12-16)
- Context: the user, on the open questions after phase 1: "You dont need to ask me for permission. just
  keep going. If you have a question, I suggest spawning a new agent to talk it through."
- Choice: the orchestrator no longer stops for approval between nodes or on the decisions marked
  "(user)" in a design. It decides, may first ask a fresh agent for an unanchored second opinion, and
  records the decision here. Pushing, CI, and landing in `develop` (DEC-ORCH-5) stay the user's call.
- Sequencing: MS1 runs now on `qa/integration` while H1 builds (MS1 is suites and gate, not a timed
  run, so it may share the machine with one building node). H1 merges with its own gate plus the suites
  it touches. AU1 and AU2 wait for H1 and then measure **once**, on fresh and aged history together, so
  nothing is measured twice.

## DEC-T2-1: default e2e workers are 3 on this 8-core machine, not 4
- Context: DEC-T1-1 set 4 (2 under load) and told T2 to pick the knee from a sweep. T2 ran desktop + a11y-desktop-admin at E2E_WORKERS=2, 3, 4, 6 (`qa/nodes/T2.md`, raw logs `~/qa-artifacts/T2/window/`). Wall 87, 76, 85, 82 s; at 4 and 6 the median per-test time rose (a11y 1.1 s at 2 workers, 2.0 s at 4, 3.0 s at 6) and tests went over budget (`settings.e2e.ts` 8.2 s and `setup-detail.e2e.ts` 5.6 s at 4). The machine was not quiet (OrbStack about 180% CPU throughout), so this is one sweep, not a baseline.
- Choice: `chooseWorkers` is half the cores between 2 and 3 (3 here, 2 on a 4-vCPU runner); 2 above 0.75 x cores of load; `E2E_WORKERS` wins. `qa/targets.json` `workers.default` should read 3.
- Consequence: the per-project wall budgets (set for 4 workers) are enforced only at the chosen default; the full and routine runs below were at 2 workers because the load was high at start.
## DEC-F3-1: Faro source maps live at one fixed host path (F3)
- Context: the shared Alloy bind-mounted `./var/faro-sourcemaps` of whichever checkout started it (F2b finding), so maps built in any other worktree were invisible and their frames stayed unmapped.
- Options: copy into the orchestrator's checkout (couples nodes to one path); a named volume (not writable from a host build without a helper container); a fixed host directory outside every worktree.
- Choice: `${CADENCE_FARO_SOURCEMAPS_DIR:-${HOME}/.cache/cadence/faro-sourcemaps}` is the Alloy mount (`docker-compose.yml`). The console build (`tools/vite-faro-sourcemaps.ts`, `published` option) copies `var/faro-sourcemaps/<release>` there and keeps the five newest; `dev/stack up` with `CADENCE_DEV_FARO=1` runs `publish_faro_sourcemaps` as well (a release built earlier is copied if missing). `var/faro-sourcemaps` stays the build output.
- Consequence: the mount changes, so the orchestrator recreates Alloy once after merging: `docker compose up -d --force-recreate alloy` (named volume `cadence-obs-alloy` keeps its data; Mimir, Tempo, Loki, Grafana untouched). Later builds in any worktree need no further action.

## DEC-F3-2: endpoint database cost comes from TraceQL metrics, not span-metrics dimensions (F3)
- Context: P2's `cadence.db.queries|ms|rows|repeated` live on the request's server span; Tempo's span-metrics dimensions are labels.
- Options: add the four as dimensions; read them with TraceQL metrics (`quantile_over_time`, `avg_over_time`, `max_over_time` by `span.http.route`).
- Choice: TraceQL metrics. As dimensions they are numbers with an unbounded set of values: every distinct value of a query count, millisecond figure or row count would make a new series for every route and bucket (the stack already holds about 4,800 series with 185 span names). TraceQL aggregates on read from `local-blocks`, with no stored series. Cost: those panels read the last blocks Tempo holds (the dashboard range), not Mimir's 7 days of metric history, and exemplars are not attached to them.
- Consequence: `dev/tempo/tempo.yaml` dimensions are unchanged (`http.route`, `http.request.method`, `http.response.status_code`, `cadence.stack`).

## DEC-F3-3: database time is shown as average and max, not p95 (F3)
- Context: `cadence.db.ms` is a double. Tempo 2.10.7 `quantile_over_time(span.cadence.db.ms, .95)` returned no series on this stack while the same call on the integer `cadence.db.queries` returned data (checked against `/api/metrics/query_range`, `avg_over_time` and `max_over_time` on `cadence.db.ms` return data).
- Choice: the panel shows the per-route average; the slowest-requests table lists individual values. If P2 ever records microseconds as an integer, switch to `quantile_over_time`.
- Consequence: none for the alert rules (none are on database time; P1 targets are on server time).

## DEC-F3-4: QA alert rules are generated from `qa/targets.json`, reference-fleet numbers (F3)
- Context: P1's targets differ by class and by fleet size, and a span carries no endpoint class.
- Choice: `qa/scripts/F3/build_alerts.py` writes `alerting/cadence-qa-targets.yaml`; each rule carries labels `target` (a dotted path into the file) and `target_unit`. `GrafanaQaTargetsTest` resolves them, compares every threshold, and fails when a promised target has no rule. Screens: warm (reference) and cold p95 per class, boot, never-ready, INP, CLS. Endpoints: the loosest read class (`data`, 500 ms) for every GET route, `write` (300 ms) for writes, `channel_join`, `first_snapshot`. The tighter detail, list and aggregate classes are drawn only in the dashboard text, because the class is a property of what a route returns. Reference numbers, not stress. Statistics differ from the crawler's (max of 3): the rules use p95 over a 10 to 15 minute window. After X1 the generator reads `docs/qa/targets.json`; the test already accepts both paths.
- Consequence: no notification channel (state shows in Grafana's Alerting UI). `noDataState: OK` (an idle stack is not an alert).

## DEC-D2b-1: layout shift is graded on cold loads; a visit stops loading at 26 s (D2b)
- Context: the first crawls showed `cls` 0.125 to 0.36 on every warm hop into an ops or setup screen while its cold load read 0.0005. A debug run (probe `shifts` against the `screen:` windows) showed the shift happens on the hop from the anchor, `account` (shell mode `account`), into a screen of another shell mode: it belongs to the anchor, not the screen. Second, slow screens (9 s a load at 500 spacecraft, under load) took 4 to 5 loads and hit the test's 30 s hard limit, losing the whole record; raising the timeout is banned (`e2e-no-raised-timeout`).
- Choice: (1) `cls` is graded on the cold loads only; the warm hops' shift is recorded as `warmCls`, not graded. (2) A visit stops taking further loads when one more load would run past 26 s (`VISIT_BUDGET_MS`) and records `capped: true`; the statistic is then over the loads it has. A 20-load confirmation runs as two batches of 10 per offender. (3) An anonymous visitor's 401 and a predicted gate's 403 (and the browser's "Failed to load resource" line for them) are not errors.
- Consequence: AU2 reads `cls` as a cold-load number. If the anchor's shell change on a warm hop is itself a product problem (a shell that reflows between modes), it is AU2's to judge from `warmCls`.

## DEC-H1-3: what the aged build changes from its design, and what it does not build (H1)
- Context: `qa/nodes/H1-design.md` against the schemas and the product's readers, once the build ran. Each item is the smallest change that works.
- Choice:
  1. **Pass times come from a hash model** (`Cadence.History.Passes`), not the simulator's `OpportunityGenerator`: one deterministic source for the aged mission and for P3's fixtures, no simulator in `cadence_web` tests. The cadence is the simulator's (four 480 s passes a craft a day, jitter 20 s).
  2. **Row shapes come from the schema baselines and the product's own row readers, not from captured exemplars.** The exemplar capture (design 5.9) needs a booked pass flown end to end on a scratch stack; it was not built. Instead: the `{"value": ...}` and `{"items": ...}` document shapes, lifecycle vocabularies and decoders were read from the product (`KnownAtom`, the `*Row.to_domain` functions) and checked by running the product's reads over the loaded rows (`dev/aged/smoke.exs`, the console screens); `test/schema_drift_test.exs` pins columns and required columns; observations use the product's own `ObservationEnvelope.from_sample` and `ObservationWriter`, so they cannot drift. Every table the recipe writes is therefore "hand-built from schema" in the manifest sense (`qa/nodes/H1.md`).
  3. **Terminal contact states only.** A flown pass is `completed` (scheduled contact, realized contact) and a missed one `expired`: with `realized` or `scheduled` the product's contact reconciler rewrote the rows at start-up (`completed_from_schedule`), which moved their times to "now".
  4. **The contact actions are the product's**: only `contact_window_moved` and `realized_contact_ended_early` exist as actions, so the table holds 3,448 rows, not the design's 116,400 (`acquired`/`ended` actions do not exist in the product). `mission_events` projects limit violations and contact actions only (9,227 rows after the product's rebuild, not 330,000); the contact intervals reach the Timeline as `operational_events` (117,732 rows, two per flown pass).
  5. **Seed shift moves only "past fact" columns** (`inserted_at`, `decided_at`, `applied_at`, ...; list in `dev/aged/shift_seed.sql`), never validity, window or orbit columns, and not whole tables of credentials, sessions, jobs and predicted passes. Timestamps inside JSON documents stay at the seed's `T0`; the seed's own events (a dashboard playlist, the activation) therefore sit "today" inside an otherwise 30-day-old mission (QA-3001 depends on one).
  6. **No re-anchor.** A snapshot is valid for the UTC day it was built (`restore` warns when it is not today's) and the rule is the design's fallback, "rebuild each UTC day": the whole build takes about seven minutes, so a re-anchor over Postgres and QuestDB was not worth shipping.
  7. **Not built (tier 2), to be ruled on by the orchestrator:** contact planning history (requirements, runs, searches, snapshots, plans and their refs, QA-2218 to QA-2222 stay measured at the seed's size), provider event inbox and evidence, reservation changes and approvals (QA-2214 to QA-2216), configuration change-set and activation history (QA-2106, QA-2107), `command_group_events` and approvals, telemetry latest values and limit states and fleet limit summaries (the live window fills them), watermark events, downlink records and raw ingress evidence (excluded by DEC-H1-1 D-6), the 500 per-craft requirement templates (the seed makes 200). The recipe's package is where they go; each needs its readers checked as in item 2.
  8. **No faked-clock spike** (DEC-H1-1 D-7), as decided.
- Consequence: AU1 and AU2 may time every data-class screen over contacts, commands, alarms, events, the Timeline and the fleet counts on this history; they may not time planning lists (plans, requirements, templates beyond the seed), configuration history, or anything that drills into raw evidence. The aged observation set is decimated (DEC-H1-2 D-2); counts are in `qa/nodes/H1.md`.
## DEC-R2-1: reads that only describe the active binding set skip the recompute of its expansion (R2, 2026-12-17, approved by the orchestrator)
- Context: QA-1901. `hydrate_binding_set/1` expanded the whole membership version (5,000 instances at 500 spacecraft) and re-hashed it on every read (2.1 s of 3.0 s), so eight console reads and every spacecraft tab waited 3 to 5 s. The recompute is the third check of CB-9 (`docs/apogee/domain/mm-composition-threat-model.md`, read, admit, run): it catches a change of the expansion code between write and read; the stored inputs are immutable by trigger and their digests are re-verified on every read.
- Options: (a) a cheaper hash (encode each distinct packet definition once, about 8x at the same bytes), (b) a per-node cache of verified sets (38 MB per version, first read still pays, hot reload defeats the check), (c) drop the check on read, (d) fetch a smaller thing. Chosen: (d), (a) left to TRIAGE (QA-3401 if a routine screen still pays the full fetch), (b) and (c) rejected.
- Choice: `Governance.fetch_binding_set_packets/4` returns the distinct packet definitions of a version from its members and templates (members digest and artifact hashes refused closed as before, one sample expansion per template) and does not expand or hash the set. The point catalog uses it. `Active.load/1` no longer reads the binding set; `Active.binding_set/2` is the full, hash-verified read for the callers that build the next set.
- Guarantee kept: every path that builds, approves, admits, runs or replays a version still recomputes the expanded hash with today's code and fails closed (`:binding_set_expansion_mismatch`, `{:mission_runtime_spec_mismatch, :binding_set_content_sha256}`). `fetch_binding_set_for_runtime/5` already skips the recompute for the runtime read on the same argument ("it is a function of those, and the storage's write guard and the test verifier prove it equals the rows expansion", #447); R2 extends that precedent to the catalog and the configuration entries.
- Guarantee traded: if the expansion code changed incompatibly after a version was stored, the point catalog would list packets from the stored templates (the stored content) without noticing, until something admits or runs that version and refuses it. The catalog shows what was stored, never a different set.
- Consequence for downstream nodes: a new read that needs only packets uses `fetch_binding_set_packets/4`; one that needs the instances or rules uses `fetch_binding_set/4` and pays the recompute.

## DEC-ORCH-11: AU2 accepted as PARTIAL (2026-12-17)
AU2's aged crawl did not go green on known findings after three runs (137, 56, 39 offending visit-checks; union allowlist of 330 `intermittent` aged entries). Cause: `GET /fleet` (QA-2010, 4.3-8.4 s) and the action queue (QA-2011 with QA-1, 10-14.6 s) saturate the aged mission, so the same visit varies 100-590% between loads. Reference 500 is green (188 passed, 0 offending). Accepted: the strict allowlist is not a usable statistic on aged data while those two reads dominate; MS2 re-measures aged after the waves that fix QA-1, QA-2010/2201 and QA-2011, and only then decides the aged statistic (AU2.md lists two options). Open: BUG-AU2-3, -5, -10.

## DEC-ORCH-12: how R nodes in waves 1-4 prove their fix (2026-12-17)
Up to three R nodes build at once, so no R node can take a quiet timed measurement. Each R node in waves 1-4 proves its fix with (a) the scaling tests (`apps/cadence_web/test/cadence_web/scaling/`, history or fleet N1=4 vs N2=40: statements equal, rows independent of history/fleet within the allowance) and removes its strict known entries, (b) targeted unit tests, and (c) optionally `EXPLAIN (ANALYZE, BUFFERS)` of its new statements on its own restored aged database, quoted as plan shape and rows, never as a timing claim. The time targets in each R section ("aged p95 <= N") are graded at Checkpoint A by the orchestrator in a quiet window, on a freshly built aged snapshot (the 500-30-99f96b7606e6 snapshot is valid only for UTC day 2026-12-17). Migrations use `2026121800NN` with NN = the node number (R40: `20261218004001`).

## DEC-ORCH-13: R51 design approved (2026-12-17)
`qa/nodes/R51-design.md` (qa/R51 b7787a706) approved as written: optional `stale` on the `ready` variant, `ApRemote` stale callout, counted `markStale` hold and `data-screen-state=stale`, fleet heartbeat (25 s), GET timeout 30 s with per-call `timeoutMs`, in-flight age limit 40 s, QA-1602 capability check. Answers: (1) wording: the build node writes the two stale sentences per `docs/apogee/ux/design-language.md` §4/§8 and quotes the section it followed; the orchestrator reviews them at merge (no separate review step in this DAG). (2) 30 s / 25 s / 40 s are accepted as chosen constants; the build quotes the slowest legitimate read in the reference sweeps (must be well under 30 s) and MS2 revisits them on the aged mission after QA-2010/2011 are fixed. R51 builds in wave 5; R50 rebases on it.

## DEC-ORCH-14: R50 design approved and split into R50a-d; waves 6-9 re-planned (2026-12-17)
`qa/nodes/R50-design.md` (qa/R50 32339e261) approved, split as recommended: **R50a** server (M: paged worst-first `GET /fleet`, `/fleet/layout`, names/SCID/search, `/fleet/spacecraft/:ref`, `scid:<n>` plug, push without row bodies), **R50b** `ApCombobox` in `apogee-ui` (M, parallel with R50a), **R50c** screens (L, after R50a and R50b, and after R51), **R50d** crawler proof (S, last). Answers:
1. R46 ships the server side of the dashboard scope (search read, no cap, DEC-TRIAGE-1 ruling 5) in wave 4; the scope picker UI moves into R50c and uses `ApCombobox`. R46 does not build an interim `ApSelect` picker.
2. The `fleet` push loses its row bodies; a table row updates one throttled re-read later (<= 2 s). Accepted; it is the direction R48 takes for every channel.
3. `planes: [int]` in the `/fleet` envelope: accepted (an aggregate, independent of N in bytes).
4. R50a first checks whether Commanding's group submission already resolves a target selector; if it does, `/fleet/ids` is dropped. Otherwise `/fleet/ids` stays as designed (explicit ids are what the approver sees).
5. Keep R50a and R50b separate (different stacks, parallel).
Also: R47 lands in wave 2, so R50a builds the page on R47's `FleetStatus`; if worst-first ordering can be one statement in Workspace at that point, do it in SQL, otherwise slice the shared snapshot as designed and say why in the report. R50c checks every detail tab for `sc.id` use (risk 2 in the design).
Waves 5-9 (replacing TRIAGE section 6 rows 6-8): W5 R49, R51, R56; W6 R48, R50a, R50b; W7 R50c, R55, R58; W8 R52, R53, R54; W9 R57, R50d. R57 moved after R50c because they edit the same screens.

## DEC-ORCH-15: R48 design approved, split R48a/R48b (2026-12-17)
`qa/nodes/R48-design.md` (qa/R48 744c69d7c) approved: one batch fact per source key, `RuntimeInvalidation.Coalescer` (250 ms trailing window), retrying flush, ETS reads from the caller with a `by_observable` index, mission topic with `scope.spacecraft_ids`, group-scoped commanding topics, change-set progress on the config topic, additive client scope contract. Answers:
1. Split: **R48a** (M: write path, coalescer, cache; QA-2303, 2304; telemetry, workspace; includes Step 0) then **R48b** (M: channels and client contract; QA-2112, 2206, 2317; web, platform, commanding, fleet). R48a in wave 6, R48b in wave 7; R54 after R48b.
2. 250 ms coalescing latency: accepted (the console's material rule is already 1 s).
3. 50-id scope cap, scopes for `telemetry` and `commanding` only: accepted; others are unscoped until a node needs them.
4. Step 0's session: the R48a node signs in on its **own** slot's stack with its own slot's persona credentials through the product's sign-in endpoint (as the crawler does). Never another slot's credentials.
5. The read/put race (design risk 2: a reader that missed, computed from old data and puts after an invalidation stores stale data) is a correctness bug the user would not leave: R48a fixes it (e.g. a per-layer generation captured before the read; `put` is dropped if the generation moved) and records it as a finding QA-48nn with a test.
R58 moves to wave 9 to make room (W7: R48b, R50c, R55).

## DEC-ORCH-16: R49 design approved, split R49a/R49b, Checkpoint B (2026-12-17)
`qa/nodes/R49-design.md` (qa/R49 353d0b6cd) approved. **R49a** (phase 1, wave 5): `Issues.Run` parallel sources (bounded concurrency 4, 3 s per-source timeout), one read per source per load, request-owned ETS memo with single-flight, `counts` without item lists plus a parity test, `Readiness.QueueCache`. **R49b** (phase 2, the projection) is conditional. Answers:
1. "Still misses" is measured at **Checkpoint B ■** after R49a (and wave 5), quiet, fresh aged snapshot, `time_sweep.py` n=30 x3 pooled p95. Checkpoint A's action-queue number is informational. Within 10% of a threshold = marginal, the orchestrator decides.
2. Targets come from `qa/targets.json`: aggregate 250 ms on aged 500, 400 ms on the 1,000 stress stack, for `/action-queue` and `/counts`. TRIAGE's "<= 250 at 1,000" is superseded.
3. A raising or timed-out source gives a partial queue with `meta.unavailable_sources`, not a 500. The console must say which sources could not be read, and must never show "Nothing awaits your GO" (or any empty-queue nominal state) while a source is unavailable.
4. Projection only for viewer-independent sources; per-viewer sources stay live. Accepted.
5. R49b, if triggered, gives Attention its own schema: that amends ADR-026 ("Attention has no tables"), so the orchestrator tells the user before R49b is cut.
## DEC-R37-1: the counts name the open requests in SQL and the projection classifies them (R37, 2026-12-17)
- Context: the status of a request is derived from its latest queue entry, latest release attempt and its verifiers (`Commands.command_status/4`, with `List.last` order rules). A pure SQL `COUNT` would copy that logic and could drift from the rows the console shows.
- Options: (a) re-implement the status in a grouped SQL `COUNT`; (b) one SQL statement names the requests that can still be counted (queued, releasing, in flight, failed, uncertain: a superset by the states of the request, entry, attempt or verifier), and the existing projection classifies those few.
- Choice: (b), `Queue.OpenRequests` + `Commands.open_summary/2` / `snapshot_of/4`. Counts equal the whole-history projection's (tested). Cost is the open set; a request released and verified never enters it. Failed requests stay in the set (they stay counted).
- Consequence: the failure window of the action queue (`failed_since`) is the same predicate intersected with "some own time at or after the cutoff". `Commands.summary/3` (whole history) is now used only by tests.

## DEC-R37-2: the approval item reads up to 100 groups awaiting the viewer (R37, 2026-12-17)
- The approval issue lists the groups awaiting the viewer through `CommandGroupViews.page` (`states: [:approval_pending]`, `awaiting_me: true`, limit 100) so SQL chooses them; the cap now applies to awaiting groups, not to the 100 newest of any state (the QA-2203 correctness defect).
## DEC-R40-1: markers get partial indexes, not a resolution column (R40, 2026-12-17)
- Context: QA-2212 allowed "indexed state/time predicates, or a resolution column".
- Choice: partial and expression indexes in the contacts baseline's next migration (`20261218004001`), repeating the sources' own predicates: settlement `unsettled` and `replayed_at` (keyed to the second, `left(.., 19)`, since stamps of different precision do not order as text), start failure (any, and open), cancel failure, pending report, and the provider's last report. A column would need every writer of the JSON markers changed and a backfill; the markers are exceptions, so the index holds the open set and the sources return the same issues.
- Result: `resolved_since` for settlement reads the replays of the last minute (coarse in SQL to the second, exact in Elixir); start and release read the failure rows only.

## DEC-R40-2: pass attention is keyed through an optional source callback (R40, 2026-12-17)
- Context: `Issues.for_passes/3` asked every pass-attached source for its whole open set, then matched the page.
- Choice: an optional `pass_issues_for(query, %{reservation_ids, scheduled_contact_ids})` on `Contracts.Source`. `for_passes/3` calls it when a source has it, else `pass_issues/1`, else `issues/1`. Settlement, start and release implement it; the other pass-attached sources keep their bounded open sets (their reads are runtime state or open-state tables). Only `for_passes/3` and the contract changed; the registry is untouched (R49).

## DEC-R40-3: overlap neighbours are the windows' own concurrency (R40, 2026-12-17)
- Context: the listener rule (host and port from resolved paths) is not in SQL, so a pure SQL window cannot decide an overlap.
- Choice: `OverlappingContacts.around/4` selects, in one statement joining the page's windows as a set, the contacts at the same time as any of them (no cap: the set is the concurrency, not the day); `PassListenerOverlap.for_rows/3` runs the unchanged rule over that and names the other passes' spacecraft by id (`Directory.spacecraft_by_ids`), not by loading the fleet. `for_plan/4` and `for_offers/3` (R41) keep their reads.

## DEC-R40-4: findings read the fleet in SQL (R40, 2026-12-17)
- Choice: `FindingWindows` joins `fleet.fleet_spacecraft_directory` (active) for the coverage origins instead of receiving the roster as a JSON parameter; `ContactFindings` names only the spacecraft of the page's findings.

## DEC-R41-1: plan detail is a first page of passes; the console reads the rest page by page (R41, 2026-12-17)
- Context: plan detail returned every pass with a listener-overlap read over all of them (QA-2222), and four screens embed it (read, draft, writes).
- Choice: `ContactPlanOverview.plan/5` returns the first 500 passes (`limit` at most 1,000) with `passes_page: {total, offset, limit}`; totals, conflicts, station availability and demand stay the whole plan's (one load of the plan's passes), the overlap read is for the page only. `GET /contact-plans/:id/passes` pages the rest in SQL (`offset`/`limit` on `selection_order`) with bookings. The console's `fetchPlan` and `fetchDraft` walk the pages (`withAllPasses`), so the Gantt still draws the whole plan; a failed page fails the read (retry shown). Writes answer with the first page; the screen refetches after a write.
- Rejected: dropping the Gantt's passes (the day's picture needs them); paging only in the console (the server would still read every overlap).

## DEC-R41-2: the plan list's totals come from a lateral aggregate in the same statement (R41, 2026-12-17)
- Context: `ContactPlans.list` loaded every plan, then two statements per plan for its passes; the day filter and the 100 cap ran after the reads, so a day older than the 100 newest plans showed no plan.
- Choice: `ContactPlans.list_with_stats/3` joins each plan's current version and a lateral aggregate over its selected and locked passes (count, min start, max end, whole minutes). The `:window` filter and `:limit` apply in SQL, so a day filter reaches any plan and the day strip asks for its own days. Needs no index beyond the refs' identity index.
- Result: a plan list is the statements for the page (supersession, repairs, names), independent of the number of plans and of the passes in each.

## DEC-R41-3: templates read the fleet once and select from it (R41, 2026-12-17)
- Choice: `TemplateTargets.resolve_in/2` (pure, over spacecraft already read). The template list and summary, `PlanningSetup.demand_days`, `PlanSupersession` and the fleet-start estimate read the mission's fleet once (not at all with no template) and resolve every target in it. Setup counts requirements and templates with `COUNT`; the total of spacecraft is `count_mission_spacecraft`. `resolve_template_targets` (one fleet read per call) is gone.
- Result: statements do not depend on the templates; rows follow the fleet once by design (the summary and list name who each template applies to), checked as `:output` in `contact_planning_scaling_test.exs`.
## DEC-R38-1: a group's member stage is written once more, in SQL, and held to the projection by a test (R38, 2026-12-17)
- Context: DEC-R37-1 chose "SQL names the open requests, the projection classifies" for the mission counts. A group's progress, its target filter by stage and `finished` need the stage of every member of the groups on a page, and the page's size is not bounded by the open set (a delivered group is still a row of the list).
- Options: (a) SQL names the group's requests and the projection classifies them (reads every member again: QA-2207); (b) the stage as one SQL `CASE` over the request, its latest release attempt and queue entry and its verifiers, counted and paged in the database.
- Choice: (b), `CommandGroupViews.MemberStages`; `Members` keeps the per-member projection (`Commands.snapshot` rows) for the members of a page. `member_stages_test.exs` builds 450 member states from the product of request, entry, attempt and verifier states, one member per target and three per target, and requires the SQL target stage, progress, `finished`, `expired` and `sent` to equal the projection's. A change to either side fails there.
- Consequence: R55 (Commands tabs) can count and filter groups by the same statement; `MemberStages.progress/3` takes a list of groups. New index `command_queue_entries_request_idx` (migration `20261218003801`) for the latest-entry lookup.

## DEC-R38-2: the group read is its first pages; paging is in SQL and does not build the group (R38, 2026-12-17)
- `CommandGroupViews.get/4` returns the summary (progress from SQL), `Page.first/3` (the first 100 targets and 50 latest events, their totals, `unnamed`, `revision`, the withdrawn summary) and the group-wide verifier and argument summaries (`VerifierGroups`, `ResolvedArguments`), which read the members once (one statement, `O(members)` rows) and the request basis once per distinct (revision, command). `Page.targets/5` and `Page.events/3` take the group, not a view, and are what `GET .../targets` and `.../events` call: they read the page's rows and the members of the page's targets only.
- The `revision` a live client refetches on is `phash2({SQL digest of every member's stage, reason and times and every held lane, withdrawn flags})`: the old hash covered the whole built view. `blocked` comes from the same SQL as the page's rows (`held`: the newest uncertain release on the lane of a target's last member).
- Rows stay `:output` for the group read itself in the scaling registry (the verifier and argument summaries are per member); a page of 3 targets or events is `:constant`.

## DEC-R38-3: the request basis is read once for a batch of endpoints (R38, 2026-12-17)
- `RequestBasis.resolve_keyed/3` read the active generation, the endpoint's fleet entry, its binding set and its model revision once per (revision, endpoint): five statements per member of a group on one revision (QA-1906). `ActiveBasis.fetch_command_runtime_bases/3` reads the activation once, the entries of all the endpoints in one statement (`Snapshot.entries_for_sources`) and each distinct model manifest once (`ModelPromotion.command_runtime_bases/2`, answers equal `source_runtime_basis/2` per endpoint, `:spacecraft_commanding_not_active` for a missing or disabled entry). `Queue.resolve_request_bases/3` and `VerifierSeries` use it; `resolve_basis_of/3` (one request) is unchanged.

## DEC-R38-4: a pass's queued commands come from the spacecraft's lanes (R38, QA-2216, 2026-12-17)
- `PassUplink.QueuedCommands.queued_for/4` listed the mission's endpoints and read each of the spacecraft's lanes with its own statement; it now reads the requests queued on `CommandEndpoints.lanes/3` in one statement. `queued_for_pass/3` was already on `Waiting.queued_on/3` (R37).
## DEC-R42-1: a configuration GET reads in a read-only repeatable-read transaction, not under the mission's advisory lock (R42, 2026-12-17)
- Context: QA-2103. `SpacecraftViews.Configuration.load/4` ran under `ConfigurationLock.run/4` (a mission-wide `pg_advisory_xact_lock`), so every workspace read queued behind every other and behind any configuration write.
- Options: (a) keep the lock; (b) a read-only `REPEATABLE READ` transaction (one snapshot, no lock); (c) read committed with no transaction. Chosen: (b), `ConfigurationLock.read/2`; `run/4` stays for writers and for reads that decide a write.
- Consequence: a GET sees one committed state and neither waits for nor blocks a writer. Under test the connection is inside the sandbox's transaction, where Postgres refuses `SET TRANSACTION ISOLATION LEVEL`, so `config :cadence_fleet, :configuration_read_isolation` is `false` in `config/test.exs` and the transaction is only marked read-only; `configuration_lock_test.exs` checks out real connections and proves the isolation, the read-only mark, that no lock is held, and that a reader finishes while a writer holds the lock. Any other GET that wants a consistent multi-statement snapshot uses `read/2`.

## DEC-R42-2: per-spacecraft reads use `Active.load_for/2`; `Active.load/1` is for builders (R42, 2026-12-17)
- Context: QA-2101, DEC-R2-1. `Active.load/1` returns the whole fleet's entries.
- Choice: `Active.load_for(mission, ids)` returns the same `%{activation, entries}` with the entries of `ids` (`Snapshot.entries_for/2`, one statement for a v2 fleet; the legacy basis reads those craft only). `SpacecraftConfiguration.active_configuration/2` takes the ids; `SpacecraftSwitches.running/2` and the configuration workspace use it. `Active.load/1` and `Active.binding_set/2` (full, hash-verified) are unchanged and stay at build, approve, admit, run and replay (an existing test, `binding_set_read_test.exs`, plus `active_test.exs`).
- Consequence for R39 and R44: ask `Snapshot.entries_for/2`, `entry/2`, `revisions_of_fleets/4` or `Active.load_for/2` for the craft a read is about; `Snapshot` itself is not changed.

## DEC-R42-3: each area counts its own part of a cross-area summary; the workspace adds integers (R42, 2026-12-17)
- Context: QA-2104, QA-1905. The directory summary took `routed_ids` (the craft with a usable rule) and `heard_ids` as arrays and counted in the fleet statement.
- Choice: Fleet counts what it owns (`Directory.counts/3`: total, profiles, without profile, without SCID, heard among `heard_ids`); Ground network counts the craft without a usable rule in one anti-join over the fleet (`Comms.count_without_usable_rule/2`, the way `readiness_counts/2` joins `Spacecraft.active_fleet_query/2`); the workspace adds the integers. `heard_ids` remains an in-memory id array (QA-4203). The SCID set is one row (`array_agg`) holding at most 1,023 integers because the console receives it.

## DEC-R44-1: the queue's fleet sources ask for what they raise, in SQL (R44, 2026-12-17)
- Context: QA-2102, QA-2105, QA-2107. Each source loaded a whole set (every fleet entry, every change with its ops, every execution) and filtered in Elixir.
- Choice: withdrawn pins take the distinct revisions of the active fleet (`Snapshot.distinct_revisions/3` is now `DISTINCT` in SQL; it was a row per craft grouped in Elixir) and read the craft only for withdrawn bases (`Snapshot.spacecraft_on_revisions/4`, additive). The change-set check reads `ChangeSets.staging_summary/1`, a summary of the active set; `QueueSource.issues/2` (pure) takes `oldest_staged_at` instead of the changes. The apply source reads open problems by anti-join and resolutions driven from the last minute's successes. The index is a plain btree `(organization_id, mission_id, status, started_at)` in a fleet migration, as R40's indexes are.
- Consequence: `issues/1` and `counts/2` still each run the source once (R49's memo). `Status.change_set_view/1` keeps its payloads for the editor; only its per-change ops query is gone. `Snapshot` gained one function and `distinct_revisions/3` changed its SQL; its other caller (Telemetry `LimitBands`) gets the same result.


## DEC-R46-1: a numeric history window is always aggregated by the store; `resolution` comes from the counts (R46, 2026-12-17)
- Context: ruling 4 says "over the cap, bucketed; under it, raw". The receipt axis used to read raw samples and bucket in Elixir; asking the reader for `cap + 1` could not work because the reader clamped to the cap.
- Choice: both clocks run the store aggregate (QuestDB `SAMPLE BY` on generation, `timestamp_floor` + `GROUP BY` on receipt, checked on QuestDB 9.4.3 for a single craft, several craft and the receipt axis). `resolution` is `bucketed` when the buckets' counts sum above `HistoryStore.max_samples/0` (10,000), else `raw`. No probe query. The reader's own clamp is `HistoryStore.read_limit/0` (cap + 1), so a caller that reads raw can tell the window is larger. A store that cannot aggregate, and boolean/text points, answer `truncated: true` (newest kept).
- Consequence: receipt-axis buckets now align to the epoch grid, not UTC midnight; a receipt-time dashboard widget's decimated SQL changed from `SAMPLE BY` to `timestamp_floor` (`engine_questdb_decimation_test.exs` updated). The `last` of a receipt-axis bucket follows the generation order inside it.

## DEC-R46-2: the dashboard's scope options are the first page of ten, plus the selected spacecraft (R46, 2026-12-17)
- Context: ruling 5 removes the 1,000 cap; the console select must keep working until R50c's combobox lands. The scaling rule allows 8 rows of growth between 4 and 40 spacecraft.
- Choice: `scope_options` is the first 10 by name plus the selected one (a point lookup, valid whatever its rank), each with `scid`. Search is `GET /dashboards/scope-spacecraft?q&limit&cursor` (`matched`, `meta.next_cursor`), built on `Fleet.Directory.search_spacecraft/3`.
- Consequence for R50c: the current select shows ten names until the combobox uses the search read; the decoder caps `scope_options` at 11.

## DEC-R46-3: a raw-series widget that fills the default read is re-read as the aggregate (R46, 2026-12-17)
- Choice: when a point's raw read returns the full limit and the limit is the store's cap, the same request runs the decimated read (500 buckets over the window) and the frame is the existing min/max envelope frame with `_value` = the bucket's last, plus info warning `series_bucketed` with `bucket_width_ms`. An author's own smaller `max_raw_points` is honoured as written (it still cuts the newest end: QA-4602).
- Consequence: the widget chart needs no change (it already draws the envelope frame); the console does not yet word the `series_bucketed` warning beyond the warning list.

## DEC-ORCH-17: Checkpoint A uses AU1's aged snapshot if it runs on 2026-12-17 (2026-12-17)
Checkpoint A starts after R39 merges, expected well before 23:59Z on 2026-12-17, the last UTC day snapshot `500-30-99f96b7606e6` is valid. Restoring it applies every migration waves 1-4 added (K2's pre-boot count check runs after `cadence.db.migrate`), and measuring the same data AU1 measured gives an exact before/after per route. So Checkpoint A restores that snapshot (from the qa-h1 worktree's snapshot dir, read-only) instead of building a new one. If the quiet window cannot start before 22:00Z, the node rebuilds a snapshot (about 20 min) and says the comparison is to a different data set.
## DEC-R39-1: the contact check asks Contacts for each target's first commandable pass (R39, 2026-12-17)
- Context: QA-2210. `contact_check/4` paged every decorated booking of the targets over the operator's horizon and kept one per craft; `uplink_confirmed` is an Elixir rule over three JSON documents (`PassRow.uplink_confirmed/1`, `Bookings.uplink_leg_dropped?/1`), not a column.
- Options: (a) one grouped SQL `min(starts_at)` (needs the rule re-stated in SQL: two rules to keep equal), (b) `UplinkPasses.upcoming/5` (a different rule: scheduled contacts with a `command_window` intent, not the booking's confirmed uplink), (c) keep the rule where it is and read undecorated bookings, narrowing to the craft still without a contact.
- Choice: (c). `Passes.next_uplink_contacts/6` pages `PassWindows.reservation_page/5` (500 undecorated rows, start order), keeps each craft's first booking that `PassRow.uplink_confirmed/1` accepts, drops the found craft from the next page's filter, stops when none is left, and decorates only the winners. The truncation rule is unchanged (a read still short after `:command_preflight_contact_pages` pages is a NO-GO, never a HOLD).
- Consequence: a group whose targets all have a contact reads one short page; the worst case (a target with none) reads that target's bookings in the window, undecorated. If Checkpoint A shows that still costs, option (a) is the next step, with the rule stated once in SQL and a test that the two agree.

## DEC-R39-2: the command snapshot's default basis is the lowest commanding entry, read alone (R39, 2026-12-17)
- Context: QA-901. `ActiveBasis.command_snapshot/1` took `Snapshot.commanding_entries/1` (every commanding entry with its document) to pick the lowest-id one.
- Choice: `Snapshot.first_commanding_entry/1` selects that entry in one statement (`ORDER BY spacecraft_id COLLATE "C" LIMIT 1`, bytewise like the Elixir sort it replaces, test in `snapshot_test.exs`). `Snapshot.commanding_entries/1` had no other caller and is deleted. The token (`command_digest/1`) was already one SQL aggregate.

## DEC-ORCH-18: Checkpoint A outcome and the follow-up nodes (2026-12-17)
Checkpoint A (`qa/nodes/CPA.md`): on AU1's aged snapshot, waves 1-4 took the worst routes from seconds to hundreds of ms (`/action-queue` 9,313 -> 1,024 p95, `/counts` 8,577 -> 661, `/fleet` 3,595 -> 374) and the aged crawl from 124 of 190 visits over at the median to 0 of 194. Seven routes are still over target; their cost is attributed to a few statements, so they get repair nodes now instead of waiting for MS2:
- **R59 (M, contact planning):** `ContactPlans.list_with_stats` (R41) is the dominant statement on `/action-queue`, `/counts`, `/contact-plans`, `/contact-plans/days` (110-368 ms per call: a lateral count over selected/locked passes per plan version). Make it an indexed or maintained aggregate. Also `/contact-plans/:id`: 60 queries of 4-5 ms (searches by id x20, opportunity refs x15): batch them.
- **R60 (S, workspace):** QA-CPA01, `MissionHealthSampler` reads `scheduled_contacts`, `realized_contacts`, `command_queue_entries` whole every 15 s with no request (954/745/409 ms means; 1-3 backends busy 2-5 s of every 15 s on the aged mission). Bound it to what the sample needs (windowed or incremental).
- **Folded into existing nodes:** `/fleet`'s remaining cost (R37's open-set verifier read, 49 ms, 23,010 rows, plus the requests read) goes to R50a; `/command-groups`' member-stage progress CTE (182 ms per request) and QA-3801 go to R55.
- **Wave 5 becomes:** W5 R49a, R59, R60 (the sources R49a's Checkpoint B depends on); W5b R51, R56. Checkpoint B runs after R49a, R59 and R60, and decides R49b (DEC-ORCH-16).
- `.pyc` files: CPA untracked three committed `__pycache__` files and ignored them. No history rewrite is needed: `qa/integration` lands in `develop` as one squash (DEC-ORCH-5), which will not contain them.

## DEC-R60-1: the sampler reads a bounded sample from each owning area, over the window it already dedups over (R60, 2026-12-17)
- Context: QA-CPA01. `MissionHealthSampler` listed every scheduled contact, realized contact and queue entry of each running mission every 15 s, to compute: whether a live contact expects downlink (count), the mission's organization, the pending count, the oldest eligible pending enqueue time, deadline outcomes per entry (once each, deduped in a `seen` map pruned after 24 h), and the realization delay per realized contact (same dedup).
- Options: (a) cache and diff in the sampler (state the areas already own, duplicated); (b) incremental from published facts (a new subscription and a restart gap: the sample is a gauge, a restart must recompute it); (c) one bounded read per area, in the area's own module.
- Choice: (c). `Cadence.Contacts.Schedule.health_sample/2` (`HealthSample`): count of active live `telemetry_downlink` contacts, the organization (one probe), and the realizations since a time joined to their scheduled contact's start, in SQL. `Cadence.Commanding.Queue.health_sample/4` (`HealthSample`): the pending count, `min(enqueued_at)` of the eligible pending entries, and the deadline-bearing entries (pending and expired, released and enqueued since a time). Workspace names only those top modules and no table. The window is the sampler's `@seen_retention_seconds` (24 h): an event older than that was already pruned from the dedup map, so the old code emitted it again once a day; it is now emitted once, in its day. Gauges (pending, oldest age, expected count) are exact, not windowed.
- Index: `contacts.realized_contacts (mission_id, realized_at)` (migration `20261218006001`); the queue uses `command_queue_entries_open_idx` (pending) and `command_queue_entries_enqueued_at_idx`.
- Consequence: a released command enqueued more than 24 h before it was released has its "met" outcome counted only if sampled while still inside the window of its enqueue time; a longer wait is not counted. `seen_*` maps stay (a 15 s tick re-reads the window).

## DEC-ORCH-19: housekeeping after the 2026-12-17 snapshot expired (2026-12-18)
The aged snapshot `500-30-99f96b7606e6` expired at 23:59Z on 2026-12-17. To make room for a new build (it needs 30 GiB free; 23 were free), I deleted the two expired snapshot directories in `qa-h1/var/aged/`, dropped the expired aged template databases and the dev databases of finished nodes (au1, au2, h1, e1, f3, d2a, d2b, f2a, e2, cpa; none had connections or a running stack), and removed 21 merged, clean node worktrees (`git worktree remove`; their `qa/*` branches stay). 50 GiB free afterwards. Checkpoint B builds today's snapshot in phase 1; the CPA numbers are a reference on a different data set.
## DEC-R59-1: a plan version stores the totals of its passes, written when it is built (R59, 2026-12-17)
- Context: `ContactPlans.list_with_stats` (R41) aggregated each plan's current version's selected and locked passes with a lateral join over the refs and the snapshots, on every read of `/action-queue`, `/counts`, `/contact-plans`, `/contact-plans/days`. On the aged mission (restored snapshot, 117 plans of about 499 passes) the plan shape is 117 loops x (bitmap scan of the refs, then an index-only probe of the snapshots 499 times): `Buffers: shared hit=174962 read=3886` (`qa/measurements/R59/explain-aged.txt`).
- Options: (a) an index matching the lateral's predicate: the refs already have `contact_plan_opportunity_refs_identity_idx (contact_plan_id, contact_plan_version, ...)` and the plan uses it; the cost is the 58,418 snapshot probes, which no index on the refs removes. (b) A cache or a materialized view of the totals: a second copy to refresh. (c) Totals stored on `contact_plan_versions` (`pass_count`, `passes_start_at`, `passes_end_at`, `pass_seconds`), written in the insert that creates the version.
- Choice: (c). A version, its refs and the snapshots they name are never updated (refs are inserted with the version; no code updates a ref's disposition or a snapshot), so the totals cannot go stale and have exactly one writer: `ContactPlanVersionRow.changeset/2`, given the commitments (`proposal.selected ++ proposal.locked`) the same transaction inserts as refs. The list is a plan-to-version join: `Buffers: shared hit=22`. Migration `20261218005901` adds the columns and backfills existing versions from the refs; the aged recipe (`planning_rows.ex`) writes them too; `dev/aged/invariants.sql` 8e checks stored equal to refs; the history schema-drift test reads `ADD COLUMN` from migrations.
- Consequence: the coverage source, `/counts` and the day strip need no subset: they were never the problem once the aggregate is a column. A future write that changes a version's passes in place must update the totals; there is none, and a test (`contact_plans_test.exs`) compares the stored totals with R41's aggregate for mixed, dropped and empty versions.

## DEC-R59-2: plan detail reads the plan's passes once (R59, 2026-12-17)
- Context: CPA counted `contact_planning_searches = ANY` 20 times and the refs 15 times for `/contact-plans/:id`: that is 4 and 3 per request over its five visits, not a count that grows with the plan. What grows is the rows: the screen read the plan's passes with their searches (`selected_snapshots`), then the expiry rule read them again whole, the approved handoff read every bookable snapshot and its search only to take the ids, and the skipped-passes description read them a fourth time. On the aged plan that is up to 4 x about 499 snapshots and as many searches per request.
- Choice: `ApprovedPlans` reads ids (`ContactPlans.bookable_snapshot_ids/4`, refs only; `bookable_snapshots/4` is gone). `ContactPlanApprovals.expired_set/5` reads the two columns the rule uses (`selected_expiries/4`). `SkippedPasses.describe/5` reads only the skipped passes (`selected_snapshots_among/5`) and the count in SQL. The overview keeps the one whole read, which the screen's conflicts, demand and overlaps need.
- Consequence: statements per request are the same and do not depend on the plan (scaling test: passes 4 vs 40 and requirements 4 vs 40 equal; rows follow the page by design, `:output`); the full snapshot rows and searches are read once (`contact_planning_scaling_test.exs`). The remaining repeats (6 version reads, 5 plan reads: the repair chain loads twice, `PlanDetail.chain` and `PlanRepairHeader`) are single-row reads, left for a request-level plan read (AUDIT QA-5901).
## DEC-R49a-1: the known entry `GET /action-queue :spacecraft` is re-keyed to QA-4901, not removed (R49a, 2026-12-18)
- Context: readiness is now cached (QA-2315 closed); the endpoint still fails the scaling rule, because the never-heard and stale issues name every such craft (rows 36 vs 108 at 4 vs 40; statements equal at 75). Skipping `FleetStatus.QueueSource` makes it pass; skipping any other single source does not.
- Choice: the entry stays, keyed to the new QA-4901. The fix is a wire change (count plus first page of members) and is not phase 1.

## DEC-ORCH-20: R49a merged; QA-4901 gets node R61 before Checkpoint B (2026-12-18)
R49a (phase 1) is merged: parallel sources with per-source timeout, one ETS memo per request, counts without item lists, `Readiness.QueueCache`, partial queue with `meta.unavailable_sources` and the console callout. DEC-R49a-1 accepted: the `GET /action-queue :spacecraft` known entry is re-keyed to QA-4901. The never-heard and stale fleet issues name every such spacecraft, so the queue's rows grow with the fleet (36 -> 108 at 4 -> 40). New node **R61 (S/M): a grouped issue carries its member count and a first page of members, and the console pages the rest** (CLAUDE.md UI rule 7: group identical findings by cause; long lists paginate). It runs now in the free wave-5b slot, and Checkpoint B phase 2 waits for R51, R56 and R61, so the R49b decision is taken on the final source shape.

## DEC-ORCH-21: QA-CPB01 does not block Checkpoint B (2026-12-18)
QA-CPB01 (`ProviderReservationReconciler`, every 5 s: two reservation scans returning 0 rows over a few hundred future-ending rows, about 19 ms each warm, about 0.8% of one backend) is cheap on a quiet machine; the 10 s+ runs seen were machine load from other worktrees, not the job. No repair node before Checkpoint B; Checkpoint B notes it as background in its conditions. It stays open for a later node (a partial index for the lost states, or a due-time wake-up instead of the poll) and MS2 re-measures it.
## DEC-R61-1: the full list of a group is the Fleet screen filtered by state, not a new members endpoint (R61, 2026-12-18)
- Context: a grouped issue now carries `member_count` and 10 members; the console must reach all of them. Options: (a) a paged members endpoint per group, (b) link to `GET /fleet` filtered by state, which R50a makes a paged, worst-first read (`?state=stale|never_heard`, `plane`).
- Choice: (b). The Fleet screen already takes `?state=` and `?plane=` and is the one place a spacecraft list is paged, so a second members read would duplicate it (and its identity join, CLAUDE.md "Where things go"). The queue row's sheet shows the first page as Name + SCID rows and "Show all N in Fleet".
- Consequence: until R50a lands the Fleet screen filters the whole fleet client-side (as it already did for the old Fleet link); R50a gives it the paged read. No new endpoint, no per-group read.

## DEC-R61-2: the count-plus-page form is on the Attention issue, generic (R61, 2026-12-18)
- Context: Attention names no area; any source that groups many targets needs the form.
- Choice: `Issue.member_count` (nil = the issue names exactly its `spacecraft_ids`), `Issue.member_page_size/0` (10), `Issue.members/2` (first page of a ranked list, with a total the source may have counted) and `Issue.member_count/1`. The wire adds `member_count` to every item; `count` keeps its per-source meaning. The directory names only the page. `Merge.counts/2`'s `spacecraft_p1` still counts the craft the P1 issues carry, so a P1 source that pages would undercount it; only the P2/P3 freshness sources page today.
- Order: stale, longest silent first (then id); never heard, by SCID then id (SQL, one statement with `count(*) over ()`: `Spacecraft.active_excluding_page/4` replaces `active_ids_excluding/3`). The first page is what an operator would work first.

## DEC-R61-3: the attention scaling world for spacecraft starts at 12, above the page (R61, 2026-12-18)
- Context: the rows check allows 8 rows of growth between sizes; a group of up to 10 names 10 craft twice (ids, then identity), so 4 vs 40 still grows by the page (36 -> 50) until the fleet exceeds the page.
- Choice: sizes {12, 40} for the fleet worlds of that file, with a comment. 4 -> 40 would measure the page filling, not the fleet.


## DEC-ORCH-22: Checkpoint B outcome; R49b not built; R62 and R63 (2026-12-18)
Checkpoint B (`qa/nodes/CPB.md`, aged 500 snapshot `500-30-defce9fc3b7b`, stress 1,000): `/action-queue` pooled p95 64.9 ms aged and 19.4 ms stress (targets 250 / 400). `/counts` is 342.9 ms aged (fail), 23.4 ms stress. The R49b rule (DEC-ORCH-16) exists to decide whether the *attention engine* needs a projection; CPB attributed `/counts`' miss to one non-attention read: `CommandCounts.load` -> `Commands.open_summary` (260-373 ms per call; the open set's verifier instances, 609 calls at 11.7 ms, 1.0 M rows in the window), while `Issues.counts` is 37-46 ms in total. A projection would not touch that cost. **R49b is not built**; ADR-026 is not amended (Attention keeps no tables). Follow-up nodes:
- **R62 (M, commanding):** `Commands.open_summary` costs what the open set's history costs (R37's open set classified in Elixir, DEC-R37-1). Make the counts cheap: count the open states in SQL (one grouped statement over the latest entry/attempt/verifier per open request), or maintain per-mission open counts. Keep the counts equal to the per-request projection (R37's parity test). Shared by `/counts`, `/fleet` and the fleet push.
- **R63 (M, contact planning):** `/contact-plans` (411 ms vs 150) selects every column of every plan including five jsonb documents (about 6.6 MB per request over 119 plans; the `pass_count`-only select is 0.6 ms): select only the list's columns. `/contact-plans/:id` (199 ms vs 100, 59 queries, QA-5901): read the plan once per request.
- `/fleet` (348 ms) also gets R62's saving and then R50a's paging; `/command-groups` (239 ms) stays with R55.
Remaining order, three builds at a time as slots free: R62, R63, R48a, then R50a, R50b, R48b, R50c, R55, R52, R53, R54, R57, R50d, R58; MS2 last.

## DEC-R62-1: the open counts classify the latest rows per open request, with the one status rule (R62, 2026-12-18)
- Context: `Commands.open_summary` read every entry, attempt and verifier of the open requests (the verifier statement returned 1.0 M rows on the aged mission) to classify them.
- Options: (a) one grouped SQL `COUNT` over derived states: copies the status rule and its `List.last` order; (b) read only what the rule uses and keep classifying in Elixir; (c) per-mission counters maintained on transitions: every writer of a request, entry, attempt or verifier must keep them (a drift source with no single owner).
- Choice: (b). `OpenRequests.status_records/3` reads the open requests, each one's latest queue entry (`DISTINCT ON`, the projection's order reversed; one entry per request by a unique index), each one's latest release attempt (`LATERAL ... LIMIT 1` over the new index `command_release_attempts_latest_idx`, migration `20261218006201`), and one verifier per (request, open state): the rule asks a request's verifiers only whether any is pending, failed or timed out. Rows returned are at most 5 per open request, whatever its history. `Commands.open_summary` returns only the counts and the status they give; `status_counts/1` is shared with `snapshot/3`, so there is still one rule.
- Guard: `open_summary_test.exs` holds the counts to the whole-history projection over a product of about 1,250 request, entry, attempt (with verifier sets) and older-attempt states; the product fails if the latest-attempt order is reversed. `command_open_counts_scaling_test.exs` varies settled requests, older attempts, settled verifiers (4 vs 40, statements equal and rows within the allowance) and open requests (statements equal).
- Consequence: `/counts`, `/fleet` and the fleet push get the saving; `open_summary` no longer has `rows`, `total_count`, `released_count` or times (nobody read them). The open set itself is unchanged: a failed or uncertain attempt is always the latest and counted (QA-6201, closed).

## DEC-R55-1: the tabs are decided in SQL; "finished" is read from the open requests only (R55, 2026-12-18)
- Context: the Commands tabs, their counts, the headline and "Nothing awaits your GO" were derived from the pages loaded (QA-2414). `Released` and `Closed` split a queued group by `finished` (every target at a final stage), which the list row got from `MemberStages.progress/3` per page; counting it over the mission's queued groups that way costs the members of every queued group.
- Options: (a) count with `progress/3` over every queued group (members of the whole history); (b) a stored `finished` flag on the group, written by every transition that can finish it (many writers, a drift source); (c) read the finished flag from the `completed` timeline event (written by a sweep, so it lags the row's own `finished`); (d) a group is unfinished exactly when one of its members is at a non-final stage, and such a member is an open request: run the member-stage CASE over the open requests only.
- Choice: (d). `MemberStages.unfinished_groups/2` runs the one stage CASE (`member_cte(:open)`) over the requests the open partial indexes find (queued, an entry waiting or releasing, an attempt releasing or uncertain, a verification pending), so it costs the open set, not the history. `Tabs` turns it into the tab conditions (`membership/3`) used both for a tab's page (`Search`, `tab:`) and for the counts (`counts/3`, one count per tab). Failed and timed-out verifications and failed releases are final stages, so they are not open here (the aged mission's open set drops from 2,039 to 79 requests).
- Assumption, written in the moduledoc: the members of a queued group are `queued`, `released`, `canceled` or `rejected` (GO moves every member out of `approval_pending`).
- Guard: `member_stages_test.exs` holds `unfinished_groups/2` to the groups whose `progress` is `finished: false` over about 800 state mixes (the whole product shuffled); `tabs_test.exs` holds each tab's count and page to the projection over every group (`CommandGroupViews.rows/4`: `awaiting_me`, `finished`).
- Consequence: `GET /command-groups?tab=` filters and orders by tab on the server (`awaiting` oldest first) and the first page of a tab carries `meta.counts`; the console's client-side `inTab`/`tabRows`/`tabCounts` and `words.finished` are deleted. A later page and a search carry `counts: null`. Counts are for the whole mission and for the viewer (`awaiting`).

## DEC-R55-2: the Commands list asks for a screen of groups (R55, 2026-12-18)
- Context: Checkpoint B timed `/command-groups` at 239 ms p95 against 150; its top statement is the member-stage progress CTE. EXPLAIN (aged snapshot, read-only; synthetic fixture in a rolled-back sandbox) shows the cost is 3 index probes per member of the page's groups (13,120 members for 100 groups, 2,900 for 25); no index is missing (each probe is one index read), and a set-based rewrite (DISTINCT ON with hash joins) planned and ran the same.
- Choice: the progress is for the groups on the page, so the page is a screen: the console asks for 25 (`PAGE` in `groups/api/list.ts`), Load more follows the cursor. The server default stays 100 for the callers that pass none (QA-5501). No migration: nothing in the plans lacked an index.
- Consequence: the console's request costs a quarter of the progress rows; the number the sweep measures (no `limit`) is unchanged until QA-5501 is fixed or the sweep names the console's page. MS2 re-times it.

## DEC-R55-3: the list's uplink block reads the group's first target (R55, 2026-12-18)
- Context: the block (`PassUplink.for_groups/3`) describes the group's first target, but it read every target's endpoint and the mission's endpoint list (QA-3801).
- Choice: `GroupPasses.for_command_groups(targets: :first)` for the list and the show; the default stays `:all` for `queued_for_pass` (it asks whether any target waits on a pass). The spacecraft of the endpoints read come from `SourceEndpoints.spacecraft_ids/3`, and `UplinkContacts.load` asks for the endpoints of the spacecraft it was given. A group whose first target's endpoint has no spacecraft now has no block (before: the next target's); a target without a spacecraft is not a state the product writes.
- Guard: the strict known entry is removed; `command_group_reads_scaling_test.exs` passes members 3 vs 15 on the list, and on `tab=queued`.
## DEC-R48b-1: runtime cache entries expire after a 5 minute lifetime; the owner sweeps every minute (R48b, 2026-12-18)
- Context: QA-4802: entries never expired, so a lost invalidation, or an entry nothing invalidates (archive and replay snapshots, plans of dashboards nobody opens), lived until a restart.
- Options: (a) a lifetime on every entry, checked by the reader and swept by the owner; (b) only a sweep by the owner; (c) a size bound (LRU).
- Choice: (a). `expires_at` (monotonic ms) is set at `put`; `get` is a miss past it (so an unswept entry is never served, with no call to the owner), and the owner deletes expired entries and their index rows every `min(60 s, ttl)` (`:sweep`, telemetry `[:cadence, :workspace, :runtime_cache, :sweep]`). `config :cadence_workspace, :dashboard_runtime_cache, ttl_ms: ...` (default 300_000). 5 minutes bounds how long a stale entry can outlive a lost invalidation to a time an operator would not notice on a dashboard, and costs one recompute per view per 5 minutes. A size bound (c) needs a policy for which entries are cheap to lose and was not asked for.
- Retry: `RuntimeFactConsumer` keeps any fact whose invalidation failed and applies it again every window (the telemetry flush already did); the TTL is the backstop for what no retry reaches (a consumer restart loses the retry set).
- Consequence: a live dashboard is rebuilt at least every 5 minutes even when nothing changed; tests use `ttl_ms: 0` (expired at once), never a wait.

## DEC-R48b-2: commanding publish sites: a group when the site holds its group, `:all` otherwise (R48b, 2026-12-18)
- `ScopedReadUpdates.publish/4` (and `publish_result/5`) takes `{:group, id}` or `:all` for `:commanding_changed`; `publish/3` of a scoped event is `:all`. The message is `{event, org, mission, scope}` on the mission topic and on `...:group:<id>` or `...:group:*`; other events keep their 3-tuple.
- `{:group, id}`: group notes, group submission, decision, release (and its expiry), abort, the timeline settle, and the request-level sites that hold the request row (`ReleaseStore.claim`, `with_claim`, `Release.fail_closed`, `fail_refused_release`, `ReleaseResolution.resolve`), through `ScopedReadUpdates.group_scope(request.command_group_id)` (a request without a group is `:all`).
- `:all`: verifier outcomes, the expiry sweep and lane expiry, the activation participant and the two activation publishers (Fleet), `ReleaseStore.persist` and `RequestQueueStore.claim_for_release` (they hold an attempt or a queue entry, not the request's group), and `GroupAbort.cancel_request`. QA-4803 records what classifying them would take.
- A group's view depends on its own members only (their stage is each request's own latest entry, attempt and verifiers), so a release in another group's request does not change it.


## DEC-ORCH-23: R64 gathers the small server findings left by waves 5-7 (2026-12-18)
While the console nodes that wait on R50c (R52, R53, R57, R50d) cannot start, one slot takes the small, independent server findings the R nodes recorded, so MS2 measures them fixed instead of carrying them: **R64 (M)** = QA-4805 (bound the retried-invalidation set), QA-4803 (verifier outcomes and lane expiry publish their groups, one read per batch), QA-4804 (spacecraft join replies before the point catalog read), QA-6101 (stale groups by plane in SQL, a counted page like never-heard), QA-CPB01 (reconciler scans served by a partial index for the lost states, or woken by due time), QA-5601 (change-group craft refs carry SCID; the console shows it). Each with the strict-first scaling case where one applies.

## DEC-R50c-1: bounded plane and id pages stay for plane/contact facts; names and search for everything else
- Choice: Investigate's sisters ring reads `/fleet?plane=N&limit=200`; Alarms, the request Targets matrix and Compose read rows by id (`useFleetRows`, 100 an id read). No screen but Fleet and Now reads `/fleet/layout` or uses `useFleetRoster` (ast-grep rule `fleet-roster-outside-fleet-now`).
- Consequence for R50d: the `fleetReads` check allows `ids=`, `plane=`, `limit=1` and `/fleet/spacecraft/`. See QA-5003.

## DEC-R50c-2: two small server additions
- `GET /fleet` and `/fleet/ids` take `contact=1` (Fleet's In contact chip, server-side). The `scid:<n>` plug also resolves a `spacecraft_id` query parameter (alarms by SCID, in parallel with the row).

## DEC-R50c-3: screens lose what the fleet rows gave them
- Fleet: the stat strip shows the mission's counts when filtered, the title says "N of M"; the matrix hover names the craft, SCID and state only, and a profile filter does not dim cells (layout rows have no profile). Compose: the matrix selection is gone (add by search). Palette: a spacecraft row is name and SCID. Compose chips come from `/fleet/ids` (at most 2,000; more is refused with a callout).

## DEC-R50c-4: the screen-level a11y pass found what the harness could not
- ApCombobox's scrolling popup failed axe `scrollable-region-focusable` with 20 rows on Protocol. Fix in the kit: options and the popup get `tabindex="-1"` (still no tab stop, focus stays in the input).

## DEC-R50c-5: detail screens pass `focus` (R54)
- `useFleetSpacecraft` follows its own spacecraft's hints; `useFleetRows` follows the ids it holds. Fleet and Now stay aggregate.

## DEC-ORCH-24: R50c merged; its UX losses are restored, not accepted (2026-12-18)
R50c (`qa/nodes/R50c.md`) moved every screen off the whole-fleet read. DEC-R50c accepted four UX losses to get there: the Fleet stat strip shows mission-wide counts when filtered; the Fleet matrix hover shows name, SCID and state only and a profile filter no longer dims cells; Compose lost matrix selection; the palette shows only name and SCID. These are product regressions the user did not ask for, so they are findings to repair, not decisions: **QA-5005** (filtered counts: `/fleet` returns counts for the filter, which it already knows as `matched` by state), **QA-5006** (matrix: the layout row carries the profile id, so the filter dims client-side over the layout the matrix already has), **QA-5007** (Compose matrix selection over the layout plus `/fleet/ids` for the selection), **QA-5008** (palette rows: decide with the design language whether more is needed). They go to a node **R66** after R50d, before MS2. Also: R50c's e2e failures (`setup-spacecraft` mocks lack `telemetry` since R56, `settings` over budget under load, `shell` sign-out, BUG-R50c-2) go to R50d, which already touches the e2e/crawler layer, and BUG-ORCH-5 stays with R50d.

## DEC-R52-1: a long pass window is read in parallel time slices
- `GET /passes` is cursor-paged, and a cursor leads only to the next page, so the pages cannot be fetched at once. The first page carries the whole window's `counts.total`. When more than a page is left, the console cuts the window after the first page's last start into up to 8 equal time slices and walks each by its own cursor, all at once; a pass on a cut is kept once (by id). No server change (the first page's total is already there). Slices are equal in time, not in passes, so an uneven day can leave one slice with more pages; its walk is serial. A window of one page or less is unchanged (1 request).

## DEC-R52-2: plan passes are read 6 pages at a time
- The plan detail knows its pass total, so the offsets are known: `withAllPasses` reads them `PLAN_PASS_PARALLEL` = 6 at a time, in order. Serial depth is 1 + ceil(pages / 6). A server-provided total was not needed (it exists); the Gantt still draws the whole plan.

## DEC-R52-3: a live refresh reads one page and merges
- `usePagedQuery.refetch` reads the first page. The last of its rows that was already shown anchors it: older rows the page no longer lists are dropped, rows after the anchor are kept, the Load more cursor is kept. No shared row means the page replaces the list. A last page ends the list. BUG-ORCH-6 (no refetch while the first page loads) is unchanged.

## DEC-R64-1: the retried-invalidation set is bounded by widening, never by dropping (R64, 2026-12-18)
- Context: QA-4805: `RuntimeFactConsumer` kept every failed fact until it applied, so a cache that stayed down while facts arrived grew the set, and one fact could be retried as itself forever.
- Options: (a) cap and drop the oldest; (b) cap and escalate to a reset of the whole cache; (c) coalesce into a widened fact of the same kind. (a) leaves a stale entry the cache can still serve (the table is readable without its owner). (b) needs a new boundary the console has no resource for (`MissionChannel` maps each boundary to a resource) and announces nothing.
- Choice: (c). Exact facts are kept up to 64, each tried 10 times; past either, a fact is replaced by its widened form: the same struct (or `{:dashboard_version_changed, ...}`) naming only its organization and mission, applied through the same boundary, so it invalidates everything of that kind in the mission and is announced on the mission topic. Widened facts are kept until they apply; the set holds at most one per fact kind and mission. A fact whose widened form is already kept adds nothing.
- Consequence: the retry set is bounded by (fact kinds x missions), not by the facts that arrive; a cache that stays down still costs one call per kept entry per window, and the log line says so. The caps are options of the consumer (`max_retry_facts`, `max_retry_attempts`) so a test needs no 64 facts.

## DEC-R64-2: commanding publishers name the groups they touch through scopes, never a read per request (R64, 2026-12-18)
- `ScopedReadUpdates` scopes: `{:groups, ids}` (a change to the requests of several groups: the mission topic once and each group's topic) and `:ungrouped` (requests in no group: the mission topic only, no group view depends on it); `publish` and `publish_result` take a list of scopes (`scopes_of/1` turns group ids, `nil` for none, into it). The mission channel's hint for `{:groups, ids}` is `{:ids, ids}`; `:ungrouped` is unscoped, as before.
- `Cancellation.cancel/5` returns `scopes` from the rows it already locked, so the expiry sweep (`expire_due/1`, which now returns `%{{org, mission} => %{canceled, scopes}}`) and lane expiry (`expire_lane/4` returns `%{canceled, scopes}`) cost no read. Verifier outcomes read the groups of their requests once per mission batch (`Timeline.group_ids_of/3`, one statement however many requests), publish them, and settle those groups (`Timeline.settle_groups/3`; `settle_requests/3` is the two together).
- The remaining `:all` sites (an attempt, a queue entry, an activation) are QA-6401.

## DEC-R64-3: the stale issues are grouped by plane in SQL, from the receipts the read already holds (R64, 2026-12-18)
- `Spacecraft.grouped_by_plane/4` takes `{spacecraft_id, last_received_at}` for the stale craft (classified from the live receipts as before) and returns per plane its count, earliest receipt and the first page of ids, longest silent first: one statement, `unnest` of the ids joined to the fleet rows, a window over the plane, `row_number <= page`. The plane is `SpacecraftMetadata.integer/2`'s rule in SQL (the stored document is `{"value": ...}`; a whole number or a string of digits counts, anything else is no plane); a test compares the two on the same documents.
- `FleetStatus.freshness/3` returns `stale: [%{plane, count, since, ids}]`; `QueueSource` builds one issue per plane from it, as it does for never-heard. The scaling world has a `stale` option (every craft but the seeded one heard two hours ago, in one of two planes; the node's current-value store in memory, `attention_stale_scaling_test.exs`).

## DEC-R64-4: the reservation scans get a partial index; the 5 s poll stays (R64, 2026-12-18)
- Context: QA-CPB01: two scans per organization every 5 s read the mission's reservations that have not ended (or its lost-state rows) and return none.
- Options: (a) a partial index on `(organization_id, ends_at)` for `failed`, `canceled`, `rejected`; (b) wake the reconciler by the earliest `next_due_at` instead of polling. (b) needs every writer of a reservation (a booking, a provider event, a status write) to tell the poller its due time, or a min-due probe that is again a scan; it changes when work happens and the node's behaviour under a lost notification. The poll is also the safety net its moduledoc names.
- Choice: (a), migration `20261218006401`. Both predicates imply the index's (`lifecycle_state IN lost` and `lifecycle_state = 'failed'`), so the sweep reads the lost reservations that have not ended and the poll's failed arm reads the failed ones, and nothing else. Behaviour is unchanged (an index only); the poll keeps its cadence, and the other statement of the cycle (`list_closing_without`) is not part of this finding.
- Proof: `reservation_scans_plan_test.exs`: EXPLAIN (ANALYZE) of the two statements captured from the real calls on a synthetic mission (5,000 ended, 400 not ended and not lost, 100 failed that ended, 5 failed and 3 canceled that have not), in the test's transaction, with the index and with it dropped inside the transaction. With: `provider_reservations_lost_window_idx` used, 8 rows read, 3 discarded. Without: the state index used, the same answers, 200 rows discarded (100 per scan). The aged mission's plan (window index, 450 rows to 9) is in QA-CPB01.
## DEC-R50d-1: the crawl's `serialDepth` is graded on warm hops, and prepare reads the layout
- `serialDepth` on `ops.spacecraft[tab=*]` is the max over the warm hops (limit 1). A cold load adds the shell's boot chain (`/session`, `/counts`: depth 3 on every tab) that belongs to the anchor, the same reason `cls` is graded cold-only (DEC-D2b-1). The seven tabs hold QA-5002 entries at ceiling 2 for both personas; they go stale (fail) when a tab reaches depth 1.
- `fleetReads` allows `ids=`, `plane=`, `limit=1`, `/fleet/spacecraft/` and `/fleet/ids` (DEC-R50c-1); Fleet, Now and the routes that end on Now (`home`, `org.home`, `mission.home`) may read the rest. The `fleet:subscribe` frame check of R50 section 8 is not built: the probe sees Resource Timing, not socket frames, and the ast-grep rule `fleet-roster-outside-fleet-now` bans the subscription outside Fleet and Now at the source.
- `crawl-prepare` counts the fleet from `GET /fleet/layout` (the paged `/fleet` listed 50, not 500).


## DEC-ORCH-25: MS2 outcome; DOC proceeds with the misses listed as open (2026-12-19)
- MS2 (on the rebuilt snapshot `500-30-b7a361e84702`, with active alarm episodes after BUG-MS2-4) met every endpoint target on aged 500 (150 of 151), fresh 500 (137 of 137) and stress 1,000 (137 of 137), and the aged crawl at the median (0 of 194 over; AU2: 124 of 190). The only endpoint miss is the unpaged `/command-groups` (226.6 vs 150, QA-5501), which no console screen calls.
- No new R node is opened before landing. QA-5501, QA-5002 (depth chain on the spacecraft tabs), QA-MS201, QA-MS203, QA-MS205 and the stale AU2 entries in `known-aged.ts` go into DOC's "open findings left for later", with the 48 open and 37 suspected findings of `qa/measurements/MS2/findings-status.md`.

## DEC-T5-1: the aged-history builder is exempt from the dev-seed guard by rule, narrowed and pinned (TRIAGE5, 2026-12-19)
- Context: QA-MS201. The guard (#250, the user's ruling of 2026-11-26) stops dev seeds from writing a decision or approval row themselves, because a seed that forges an approval is a bypass of a control. `dev/aged/build.exs:18-20` COPYs `command_approvals`, `provider_change_approvals` and `mission_config_revisions` rows for 30 days of past history: 5 million rows cannot go through the public domain functions, and the builder decides nothing, it fabricates a past for the QA instruments. The test carries three strict known entries (`dev_seed_guard_test.exs:27-31`).
- Options: (a) keep three strict entries forever; (b) make the builder write through the domain functions; (c) exempt the builder by a rule the test enforces.
- Choice: (c). The seed rule stays as written for every seed and the chaos lab. The exemption is a rule, not a list of findings: only `dev/aged/` is exempt, only the three decision tables the builder writes are allowed there (a fourth fails the test), and the builder runs only through `dev/stack aged build` against the stack's own database. (a) leaves a standing "known finding" nobody can fix; (b) is the history's size problem (hours instead of seconds) and changes what is being measured.
- Consequence: R75 changes `dev_seed_guard_test.exs` and deletes `@known`. This narrows a user ruling; the user can veto it, in which case R75 is dropped and the three entries stay.

## DEC-T5-2: speed the a11y tests up; no budget is raised (TRIAGE5, 2026-12-19)
- Context: QA-MS205. Three a11y project walls are over budget (51/50, 44/40, 40/40 s) and eight `Setup spacecraft` a11y tests run 5.2 to 7.0 s against 5 s warn and 8 s fail. The user prefers fast tests and does not want a slower budget.
- Choice: speed up. R102 first attributes the time from the Playwright JSON (ready wait, axe, keyboard walk, a second open of the screen), then removes the cost, for example a keyboard walk bounded for a long directory by landmarks rather than stops, or one open instead of two. `targets.json` `wall_s` and `per_test_s` do not change, and no axe rule or keyboard assertion is weakened.
- Consequence: the budget stays the arbiter. If the cost is the page itself (a 500-row directory), R95 (windowed tables) is the fix and R102 waits for it.

## DEC-T5-3: no new table or projection is built in this phase (TRIAGE5, 2026-12-19)
- Context: the user asked which fleet-wide reads can only be fixed by a projection or a new table, and whether they are worth it under "500 spacecraft is the floor". Read against today's code, none needs one:
  - QA-5001 (`GET /fleet` lists every row): the state rule lives in Elixir over the runtime's live facts (DEC-R47-2); the fix passes the facts to one statement as an `unnest` join and reads the page. Worth it: it is the last fleet strict entry, and `/fleet` is 165.1 ms aged at 500 against 250 (MS2), so it will not hold at 1,000.
  - QA-4203 (heard count): one statement (`EXISTS` against the directory view). Worth it, small.
  - QA-4502 (operational events by spacecraft): a stored generated column and an index on `platform.operational_events`, a schema change not a table. Worth it only if its plan test shows the scan reads many times what it returns; otherwise rejected.
  - QA-2318 totals (a maintained counter): not built. It is rejected unless R77's test shows the statement rows grow with resolved alarm states.
  - QA-2312 (organization audit): the projection already exists; the GET stops building it and a task refreshes it.
  - QA-5003 and QA-5201: server joins and a SQL predicate, not projections.
- Rule: a new table or projection is justified only when no statement over the existing tables reads rows proportional to the page, and the aged measurement at 500 is over half of its target. An R node that concludes it needs one stops at DESIGN and the user decides.
- Consequence: no node carries a table. R87 carries one Platform migration (a generated column and an index), which is why it has a design first.

## DEC-T5-4: the records follow the code; all QA-2010 to QA-2017 crawl entries go (TRIAGE5, 2026-12-19)
- Context: MS2's status list is the first sentence of each AUDIT `Status:` line, and many R nodes never updated theirs (QA-1301, 3001, 3501, 2108, 2109, 2202, 2203, 2212 to 2215, 4802 and others are fixed; QA-4802's and QA-5801's fixed lines sit under other findings, `AUDIT.md:1334,1403`). `known-aged.ts` carries 358 rows for QA-2010 to QA-2017, all `intermittent`, though the DOC note names only QA-2010 and QA-2011.
- Choice: the code and the tests decide a finding's state, not the old line. R72 updates the AUDIT Status line of every no-work finding of `qa/TRIAGE5.md`, moves the two misplaced lines, and removes all QA-2010 to QA-2017 rows (QA-2012 to 2017 are `fixed`, `does not hold (CPA)` or `not reproduced (CPA)` in MS2), deleting `known-aged.ts` and its import.
- Consequence: a visit that offends on the aged mission at MS3 is a new finding, not a re-added entry. The aged QA-5002 entries stay until R94.

## DEC-T5-5: a duplicate name is a warning in the stage dry run, a duplicate SCID an error (TRIAGE5, 2026-12-19)
- Context: QA-5004. R50c removed the browser's name check against the mission because the console no longer holds the fleet. The server never checked names: the unique index is on the SCID (`apps/cadence_fleet/priv/repo/fleet/baseline.sql:1359`), `display_name` has only a cursor index, and operators tell craft apart by Name + SCID (CLAUDE.md, UI rule 5).
- Choice: the stage dry run answers, for the whole mission and not the first page: a `name_exists` warning (the existing craft's Name and SCID) and an error for a SCID in use. A warning does not block staging, since a name is not an identity.
- Consequence: R70 adds a check item the console decodes (design first) and the Add review step lists it as Name + SCID rows.

## DEC-R70-1: the name warning's words (R70, 2026-12-19)
- Context: QA-5004, DEC-T5-5. The warning is a non-blocking HOLD (`spacecraft_name_exists`) in the dry run's compatibility check; the coordinator left the words to R70.
- Choice: "Another spacecraft in this mission is named VEGA-12 (SCID 1023)." An archived craft adds "(archived)"; a craft of the same change set reads "in this change set". Names match ignoring case and surrounding space, against the mission as it will be after the set. One acknowledgement covers a whole batch. A repeated name inside a pasted manifest is the same HOLD, not a Stage blocker, so `checkClashes` no longer reports it.
- Consequence: no index (the read is one statement over one mission's rows, constant in the number of names: `name_holds_test.exs`); add `lower(btrim(display_name))` per mission only if an aged measurement shows the scan.

## DEC-R71-1: a decided configuration request's craft use the groups' ref (R71, 2026-12-19)
- Context: QA-6403. `ConfigurationChanges.reviewed/2` built its own `{id, name}` shape and dropped the SCID the directory read had returned; CLAUDE.md rule 5 wants Name + SCID on every target row.
- Choice: `spacecraft` is `[{spacecraft_id, name, scid}]`, built by the same `ref/2` as the change groups and the names page; the key `id` is gone (no compatibility shape). The console's `detailReader` reads `spacecraft` and `spacecraft_total` as required and nullable: the server always sends both keys, with null for a request of another kind or whose review cannot be read. There is no state where the server omits them, so neither is optional.
- Consequence: no new statement (one batched directory read, at most 100 ids). No screen shows the list yet; when one does, the SCID is there.
## DEC-R73-1: Fleet orders by ranks the caller passes; names fold by ICU (R73, 2026-12-19)
- Context: QA-5001, DEC-T5-3. The state of a spacecraft is judged in Elixir from live facts (DEC-R47-2); Fleet owns the roster.
- Choice: Workspace judges each spacecraft with a fact once and passes `(id, rank, violating, fresh, received_at)` and the ids in contact as arrays; Fleet's one statement (`FleetPage`) joins them to the active rows (no fact: rank 3, never heard), orders by `(rank, violating desc, scid nulls last, id)`, filters, counts (mission and filter, from one scan) and cuts the page by a row-value keyset. The name filter lowers the name with `lower(display_name COLLATE "und-x-icu")`: `lower/1` alone folds ASCII only in a `C` database (the parity test with a non-ASCII name failed), and the text asked for is lowered by `String.downcase/1`. The layout is one statement that reads only the three metadata values the matrix draws, and it returns the whole fleet by design.
- Consequence: no table, no index (the sort key is a live fact, so no index serves it). The statement scans the mission's active rows inside Postgres (500 rows, 63 buffers, 5 ms execution on a scratch fixture); the rows it returns are the page's. ICU collations are required in the database (`und-x-icu`).


## DEC-R77-1: a plane is found by one Fleet statement over the active rows (R77, 2026-12-19)
- Context: QA-2318 (plane part), QA-4501. The alarm list and the event log listed the roster and read each craft's metadata to find a plane.
- Choice: `Spacecraft.ids_in_plane/3` is one statement on the active rows with the same SQL reading of `metadata.plane` as `grouped_by_plane/4` (whole number or digit string, else none). Both callers use it; an empty plane matches nothing.
- Consequence: no index (the mission's active rows are one partition scan, as the fleet page's). The alarm totals half of QA-2318 is rejected: its test shows no growth with resolved states.
## DEC-R78-1: a preview's route tiles read route ids in SQL; they stay one row per usable route (R78, 2026-12-19)
- Context: QA-2005, QA-2113, QA-4201, QA-4202. The preview's outcome (`ChangeSetOutcome`) took before and after snapshots that listed the active roster to filter the routes in Elixir.
- Choice: the spacecraft tile is `Spacecraft.count_mission_spacecraft/2`; the routes are `Comms.usable_route_ids/2`, one statement joining the usable rules to the active fleet. The ids stay because the tile reports routes added and removed, which needs the two sets. The rows are the routes (one per routed craft by design), not the roster; a set that moves no route still reads them.
- Consequence: the roster is read by no preview. Readiness' two configured-craft checks (catalog convergence, telemetry without a managed endpoint) are one statement each and answer with the exceptions only.

## DEC-R81-1: both findings are real; one migration, one batched read (R81, 2026-12-19)
- Context: QA-2208 (suspected, expected rejected), QA-2209. The plan test showed the Commands list reading 1,900 of 2,000 groups for a page of 25 (top-N sort over the mission), and the expired source reading every one of 4,000 events.
- Choice: migration `20261219810001` adds `(organization_id, mission_id, requested_at, command_group_id)` on groups and `(organization_id, mission_id, kind, at)` on group events. `ExpiredGroupAttention.items/2` reads its groups with `CommandGroups.fetch_many/3` (one statement).
- Consequence: the list's plan stops after the page; the action queue's statements no longer grow with expired groups. The text search stays a substring match over JSON documents (no index can serve it).


## DEC-R76-1: the fleet directory also carries the profile pin and the plane (R76, 2026-12-19)
- Context: QA-1902, QA-4101. Contact planning resolved a template's target by listing the whole roster and matching in Elixir.
- Choice: widen `fleet.fleet_spacecraft_directory` (migration `20261219760001`) with `spacecraft_type_id` and `plane`, instead of a second view: the directory is the one cross-schema read (CLAUDE.md), and "which craft the mission flies, of which profile and plane" belongs to it. Contact planning resolves targets in its own statements (`TemplateTargets.Reads`, `DayDemand`) joined to the view; counts, grouped counts, membership and ids come back, never the roster. `SpacecraftRef` is unchanged.
- Consequence: no table or index. The pure resolvers (`select`, `resolve_in`, `candidates`, `excluded_outside`) are gone.

## DEC-R76-2: a plane target matches by Fleet's integer plane (R76, 2026-12-19)
- Choice: the view's `plane` is the same reading as `ids_in_plane/3` and `grouped_by_plane/4` (whole number or digit string, else none; a float or text matches nothing). A pin test (`directory_test.exs`) compares the view with `ids_in_plane/3`.
- Consequence: the plane expression still exists in `spacecraft_store.ex` (`@plane_sql`), `fleet_page.ex` and the view. Follow-up: have those two read the view's column.
## DEC-R79-1: the transaction owner announces a commanding change with the groups it touched; `group_scope(nil)` is `:ungrouped` (R79, 2026-12-19)
- Primitives that run inside the owner's transaction (`ReleaseStore.persist/2`, `RequestQueueStore.claim_for_release/2`) do not publish; they were no-ops in production (publishing is off inside a transaction) and `:all` when called alone. `ReleaseStore.claim/4` announces `group_scope(request.command_group_id)`.
- `ScopedReadUpdates.group_scope(nil)` is `:ungrouped` (a request in no group: no group view depends on it), not `:all`.
- `GroupAbort.cancel_request/4` publishes the `scopes` `Cancellation.cancel/5` returns (no read); `ActivationParticipant.after_activation/3` reads the canceled requests' groups once (`Timeline.group_ids_of/3`), publishes `scopes_of/1` and settles those groups (the same single read the settle already did).
- No `publish` of `:all` remains for a commanding change.

## DEC-R79-2: a Fleet activation publishes `:ungrouped` (R79, 2026-12-19)
- Fleet cannot name groups (ADR-026) and an activation touches no request. No command-group view reads the active generation (only `Queue.ActiveBasis`, for authoring and release), so only the mission topic (the mission channel's `commanding` resource) needs the wake. Rejected: dropping Fleet's publish (a non-change-set activation has no participant stage and the mission channel would miss it); a `Contracts` callback whose answer is "none".
- Correct only while no group view reads the active generation; a view that starts to must name its group. Comment at `ActivationGenerations.announce_commanding/1`; `publish_scope_test.exs`.
## DEC-R80-1: a group "waits on a pass" while a member is still queued (R80, 2026-12-19)
- Context: QA-5501. Contacts and a pass's Uplink list read up to 100 groups with delivery progress through the Commands list, to keep those with `finished !== true` and a pass.
- Choice: `GET /command-groups/waiting` lists the queued groups with a member still `queued` (one statement, `Waiting.queued_groups/3`), each under its first target's pass (`PassUplink.for_groups`), with `unplaced` for a group with no pass, at most 100 newest, `meta {groups, more}`. `approval_pending` is not listed (it never had an `uplink`). The screens say "N cmds still queued". The Commands list's default `limit` is 25 and `fetchGroups` requires a limit; the phone search uses the list's `q=` page, `ContactRelease` the waiting read.
- Consequence: a group whose members are all released but not yet verified no longer shows on the pass (it is not waiting on it). `Rows.list` and `CommandGroupViews.list/4` stay: `CommandCounts`, `SpacecraftPasses` (workspace, `states: [:queued]` with progress) and tests call them.

## DEC-R84-1: Re-plan reads lost bookings by `states`, not `attention` (R84, 2026-12-19)
- TRIAGE5's text for R84 gave `attention=open` to both Plan and Re-plan. Re-plan's filter is the reservation state (rejected, failed, canceled, unknown), which `GET /passes` already filters in SQL (`states`); a lost booking need not carry attention. Re-plan therefore sends `states=` over the plan window, and the bookings that cover a lost one are read by the new `ids` filter (at most 100, the diff's `covered_by`), not by the window.
- Plan sends `attention=open` and reads one page of 100 with the server total (`counts.total`); the callout says in words, with `formatCount`, when the total exceeds the rows listed.

## DEC-R84-2: attention is a key set from Attention, not a Contacts column (R84, 2026-12-19)
- Attention has no tables, so `Passes.page` cannot hold a `has_attention` predicate. `Issues.pass_keys/3` returns the reservation and scheduled-contact ids of the open or acknowledged issues of the pass-attached sources (`pass_issues/1` when a source has one, else `issues/1`; the controller excludes `uplink_blocked`, which is not a pass's attention). The controller passes the ids to `Passes.page` as plain lists (`keys`), applied as `= ANY` over `provider_reservation_id` and `scheduled_contact_id` in rows, counts and cursor. An empty key set asks no query.
- The cursor basis carries a `keys_tag` (`:attention` or `{:ids, ids}`), not the key set, so a new item mid-walk does not invalidate the cursor.
- Proof that `pass_keys` follows open items, not pass history: `contact_reads_scaling_test.exs` "attention=open (R84)" at 4 vs 40 closed passes and 4 vs 40 spacecraft, 2 open items each; every pass-attached source passes (none reads history).

## DEC-R86-1: WITHDRAWN by DEC-R86-2: the receipt axis bounds `observed_at` with a lag and a skew (R86, 2026-12-19)
- QuestDB prunes partitions only by a bound on the designated timestamp (`observed_at`). A receipt window `[from, to]` now adds `observed_at >= from - 72 h` and `observed_at <= to + 5 min` (`ObservationReader.envelope/3`, used by the raw read, the receipt-axis aggregate and `ObservationPage`). Config `:cadence_telemetry, :receipt_envelope` (`max_lag_ms`, `clock_skew_ms`) overrides. A one-sided window gets one side; a read that names its own `observed_at` bounds keeps them.
- Consequence: a sample generated more than 72 h before it was received (a late dump, a backfill) is not found by a receipt-axis window; the generation axis finds it. Rejected: no lower bound (no pruning of the old side); a per-row lag column (a schema change for a read optimisation).

## DEC-R86-2: receipt-axis reads stay exact and unpruned until the MS3 trigger (R86, 2026-12-19)
- A fixed lag envelope (DEC-R86-1) makes a store-and-forward dump with old samples vanish from "what we received between T0 and T1"; correctness comes before pruning. Option B is approved: no envelope, no new table. QA-2309 stays open: cost grows with history (30 days of one point's rows), under target (AU1 aged p95: observations 26.7 ms, history 18.2 ms).
- Option A (an exact per-(mission, receipt hour) floor of `min/max observed_at`, a QuestDB table written first in the ingest body) is designed in `qa/nodes/R86-design.md` and is built only if, on the aged 30-partition snapshot at MS3, the receipt-axis page or aggregate p95 (n=30) is above target or grew more than 2x between the 15-day and 30-day snapshots.
## DEC-R83-1: the pass review cursor is a keyset that carries the span's counts (R83, 2026-12-19)
- Choice: `next_cursor` is an opaque url-safe base64 JSON of `[planned_aos, provider_reservation_id, total, disputable]`; the next page reads rows after that key (`planned_aos < a or (planned_aos = a and id > b)`) and the `total` and `disputable` the first page counted come back unchanged, so the console's `ReviewRows` decoder is untouched. A cursor that does not decode is `invalid_params` on `cursor`. Rejected: counting on every page (the finding); dropping `total` from later pages (a decoder change).
- Consequence: `total` is the count at the first page; rows settled between pages are not counted. The page reads `limit + 1` rows to know whether another page exists, not `offset + length < total`.
- Holder: `realized_contacts_path_documents_idx` (GIN, `jsonb_path_ops`) answers `path_documents @> {items:[{provider_bindings:[{provider_binding_id: id}]}]}`.

## DEC-R87-1: the event log reads a spacecraft by index probe over generated columns (R87, 2026-12-19)
- Context: QA-4502. A spacecraft's operational events were found by a JSON COALESCE evaluated on each row of the window, and the time order (`COALESCE(effective_at, occurred_at)`) had no index.
- Choice: four stored generated columns on `platform.operational_events` (`timeline_at`, `stamped_spacecraft_id`, `stamped_endpoint_ref`, `stamped_endpoint_refs`), no writer change, no table or projection (DEC-T5-3), indexes that lead with `timeline_at`. `EventQuery` takes `spacecraft_probe: {ids, endpoint_refs}`: one ordered `LIMIT` probe per spacecraft and per endpoint, plus one for listed endpoints (disjoint from the others), their event ids unioned and the page cut from them. A first design, one OR predicate, was planned as a bitmap OR and a sort over every match of the craft; the probes read `limit` per craft.
- Consequence: a plane of k craft is k probes (parameters and plan size grow with k, not with events). `operational_events_scope_time_idx` stays (density, replay and retention order by `occurred_at`); it may be unused for the timeline now.

## DEC-R87-2: the severity floor and raw-kind prefixes are SQL supersets; the Elixir rule stays exact (R87, 2026-12-19)
- The severity a row shows depends on its sentence and a status held in JSON, so SQL narrows by the stored severity and `EventSentences.caution_kinds/0` and the page applies the exact rule to the rows read. Statuses and calm sentences only lower a severity, so no row the exact rule keeps is dropped. A test counts the `:caution` sentences so a new one cannot be missed. Prefixes are `LIKE` patterns with `\`, `%` and `_` escaped.

## DEC-R87-3: `Entry.new/2` never needs an atom to exist (R87, 2026-12-19)
- `source_record_kind`, `category`, `severity` and `subject_kind` become an atom only when it exists; otherwise the string is kept and the mission event id is built from it. The source record kinds are an open set (about thirty, from many areas), so a closed list in `Entry` was rejected in favour of the existing-atom rule `kind` already follows.
## DEC-R85-1: the view mode is decided by the summary, and a failed view does not retry (R85, 2026-12-19)
`DashboardPage.load/4` reads the dashboard summary once (404 when missing or archived), returns it in the view, and loads `:view` when the dashboard has a published version, `:edit` when it has none (a legacy dashboard, authors only). A published dashboard whose view fails answers `dashboard_unavailable`; it no longer falls back to an author's draft or resolves twice. The controller reads no summary of its own, so a bad `from`/`to` on an unknown dashboard now answers 422, not 404.

## DEC-R85-2: a source request's watermark is read once, and from the ingest's status when it has one (R85, 2026-12-19)
`SourceRegistry` reads the durable `SourceWatermarks` status once per facts or resolve; when its confidence is authoritative or best effort the adapter is told `durable_watermark?: true` and does not scan the store (the status replaces the adapter's watermark anyway). Otherwise the executor passes the facts' watermark to the resolve of a miss as `known_watermark` (matched by request id and binding id), so a miss scans once, not twice.

## DEC-R88-1: the organization audit read never builds; a supervised refresher does (R88, 2026-12-19)
`OrganizationAudit.list/2` reads `built_at` and one page of the projection and writes nothing. When the entries were never built or are older than the bound (`:organization_audit_ttl_ms`, 5 s) it asks `OrganizationAudit.Refresher` for a build and answers at once; at most one build per organization is in flight, a request during a build is dropped. The response carries `data.built_at` (null until the first build ends, with no events), and the console words it: "As of <time>Z", or "being built" (never an empty log shown as nominal). The page also names its missions with one statement over the page's mission ids, not the organization's mission list. Rejected: keeping the rebuild in the GET but cheaper (still a write in a read); a new table (DEC-T5-3). Tests use `Refresher.refresh_now/1` (config `:organization_audit_refresh, :manual` stops requests from starting builds).

## DEC-R88-2: no fact-driven trigger yet; the bound is the only trigger (R88, 2026-12-19)
The coordinator asked for a debounced refresh on audited writes, with the bound as the backstop. The sources have no fact to hang it on: the 15 sources read the records of 8 areas, and the read-update notices are per mission and per event (`ScopedReadUpdates`, no organization topic; the access, account and platform sources publish none). A trigger would need each owner to publish an organization-level "audited" fact, which is the follow-up the projection's moduledoc names. **Read-your-writes: met (R108d, DEC-R108d-1)**: superseded by DEC-R108c-1, every audited write in every area now publishes, and `audit_read_your_writes_test.exs` shows an invitation and a settings change in the log within 1 s. Until then an action shows within the bound plus one build (about 5 s plus the build), and the page says "as of". The refresh itself still reads each source once per mission: QA-8801.


## DEC-R92-1: the spacecraft channel no longer pushes `points:catalog` (R92, 2026-12-19)
The `points:catalog` push (units and types of the selection, R64) and the `points:set` reply's points are removed. A grep of `frontend/` (console, apogee-ui, e2e) found no reader of either: `tail.ts` ignores the reply and listens only for `points`. A push nobody reads still costs a read of the mission's point catalog on every join and selection change, and the console is the only UI, so it goes rather than moving to a push (the design's first form). `points:set` replies `{:ok, {}}`; its work is the new `:set` channel cost step (`RequestCost.channel(:set, ...)`). A screen that needs units or types reads them through the telemetry points endpoints. `SpacecraftLive.points/3` stays (Commanding's verifier series uses it).
## DEC-R93-1: run progress is a new `data_source_runs` hint, announced by Platform's `Jobs.Contracts.Changed` and addressed by Data Connections (R93, 2026-12-19)
`Platform.Jobs` publishes `Jobs.Contracts.Changed{job}` on the EventBus after each committed change of a job's state (enqueue, claim, complete, fail, retry, requeue, restart recovery), never inside the claim transaction; one publish, no read, 1 to 2 us with no subscriber (`jobs/changed_test.exs`). `DataSourceOperations.RunProgress` (supervised by Data Connections) keeps the two run job types, takes the organization from the job payload and publishes `ScopedReadUpdates` `:data_source_runs_changed`, which the mission channel pushes as the unscoped resource `data_source_runs`. The source screen subscribes to it for its detail alone and no longer polls; with the live connection down and a run active it says the state may be old. Rejected: reusing `data_sources` (wakes Readiness, the list and the bindings for a run step); a per-source scope (more decoder and focus code for a few sources); publishing from the Data Connections call sites (misses the claim, a worker crash and recovery); polling with backoff. Found on the way: both run read models turned a missing `organization_id` into the string "nil" (`text_or_nil(nil)` matched the atom clause); fixed.

## DEC-R93-2: Readiness stays one aggregate read, subscribed to the resources its cards come from (R93, 2026-12-19)
Readiness is one read over six areas (`Readiness.facts/3`); splitting it by area was rejected (six reads cost more than one at the 5 s window). Its subscriptions were incomplete: the stations card (`GroundStations.list_ground_stations`) and the apps card (activation state) changed with no hint to the screen, so it could show stale data as current (UI rule 4). It now follows `stations` and `activations` besides `spacecraft, catalog, data_sources, settings, limits`; it does not follow `data_source_runs`. The queue cache (`readiness/queue_cache.ex`) also invalidates on `configuration_changed` and `providers_changed`, which the screen does not follow: left as a watch item (the comms card), not changed here.
## DEC-R91-1: the ledger is read a page at a time, by the key each screen shows (R91, 2026-12-19)
A revision's entries page by `position` (`limit`, `after`; `entry_total`, `next_after`), a comparison pages by entity `(kind, entity_id)` (`after` is `kind:entity_id`; one grouped statement returns the revisions and only the first `before` and last `after` document of each entity; an entity whose two ends are equal is left out in SQL), an entity's history pages by revision number (`limit`, `before`; `next_before`). Index `(revision_id, position)` replaces `(revision_id)`; compare needed none (EXPLAIN on 100,000 entries: an index scan on the entity index feeding a streaming `GroupAggregate`, no sort). `Spacecraft` configuration's "recent revisions" read the craft's own entries in SQL instead of five whole revisions. Rejected: offset paging (the ledger is appended to while read), a cap with no cursor (the rollout revision must stay reachable), folding in the console, a new table (DEC-T5-3). `Rollback` still reads its whole range, by design.
## DEC-R98-1: a list past its cap is cut with its count, never failed (R98, 2026-12-19)
`d.cut(read, max, label)` reads the first `max` items and keeps the count of the rest; `d.omittedOf(list)` returns it. The list stays a plain array so readers of items change nothing; the count lives in a WeakMap keyed by the array. A screen that shows the list says "first N of M" (Admin Runtime); a message that counts from it says "at least N" (approval refusals). Rejected: a `{items, omitted}` wrapper (changes every consumer, and R95 is editing the list screens), and `capped` alone (a console.warn is a silent truncation to the operator). Readers whose caps are small vocabularies or server-paged ceilings stay `array`.

## DEC-R94-1: the crawl's depth limit stays 1; the aged data dependency is a finding (R94)
- The Spacecraft detail tabs read by `scid:<n>` beside the one-row read (the server's `SpacecraftRef` plug resolves it; no API change). `SpacecraftLocator` (`SpacecraftId | ScidRef`) is the console type for such a read; a live subscription or a link that needs the id waits for the row (`spacecraftIdOf`, `focusIds`).
- The coordinator ruled against relaxing `DETAIL_SERIAL_DEPTH` for the aged Investigate and History tabs: the alarm read before the point's history is a real cost, so it is QA-9401 with four strict aged entries at ceiling 2 that a later node removes. If the crawl shows Telemetry's pinned-point history at depth 2, it joins QA-9401 the same way.

## DEC-R103-1: the requirements list sorts by a stored `current_version_at` and pages by keyset (R103, 2026-12-19)
The list order (when each requirement's current version was made) was a column of another table, so a page sorted the mission's requirements and deeper pages paid the OFFSET. `contact_requirements.current_version_at` is stored beside `current_version`, written by every writer of it (create, a new version, the materialised batch), unchanged by close and cancel, and indexed with the id. `GET /contact-planning/requirements` takes `after` and answers `next_cursor`; `page` and `next_page` are gone. The tie-break is `id desc`, so the keyset is one row comparison. A cursor is the time and id of the last row, opaque to the console, which keeps a stack of them for Newer.

## DEC-R103-2: a plan read passes down what it has read (R103, 2026-12-19)
`plan_with_records` reads the station index and the approved version's execution items once and carries them in `records` (`stations`, `execution`); the helpers take them as options and read only when called without them. The state of the plan shown is derived from those items (`plan_state/5` with `items:`), and the plan lists get their states from `Planner.plan_states/4` (one statement for the executing rows) inside `ContactPlanOverview.list/3`, so the controllers no longer map a read per row.

## DEC-R96-1: the day's plan is chosen once, on the server (R96, 2026-12-19)

`GET /contact-plans/current?day=` returns the plan the day opens (`{plan: null}` for none), so the console reads it beside the day's plans. `plan_of_day/1` is the only copy of the rule; the console's `planOfDay`, `currentPlan` and `dayPlans` are deleted (the lifecycle callouts never used them; only `planView` and `usePlanDay` did). Rejected: a `current_plan_id` in the plans list (still two round trips), the plan detail embedded in the list (every progress refetch would resend it), `current` as an id on `/:plan_id`.

## DEC-R95-1: windowing stays opt-in; `virtual.above` keeps short tables plain (R95, 2026-12-19)
`ApTable` windows only with `virtual` and a fixed `rowHeight`, and most tables have cells that wrap, so a kit default would clip them. `virtual.above` (default 0) makes a table of that many rows or fewer render plainly, with no spacers or `aria-rowcount`; the five fleet-sized tables, People and the alarm table use 100. Cells that would wrap are cut with CSS, so their full text stays in the DOM, and carry the whole sentence on `title`. Fixed heights are estimates from the cell styles (no browser run): a row taller than its height only shifts the spacers, it does not clip.

## DEC-R95-2: a profile's overrides are a page of their own (R95, 2026-12-19)
`GET /missions/:mission_id/profiles/:profile_id/overrides` (cursor by name, spacecraft id, path; `spacecraft_id` filter; `meta.total`) reads them in one statement joined to the fleet (`Overrides.page_for_profile/4`), and the ledger "since rN" only for the page's spacecraft. The profile detail drops `overrides` and sends `override_count` and each field's `overridden_by` from one grouped count by path. The Add override form asks the page endpoint for the chosen craft's overrides and holds Stage until it has them, so nothing is replaced unseen. Rejected: windowing the whole 5,000-row array on the client (the detail read would stay as big as the fleet).

## DEC-R95-3: Runtime gets no cursor or windowing (R95, 2026-12-19)
Its rows grow with tenants and missions, not craft, and the sort-per-render finding did not reproduce (`runtimeSort.test.ts` passes on today's code). The screen is unchanged and the test stays as a guard.


## DEC-R105-1: R105 is split; the source diffs once now, the incremental source waits for a measurement (R105, 2026-12-19)
R105a (built): `FleetSource` still reads the fleet once per push (`FleetStatus.load/3`, at most once a second, shared by every viewer) but now diffs it once (`FleetSource.Model`) and sends every channel the same delta `{epoch, version, from, changed, heard, removed, envelope, tick}`. A channel keeps `{epoch, version, seq}` and no rows; a gap or another epoch is answered with a full snapshot at `seq: 1` (also after a source restart, where it used to continue the seq). The per-socket diff over the whole fleet is gone (per-viewer cost was O(fleet) x viewers). R105b (deferred, design in `qa/nodes/R105-design.md`): the incremental source with id-scoped reads and drift healing. It is built only if MS3 measures the source's once-a-second rebuild over budget at 500 or 1,000 craft. The scoped `contacts_changed` and `spacecraft_configuration_changed` events are not added by R105a.
## DEC-R97-1: alarm episodes carry plane and contact, composed in Workspace; contact refreshes on refetch (R97, 2026-12-19)
The Alarms screen reads `GET /alarm-episodes`, so that is where the facts go. `Telemetry.AlarmEpisodes` already named each episode's craft (one bounded fleet batch per 100 ids); it adds `plane` (`SpacecraftMetadata.integer/2`, Fleet's rule) and gives `summary.latest_change` its craft. Telemetry may not read Contacts, so the controller calls `Workspace.AlarmPage`, which decorates the page's craft with `in_contact` and `next_aos_at` from `ReservationContactSummary.for_spacecraft/4` (one statement keyed by the page's ids, the predicates of `contact_summary/3`; `tracked?` false gives null facts). Rejected: a Telemetry-to-Contacts behaviour, a Telemetry join into Contacts' tables, and moving the state rule. The alarms queries follow `alarms` (and `limits`), not `contacts`, so a booking change reaches the Next contact column on the next refetch, as the fleet row's did; a `contacts` topic was not added here. The `/alarms` endpoint (sisters, `GET /alarms?plane=`) is unchanged.

## DEC-R97-2: targets carry placement from the Fleet batch read, not a new view column (R97, 2026-12-19)
The design added `slot` and `mean_anomaly_deg` to the directory view. Building it, `CommandGroupViews.Members.targets/4` already holds the page's ids and `Spacecraft.fetch_spacecrafts/3` (the batch Telemetry uses) returns the metadata `SpacecraftMetadata.integer/2` and `phase_deg/1` read, so plane, slot and phase come from Fleet's one rule with no migration and no second SQL copy of it. One statement per 100 targets of the page. The approved migration is not needed and was not written.

## DEC-R97-3: Compose and the Sisters ring keep their bounded fleet reads (R97, 2026-12-19)
Accepted as the coordinator ruled: Compose (a filter result of at most 2,000 ids and their rows by id) and the ring (one plane page, at most 200 craft). Sister rows still come from `/alarms?plane=` plus the plane page; they were not moved onto the episode read because `/alarms` is a different endpoint from the one this node enriched.

## DEC-R108a-1: audit sources answer for all of an organization's missions at once (R108a, 2026-12-19)
`Contribution.Audit.Source` scopes are `{:missions, ids}` or `:organization` (no per-mission form). A source answers `{:missions, ids}` with a fixed number of statements and every event carries `mission_id` (`Event.new/5` takes `mission_id:`); `Sources.collect/2` turns it into the mission ref, the position and the key, so keys, order and wording are the ones the per-mission reads gave (golden dump `apps/cadence/test/fixtures/organization_audit_golden.exs`, taken before the change). An event without a `mission_id` raises; one for a mission the organization no longer lists is dropped. `since` is a SQL filter in every source touched (revisions `applied_at`, model decisions `approved_at/rejected_at`, settings `inserted_at` plus every migration revision, dashboard lifecycle `occurred_at`, config audit `occurred_at`, platform `occurred_at`, provider audit `recorded_at`, account events `occurred_at`, access rows by `updated_at`: every change to an invitation or membership moves it). Two read behaviours differ from the per-mission code on purpose: the revision read no longer creates a mission's r1 baseline as a side effect of a read, and the dashboard configuration audit no longer stops at 200 lines per mission (a source holds every entry). The six sources R108b converts (Commanding, Telemetry, ContactPlanning x2, Contacts, DataConnections) loop over the missions inside the source until then, so the build stays a known finding (QA-8801, 41 statements at 2 missions, 221 at 20).

## DEC-R108c-1: an audited write publishes `Platform.Audited`; a debounced trigger starts the build; a request during a build is kept (R108c, 2026-12-19)
Supersedes DEC-R88-2's "the bound is the only trigger". `Cadence.Platform.Audited` (`%{organization_id, kind, mission_id | nil}`, no event text) is published on the EventBus after the write; Platform owns it and `Audited.kinds/0` (`OrganizationAudit.kinds/0` is deleted; the controller's `kinds` filter reads `Audited.kinds/0`). Areas publish, Workspace subscribes (`OrganizationAudit.Trigger`), and no area names Workspace. The Trigger debounces per organization: 300 ms trailing, 1 s cap from the first fact (`:organization_audit_debounce_ms`, `:organization_audit_max_wait_ms`), then `Refresher.request/1`. The Refresher no longer drops a request that arrives during a build: it marks the organization dirty and runs one more build when that one ends, however many requests came (one in flight, one queued), so a write that landed after the running build read its sources is never lost. Platform choke points publish: `Accounts.MembershipAdministration` (`change_role`, `remove_member`, `revoke_invitation`), `Accounts.InvitationResponses` (decline), `Accounts.establish_organization_access`, `accept_organization_invitation`, `accept_invitation_as_user` (kind `access`); `AccountEvents.record` (kind `account`, one fact per organization the user is or was a member of); `PlatformAudit.record_event` when the event names an organization (`platform`); `ScopedSettings.save` and `rewrite_override` (`config`, with the mission); `GroundNetwork.ProviderAudit.append` and `put_entry` (`provider_accounts`). `AccountEvents.record` and `ProviderAudit.put_entry` run inside the owner's transaction, so their publish is not strictly after the commit; the 300 ms trailing window is what keeps the build behind it, and the 5 s bound still backs a missed one. Rejected: publishing from each caller of `AccountEvents.record` (three sites today, a fourth would be silent). A coverage test (`organization_audit_publishers_test.exs`) lists one write per Platform-owned source and fails when `:organization_audit_sources` holds a source with neither a row nor an entry in R108d's pending list.

## DEC-R108c-2: an open audit screen is told with an `organization:<id>` channel (R108c, 2026-12-19)
When a build ends `Projection` publishes the read update `:audit_built` (organization topic, `ScopedReadUpdates`, mission nil). The console had only mission channels and the audit is organization-level (a mission channel would join an arbitrary mission), so `CadenceWeb.Console.Workspace.OrganizationChannel` (`organization:<organization_id>`) is new: join needs `:read_organization` (the audit read's rule), it closes when access ends like the others, and it pushes `invalidate` with the resource `audit`. The console's `useOrganizationInvalidation` (live/organization.ts) refetches the audit log on it, coalesced to one per 2 s. Contract in realtime.md.

## DEC-R108c-3: standalone command-request audit reads are deleted (R108c, 2026-12-19)
`commanding.command_requests.command_group_id` is NOT NULL, so `AuditRecords`' `requests`, `approvals` and `cancels` (rows with no group) could never return a row. They, the "Requested", "Approved/Rejected" and request "Canceled" lines of `CommandEvents` and `CommandLines.request_canceled/4` are removed. The golden dump is unchanged.

## DEC-R108d-1: every audit source has a publisher; read-your-writes is met (R108d, 2026-12-19)
The ten sources R108c left pending publish `Platform.Audited` at the owner's write, after the commit where the write has one: Fleet (`config`: `Configuration.after_apply` for an applied or rolled-back revision; `ModelRevisionDecisions.approve` and `reject`), Commanding (`commanding`: beside each `ScopedReadUpdates.publish(:commanding_changed, ...)`, 14 sites in 11 files, and the expiry acknowledgement), Telemetry (`alarms`: `AlarmActions.command`), Contacts (`contacts`: `ContactStore.persist_action` and `publish_action`, the after-commit choke point), ContactPlanning (`contacts`: `ContactPlanApprovals` approve and reject, `PlanApproval.approve`, `FleetPlanningPolicies` create, version, approve and reject), DataConnections (`data`: `DataSources.persist_data_source` when it wrote an event), Workspace dashboards (`config`: the lifecycle notifiers in `DocumentStore` and `CurrentVersions`, and `ConfigAudit.record`). `Audited.publish_result` now accepts any `{:ok, ...}` tuple (the planning writes answer three and four elements). `ConfigAudit.record` runs inside the caller's transaction, so, as `AccountEvents.record` does (DEC-R108c-1), it publishes before the commit and the 300 ms trailing window keeps the build behind it. `organization_audit_publishers_test.exs` has one row per source (the pending list is deleted) and its writes are the areas' public functions (`test/support/root/organization_audit_area_writes.ex`); `audit_read_your_writes_test.exs` (web) runs the real Trigger and Refresher with fresh entries and shows an invitation and a settings change in the GET after the `audit_built` hint, bounded at 1 s. DEC-R88-2's read-your-writes target is met. A site that is missed stays a latency bug (the 5 s bound), and a new write site is still a reviewer item: the test lists sources, not write sites.

## DEC-K5-1: the audit refresh is one per node; its processes live in Workspace.Application (K5, 2026-12-19)
The Refresher, its Task.Supervisor and the Trigger moved from `Workspace.Supervisor` to `Cadence.Workspace.Application`, after `QueueCache`. Reason: the Refresher is found by module name by every read, and the audit projection is one table per organization built under a database lock, so a second instance per composed root would only duplicate builds and cannot be addressed. Other per-root names in Workspace (supervisor names) come from `Composition`; these were never composed. The Trigger still subscribes on `composition.event_bus` and the Projection still publishes `audit_built`. Rejected: naming them per root (needs every reader to carry a root handle for no benefit).

## DEC-ORCH-6: QA-9401 keeps target depth 1; a composed alarm-context read closes it (orchestrator, 2026-12-20)
The design pass after MS3 recommended a per-tab depth limit of 2 for alarm-dependent reads, which would close QA-9401. That was rejected, consistent with DEC-R94-1: the alarm read before the point's history is a real round trip on the screen operators investigate from. R116 brings aged Investigate from 3 to 2, by issuing the cleared-episode read in parallel. R120 (◆) designs one Telemetry read that returns the alarm context composed (alarm or newest cleared episode, the point's history, intervals, episode detail) for Investigate, History and the phone alarm tab. `judge.ts` stays at 1.

## DEC-ORCH-7: the reference profile seeds the command fixture (orchestrator, 2026-12-20)
Every strict crawl needs the fixture's command group and pass (`fill.ts` `requestId`, `contactId`), so the reference profile defaults `EARENDIL_SEED_COMMAND_FIXTURE` to 1 (BUG-MS3-2). The cost is one pending group and one pass in the sweeps, recorded in the measurement notes from R119 on. MS2 and MS3 numbers predate it. Rejected: the crawler creating its own group through REST, which puts a write in `prepare` and still books no pass.
## DEC-MS3-1: R86 option A is not built (MS3, 2026-12-20)
The trigger was "above target at 30 days, or more than 2x growth between the 15-day and 30-day snapshots". Receipt-axis page (one point, 1-day window, limit 101): p95 14.0 ms at 30 days (5.1 M rows), 12.5 ms at 15 days (2.8 M rows): 1.12x. Aggregate 10.7 ms and 9.3 ms; one-point watermark 10.0 and 9.3 ms. Targets 150 to 500 ms. EXPLAIN shows the forward scan of every partition that option B predicted. QA-2309 stays open as "grows with history, under target".

## DEC-MS3-2: R105b is not built (MS3, 2026-12-20)
The design names no budget. The source's load span (`[:cadence_web, :console, :fleet_source, :load]`, probe over Erlang distribution on the stack's own node, 13 to 14 rebuilds each): 500 fresh median 36.9, p95 62.8 ms; 1,000 fresh median 48.6, p95 59.4 ms; 500 aged median 49.3, p95 98.8 ms. At the source's ceiling of one rebuild per second that is 4 to 10 percent of one CPU second per mission per node, nearly flat from 500 to 1,000 craft. Not over a budget nobody set; recorded with its numbers in QA-7301.

## DEC-MS3-3: the aged measurements ran with the close-out query present (MS3, 2026-12-20)
QA-MS304's statement runs every 75 s for up to 15 s on the aged restore and cannot be paused by configuration (the close-out process has no switch; pausing it needs a code change or a runtime call into the node). It was not hidden: a 2-second watcher logged it for the whole phase (`bgwatch.log`), the quiet check could not hold its "0 active backends" condition and was waived for the aged sweeps (load1 2.4 to 5.0 during them), every sample carries its time, and the table gives the p95 with and without the samples that overlapped it. Fresh and stress stacks have no reservations, so the statement is cheap there and their quiet waits held (load1 1.5 to 2.6).

## DEC-R121-1: NOT EXISTS with a correlated query, not an index-driven read (R121, 2026-12-20)
`list_closing_without/5` now takes a query that correlates to the reservation (`parent_as(:provider_consumer)`, the alias `ProviderSetup.exclude_archived/2` gives it) and applies `not exists(closed)`. Postgres plans an anti-join that hashes the closed results once (84 ms warm at 58,324 rows), and the planner may use the primary key of `contact_pass_results` when the candidate set is small. Rejected: a partial index or a closed flag on the reservation, which is a schema change to save about 80 ms every 60 s per organization; and a `LEFT JOIN ... IS NULL`, which needs the caller's table named in the contacts query. `NOT IN (subquery)` is not used in `apps/` any more (the grep found one other, `Timeline.settle_open/0`, fixed the same way).

## DEC-R121-2: a closed marker on the reservation, replacing the anti-join (R121b, 2026-12-20)
DEC-R121-1 left the sweep reading every reservation row each tick (72 to 93 ms warm, 3 s cold at 30 days, growing with history). The reservation now carries `pass_closed_at` (row-only, like `next_due_at`), set from the result's `closed_at` in the same transaction that upserts the result (`PassResults.upsert/1` via `ProviderReservations.mark_pass_closed/2`; a nil closed_at reopens it). The sweep reads `pass_closed_at IS NULL` through the partial index `provider_reservations_unclosed_idx (organization_id, ends_at)`, so it reads the open set whatever the history: 0.04 ms on the aged copy. `list_closing_without/5` and the correlated `closed` query are gone (`list_closing/4`). The migration backfills from the closed results; the aged recipe (`cadence_history` `ContactRows`) writes the marker with its results. Rejected: keeping the anti-join and adding an index on the results (the reservations are still all read); a separate "open" table (a second source of truth). Risk: a writer of `contact_pass_results` outside `PassResults.upsert/1` must set the marker; today there is none in `apps/` (tests and the aged recipe insert both).

## DEC-R120-1: one alarm-context read, composed on the server; the sections seed the tabs' own reads (R120, 2026-12-20)
`GET /spacecraft/:id/alarm-context` (Telemetry read role, `subject=alarm|episode`) picks the point itself and returns the sections the three tabs read once they know it; each section is the body of the individual read, so the readers are unchanged and a controller test pins equality. The server runs the pick first, then the open episode, the QuestDB history, the intervals and (History) the occurrences together; one request replaces two or three in series. The tabs treat the answer as the first value of the reads that own the sections (a one-shot hand-over by key: point and default range, episode id); a failed context, another point, a retry, a range change or a person's pick is the old read, so the screen degrades to today's behaviour, never to blank. Contact facts of `episode.spacecraft` are null (Telemetry cannot name Contacts; no consumer on these tabs reads them). Rejected: carrying the trend on `/alarms` or `/alarm-episodes` (an N+1 of QuestDB statements per row, breaks paging), a client memo of the point, a generic batch endpoint, raising `DETAIL_SERIAL_DEPTH`. Step 0 found the Investigate sisters panel in the counted chain (row, then `/fleet?plane=`), so it is closed here: `plane_of=` on `/fleet`, `sisters_of=` on `/alarms` (the server finds the plane and the alarm's point) and the sparklines in the context (`sisters=panel`); the phone's sister line is the context's count (`sisters=1`). The `plane_of` page is a plane page for the crawler's `fleetReads` check. Follow-up, not a finding: Investigate and the phone still read the 200-episode list (`permissions`, the fallback); dropping it needs `permissions` in the context and the fallback rethought.
## DEC-R119-1: verify_baselines runs check D by default and is in the gate (R119, 2026-12-20)
Checks A–C compare with the frozen pre-ADR-026 tree (`OLD_REF`), so every later migration fails them; they stay behind `--adr026-proof` as the one-off proof. The default run is D (each area app's stack migrates alone), 17 to 24 s, and is a `scripts/gate backend` step. Its scratch databases carry the process id, so two gates on one machine do not collide. Rejected: deleting A–C (the ADR-026 proof is worth rerunning against a regenerated baseline) and regenerating `OLD_REF` per migration (it would hide the drift it checks).

## DEC-R124-1: a new endpoint `GET /command-groups/awaiting-go?target=`, not an `include=` on the list (R124, 2026-12-20)
QA-11701: "Your GO" is the oldest request awaiting the viewer on one craft with its re-check and HOLDs, or null. Options: (a) `GET /command-groups?awaiting_me=true&target=...&include=detail`; (b) a new read. (b) is built. The list answers `{groups: [...]}` with `meta.next_cursor` and a page of summary rows, decoded as rows everywhere (Commands tabs, palette, Contacts); an `include` would make one decoder carry an optional heavy section that only one caller asks for, the answer would not be a page (one request or null), and it would put the group show, a preflight re-run (`CommandPreflight.review`, a contact read) and an events read behind a list route that is otherwise cheap and cached by the tabs. The new route has its own reader on the console (`awaitingGoReader`, one function `fetchAwaitingGo`), its own scaling test, and the three sections are the bodies of the reads they replace (`CommandGroupJSON.show_first_page`, `preflight`, `events`), tested equal to those reads. It lives in Commanding's read role (`CommandGroupViews.YourGo`): `Search.page(tab: :awaiting, target:, limit: 1)` (oldest first, in SQL), then `get/4`, `CommandPreflight.review/3` and the group's `hold_acknowledged` events; the craft is `scid:<n>` or an id through `SpacecraftRef` (the `target` key). The request depth of the phone tabs is 1 (DEC-ORCH-6: the round trip counted, target 1).
## DEC-R122-1: the plan detail passes down what it has read, and reads only the rules it uses (R122, 2026-12-20)
DEC-R103-2 passed the station index and the execution items down, but three reads still repeated or over-read on a 324-pass plan. `plan_with_records` now also carries `passes` (the version's selected snapshots, searches included) in `records`; `PlanDetail.build` hands them to `SkippedPasses.for_read(passes:)` (the expired set is computed from them by `ContactPlanApprovals.expired_set(plan, version, now, passes: passes)`, the same rule, and the `expired` items and the count are made from them) and the execution items to `RepairChain.load(items: %{plan_id => {version, items}})`, which uses them when the chain takes that approved version and reads only the rest. The uplink leg of a booking reads `Comms.list_primary_uplink_rules_for_spacecrafts/3` (one statement, the filter in SQL) instead of every rule of every spacecraft. Callers that do not hold the records (`PlanHistory`, `PlanApproval`, the approve path) still read what they need: the options are optional. Rejected: paging or summarising the passes and expired lines (the console draws all of them; the response shape is unchanged, no decoder change); caching the plan detail (the aged plan's cost is the read, not a repeat across requests). Left: `Demand.fetch_versions` builds one requirement version struct per rule (324) and `selected_snapshots` one snapshot per pass; both are needed by this response and are the next cost (0.46 M and 0.67 M reductions of 3.76 M).

## DEC-R120-2: the context seeds the first paint only (R120 review, 2026-12-20)
A held section goes to a consumer only for that consumer's first key, once, within 10 s of the read and before the first paint settles; any other ask drops it and the consumer reads as it did before R120. Consequences: the episodes list (not the context) decides which episode the Investigate and phone alarm panels show once it has answered; the phone's sister count and the cleared-episode read are live queries whose first value is the context's; the sisters panel reads by its own alarm's point when the server's pick (`scoped_point_id`) differs; sparklines are seeded only for the same sisters; `get_open` orders as the active list. One request holds at most two pooled connections (`max_concurrency: 2`, pool 10). No supported way raises an alarm on the crawled craft on demand, so the crawls exercise the no-alarm path.

## DEC-R125-1: the reference profile books one short telemetry pass and waits for it, so the crawled craft has an alarm and a history at rest (R125, 2026-12-20)
BUG-R120-1: the simulator streams telemetry only during a booked pass, so a fresh stack had no alarm and no alarm history, and the strict crawl never graded the alarm path of Investigate, History and the phone alarm tab. Chosen: `dev/seed/earendil_alarm_fixture.exs` books one downlink pass over the public REST routes (`single-bookings/search`, then `single-bookings`) on the spacecraft whose pass begins soonest (the scan stops at the first pass within 60 s; the command fixture's craft is left out), asks for the offer again clipped to the pass's first 100 s, books that, and waits until the pass has ended and an alarm exists (it fails with the cause when the pass raised none). `crawl-prepare` crawls the spacecraft that has an active alarm (`GET /alarms?limit=1`), polling at most 10 s as a guard. The simulator's own value waves already cross the catalog limits (61 to 64 alarms within seconds of AOS; 100 s gave 151 episodes, 87 of them cleared, on the craft), so nothing in the simulator or the product changed; no packet is hand-built, nothing is written to a database, no route was added.
- Why the seed waits for the end of the pass: a craft that is still streaming pushes live refetches into every load, and the crawl reports them as serial chains (QA-12501, open). Crawling the craft at rest is deterministic (four strict crawls clean); crawling it mid-stream was red in 2 of 5 runs. Why short: the wait is part of every reset. A prepare-side wait was tried first and rejected: 86 s inside `crawl-prepare` fails its 20 s budget.
- Gate: a new variable `EARENDIL_SEED_ALARM_FIXTURE`, default 1 in the `reference` profile only (like DEC-ORCH-7's command fixture, an exported value wins). Not tied to `EARENDIL_SEED_COMMAND_FIXTURE` because the two answer different needs (a command group needs a pass on the one uplink-capable craft, an alarm needs any craft's downlink pass), and the `ci` profile keeps the command fixture while it activates only EARENDIL-500, so the scan would find no bookable craft there and CI's pass lists stay as they are.
- Cost: the seed phase took 124 s in the run that was measured (scan 22 s at worst, wait for AOS up to the next pass of the soonest craft, 100 s of pass); earlier variants of the same phase took 2.4 s (return at the first alarm, no wait) and 50 s. Expect 100 s plus the wait for AOS, which varies from seconds to about two minutes. The sweeps otherwise see one more booked pass (the list shows 2) and one craft with 151 episodes.
- Rejected: a simulator scenario that makes a craft emit out-of-limits values (the simulator needs no help); a shorter pass cadence through the run's `speed` (it changes every craft's passes, so every timing sweep); waiting for a pass the stack already has (up to 97 minutes); waiting in `crawl-prepare` (budget).
- Not covered: an aged mission (`dev/stack aged restore`) has no such pass and `crawl-prepare` does not expect an alarm there (`CRAWL_EXPECT_ALARM=0` does the same by hand). After the stream ends the alarms stay active as the last values left them.

## DEC-R126-1: the reads of a screen that a push affects share one live tick, and a telemetry push patches the row instead of reading it (R126, 2026-12-20)
QA-12501: on a craft in contact (about 60 points a second) Investigate and History refetched the row, the history, the intervals and the counts, each on a throttle window of its own (`FLEET_REFETCH_GAP_MS`, 10 s for telemetry, the shell's 5 s), anchored at its own first hint, and the history of the plot (`PointPlot`) read at the first telemetry hint whatever the page was doing. The crawler read the staggered starts as a chain after the page's reads.
- Chosen: `useMissionInvalidation(..., { together: true })` joins the screen's live tick (`src/live/tick.ts`). A hint only marks the read. The first mark arms one timer 250 ms out (the server announces telemetry in 250 ms windows, so the `telemetry` and `limits` hints of one write land in one batch); when it fires, every marked read whose own gap has passed starts in that call, in parallel, and a read several members share (`GET /counts` under alarms and under telemetry) starts once. Per read: at most one refetch per `throttleMs` (default 2 s, the same ceiling as before). A slower read (counts, 5 s and 10 s) rides on the next tick after its gap. Nothing starts while the screen has not reached its ready mark (`tracker.settled()`): a refetch inside the load would start behind the page's own reads and hold the mark open, which is what the crawler graded. A reconnect still refetches every read at once. Moved onto the tick: the row, the point trend (history, intervals), the alarm pages, the sister count, the resolved episode, the episodes, the episode detail, the events, the sister sparks, the open refusals, the shell's counts, `PointPlot`, the Telemetry tab's points, the Points tab and the observations view. Not moved: screens no stream affects (setup, scheduling, catalog, dashboards): they keep the leading-edge coalesce, which refetches at once.
- The row (`GET /fleet/spacecraft/:id`): `docs/apogee/api/ops.md` says a telemetry hint moves only freshness (`last_received_at`, `stale`); the condition, worst point and counts move with `alarms`, `limits`, `spacecraft` and `commanding`, which still read it on the tick. So the push itself sets `last_received_at` from the hint (at most once a second, only while the socket is live, so the header's last-TLM counts from the push), and the row is read for `telemetry` only when it shows the craft stale or never heard (its state is about to change). Before: one row read every 10 s while the stream ran. Rejected: keeping a 10 s throttled refetch (a read per window for a value the push already carries); patching `stale` and `state` from the push (the server decides them, `stale_after_s` is its).
- Stale: when the socket is not live nothing arrives, so nothing is patched or refetched by a push; the row polls every 30 s and reads once on return, as before, and a reconnect marks nothing as nominal. `tick.ts` runs nothing for a screen that is not settled, so a screen that never became ready is not refreshed behind its error.
- Cost: a refetch after a push starts up to 250 ms later than the 2 s leading edge did. Rejected: a shared grid with no batch delay (reads of different resources still start apart), a per-screen tick object passed down (every hook would need it), moving the whole app to the tick now (the leading edge of the other screens is documented in `realtime.md`).
- Proof: the unit tests with fake timers and a fake socket (`src/live/tick.test.ts`, `src/features/investigate/liveReads.test.ts`), then the strict crawl of a craft in contact (`CRAWL_IN_CONTACT=1`, `docs/apogee/qa/e2e.md`): `qa/nodes/R126.md`.

## DEC-ORCH-8: R130's design is approved with two amendments (orchestrator, 2026-12-20)
- **Approved:**
  - a stored change set holds at most N ops, refused at staging as 409 `change_set_full`;
  - a document holds at most 500 leaf paths;
  - a rollback is refused above N ledger entries (422 `rollback_too_large`) and its summary names a range;
  - keeps send a sample of 50 with a total and counts by code;
  - commands are refused above 64 verifiers at catalog import;
  - each reader cap names its server bound.
- **Amendment 1:** N is not chosen against the 15 s statement timeout. Performance is the target (targets.json): at N, the preview read stays within `data` (p95 500 ms) and the stage write within `write` (300 ms). N is the largest round number that meets both on the reference stack, with 5,000 as the ceiling. If no useful N meets them, the preview is made to meet them; otherwise the node hands back. The p95 numbers measured under load are a diagnostic, graded at MS3b.
- **Amendment 2:** before choosing 64 verifiers and 500 paths, measure the largest value in every catalog the repo ships or seeds (XTCE and YAML fixtures, Earendil) and in every kind's schema. Each bound sits at least 4 times above the largest real value, or is raised to that.
## DEC-R128-1: `mix cadence.scale.run` is kept and activates through the REST seed (R128, 2026-12-20)
BUG-R48a-1: the harness activated the fleet itself (`dev/reflect_orbital/activation.exs`, a REPL path) under the fixed ids `org-reflect-orbital-demo` / `mission-earendil-demo`, which the REST seed (#1251) no longer creates.
- Used: `.github/workflows/scale-scorecard.yml` runs it for the hosted scorecard (the #717 baselines, DEC memory "hosted only"), and `docs/scale/README.md` documents it. So it is not deleted.
- Chosen: the harness starts the stack with `EARENDIL_SEED_APPROVE_CONFIGURATION=1`, so the seed activates the whole fleet through the product's second-administrator approval, and reads the organization and mission from `var/stack/seed.ids`; `Fixture.use_seed_ids/1` points the node's fixture at them (the standalone demo scripts keep the fixed ids). The harness's own `activate` step is gone. `activation.exs` stays only for `dev/reflect_orbital_activate.exs` (the standalone demo's bootstrap).
- Rejected: making the REST seed use the fixed ids (the seed's ids are generated so a second seed on one database does not collide); activating over REST from the harness (the seed already does).
- Not changed: the live contacts (`LiveContacts`) still write their scheduled contacts through the node, as the load shape needs a TCP path per craft that the provider cannot book that fast.

## DEC-R128-2: the seed fixtures take offers without a listener overlap, and the streaming script keeps its retry (R128, 2026-12-20)
BUG-R126-2: 7 of 20 booked craft raised no alarm within 60 to 120 s of AOS.
- Cause (measured, 9 craft booked at once on a reference stack): the simulator's values cross a limit at its first step, so a craft with telemetry flowing has an alarm 1 s after AOS (8 of 9). The ninth (SCL, 119 s lead) got its first alarm 93 s after AOS: its connection was refused (`TCP provider ... refused a second connection from ...; ... is connected`, `phoenix.log`) because another pass held the station listener, which takes one connection (`docs/apogee/api/contacts.md`, `listener_overlap`). No simulator wave rule is involved.
- Chosen: `EarendilOfferPick.soonest/1` (pure, `apps/cadence_simulator/test/dev_seed/`) takes the earliest `available` offer with `listener_overlap` null; the alarm fixture, the streaming pass and the command fixture use it. Rejected: making every craft alarm early (they already do), picking a craft by number or station (the overlap depends on what else is booked).
- The streaming script keeps its retry (3 attempts, a fresh craft each): the overlap is advisory (it reads booked passes at search time) and a provider connection can still drop; the retry is the check that the craft in contact has an alarm.

## DEC-ORCH-9: R130's set bound N is 1,000 ops; per-op cost in preview and stage becomes its own finding (orchestrator, 2026-12-20)
- **Context:** R130 measured the preview and the stage at load 13 to 18. Per op, a spacecraft update costs about 0.15 ms, an override about 0.8 ms, a spacecraft create about 0.4 ms and a ground-station create about 2.4 ms (`pipeline.ex` validates and writes per op; ground-station `validate_references` is one query per op). At 1,000 mixed ops the preview took 498 ms at load 13 to 18. Past about 1,500 ops it misses the `data` class even on a busy machine, and 2,000 ground-station creates hit the 15 s timeout.
- **Chosen: (a), N = 1,000 ops per stored set,** with the per-call stage limit the same.
  - 1,000 holds a fleet-wide edit of two ops per craft at 500 craft and one op per craft at the 1,000-craft stress size. It is twice the console's 500-op batch.
  - A larger fleet-wide change belongs in a profile (Spacecraft Type), not in per-craft ops.
  - MS3b grades the preview and the 500-op stage at 1,000 ops on the quiet machine.
  - The rollback bound is the same 1,000 entries.
- **Rejected:**
  - (c), keeping 5,000 as a safety bound: it lets a set be built that cannot be previewed within its class, and the 503 at 15 s is a failure, not a bound.
  - (b) inside R130: batched per-kind validation is a separate change to the `ConfigKind` behaviour and the pipeline. It is now QA-13001 and node R134, which may raise N afterwards with measurements.
## DEC-R132-1: an episode detail carries the newest 100 events, the total and the last escalation; older events are a keyset page (R132, 2026-12-20)
QA-13201: `with_events` read every event of an episode.
- K = 100. The only screen that draws the episode's events is Investigate's event log (a pane that scrolls; the phone panel and the other panes draw the last value and the status, never the events). 100 lines is several screens of a pane, a page of the log, and about 14 KB of JSON (measured: 14,114 bytes at 100 events, 132,015 at 1,000). It is below the page route's 200 so one older page is a bigger step than the detail. A reader bound equal to the server's: `EPISODE_EVENTS_SHOWN`.
- Facts moved to the server (the only ones the console derived from `events`): the last escalation, with `to`, the payload's `acknowledgement_cleared` flag and whether anyone acknowledged before and after it (`escalationNotice`'s inference). `events_total` replaces the reader's count of what it cut. Nothing else in the console reads the whole history: `logLines` draws the events held, which is why the log says "newest N of M" and pages.
- Older events: `GET /alarm-episodes/:id/events?cursor=&limit=` in Telemetry, a keyset on `(at, event_id)` (the index `(episode_id, at)` exists; no migration), `limit` 1 to 200. The cursor travels as the detail's `events_older_cursor`, so the first older page starts right before the events held. Rejected: an offset (it shifts while events arrive), putting the count and the escalation in a second route (every detail reader would pay a second request), a configurable K (a test-only knob).
- The console keeps what the operator loaded: `useEpisodeEvents` merges each refreshed detail and each older page by event id, so a window that moves on does not drop loaded events. A gap is closed, not recorded: when a refreshed detail's window does not hold the newest event held and `events_total` grew by more than the window's length, the held events are dropped and the window is taken with its own `events_older_cursor`, so paging older reaches every event and "N of M" stays true (`useEpisodeEvents.test.ts`, "takes the new window when a refresh leaves a gap"). Exactly 100 new events leave no gap and keep what is held.
- Direction (ADR-026): all in Telemetry (`Alarms.Queries`, `AlarmActions`, `AlarmEpisodes`); the controller calls `Telemetry.AlarmEpisodes`; no new dependency. The new route has a path parameter the sweep's worlds do not fill, so it is in `needs_rows`, not swept, and needs no `@queries` line.
## DEC-R130-1: a change set holds 1,000 ops, a rollback undoes 1,000 entries, a document has 500 leaf paths, a command 64 verifiers, an effect names 50 keeps (R130, 2026-12-20)
- Context: QA-12701. A cut in a reader would hide a change or a blocker from the approver, so the server bounds the lists. DEC-ORCH-9 chose N = 1,000 after the timings in QA-13001 (5,000 does not meet the data and write classes).
- Choice: one constant, `Limits.max_set_ops/0` = 1,000, bounds the ops in a stored set and in one stage call, and is the most ledger entries one rollback undoes. Documents are bounded at 500 leaf paths (the largest real value is about 30: an override document; a profile has 11 schema fields; 4x is 120), so a diff or entry lists at most 1,000 fields. Check items are at most 10 per op. Keeps are not a gate: a sample of 50 with the total and the counts by code. Verifiers: 64 per command at import (the largest real count is 3, Earendil SET_MODE). Paged preview, a cut and a stored counter were rejected (`qa/nodes/R130-design.md`).

## DEC-R135-1: a named release is a batch of at most 50 groups; the read says how many more are armed (R135, 2026-12-20)
QA-13501: an operator can arm more than 50 groups for a spacecraft, the console sent them all, the route refused more than 50.
- Chosen: the release stays a bounded batch and the read honours the bound: `armed_group_ids` is the first 50 (oldest GO first), `armed_group_count` the whole count, and the sheet and callout say how many go and that the rest stay armed for the next release. One constant, `UplinkContacts.max_release_groups/0`, serves the route and the read.
- Why not "the release takes them all with constant statements": `release_group_to_contact` is one transaction per group (entries, release attempts, dispatch, events); it is per group by nature, and a request that does 500 of them in one HTTP call is a request that can time out half done. A bounded batch is a request that finishes, and the operator sees which groups went. The 50 is the existing route bound, not a new one.
- Why not "arming refuses past 50": arming is the operator's GO on a group, and refusing a GO because a release later could not carry it moves a flight decision to satisfy a transport limit. The armed set is the operator's; the release is how much one click sends.
- The count `armed_group_count` and the list come from the one statement `armed_on/3` already ran; no statement is added. The result of the release is per group, so nothing is dropped unseen.
## DEC-R135-2: the grant sheet's picker is the server's answer, a page of 50 with a total (R135, 2026-12-20)
The detail already reads every grant of the account to list them; it now also names the missions with no active grant (`grantable_missions`, 50 by name, and `grantable_total`). The sheet no longer subtracts a cut list from the session's missions. Rejected: proving the cut unreachable (an account's grants include revoked history, so 500 is reachable by re-granting), and a type-ahead route (an organization has a handful of missions; a page with an honest total is enough).
## DEC-R134-1: a kind batches through `batchable?/1`, `load_batch/3` and `write_batch/4`; a store refusal is an outcome (R134, 2026-12-20)
- Context: QA-13001. The pipeline already ran a kind's consecutive distinct-entity ops together when the kind said so (spacecraft, routes). The station and override kinds did not, so preview and stage paid reads and writes per op.
- Choice: no new callback. The two kinds implement the existing three. `write_batch/4` may now answer a transition `{:error, reason}`: the run stops there, as `write/7` returning an error does, and later outcomes are ignored (so an op after a refused write is never reported, as one by one). Stations: the other stations holding a claimed reference are read once, the run's own stations are tracked in memory so an op sees what the ones before it would have written; rows go in one statement (archives and edits first, in order, then creates, because of the unique code index). Overrides: one delete and one upsert statement. Stage gets one read for the set because the kinds export `load_batch/3` (`Staging.prefetch_documents`).
- Rejected: a second validation callback beside `write_batch/4` (the batch already must validate for the pipeline); writing in op order with a statement per alternation (grows with interleaving); changing `Limits.max_set_ops`.

## DEC-R134-2: stage checks are asked once; a run memoizes its model reads; the transport write path is not batched here (R134, 2026-12-20)
- Context: QA-13401. Station and transport deletes asked their uses per op at stage; override ops that pin a composition, catalog or APIDs read the same catalog or composition per craft.
- Choice: optional `ConfigKind.stage_checks/4`; `Platform.RunMemo` for reads of state the run never writes (catalogs, compositions), opened by `Staging.prepare_all` and `Pipeline.run`.
- Not done: bulk transport writes. The path carries the listen-port safety guard, versioned rows, the materialized profile's own guard and route repins; changing it needs a reviewed design. The transport preview stays a strict known finding.


## DEC-ORCH-10: R136's design is approved (orchestrator, 2026-12-20)
- **(a) `prepare_run/3`: approved.** A set's runs take every listen-port lock first, in ascending key order, using the single-op `listen_port:N` keys. Deadlock detection (`40P01`) stays as the backstop for a port found late, and nothing unsafe is written either way.
  - **R1:** the order of locks taken within one statement is not guaranteed by SQL, so the implementation pins it: a loop in key order, or one lock call per key in a fixed order. A test asserts the order through `pg_locks`.
- **(b) Losing a version race: refused, approved.** It is refused with the existing conflict shape, so the operator sees the conflict. It never silently reads back the other writer's row.
- **(c) R4 is a defect and is fixed in R136, not only recorded.** An update that moves a port leaves the old materialized profile claiming the old port, so a stale claim blocks other missions. Record it as QA-13601, write a failing test first, and fix it in the same node.
- **(d) `Limits.max_set_ops` stays at 1,000** until MS3b measures.
## DEC-R136-1: a transport run is decided in memory under ordered locks, then written in bulk (R136, 2026-12-20)
- Context: QA-13401. The transport write path carries the cross-tenant listen-port check (a per-port advisory lock, then the claims of every mission and profile), versioned rows, a materialized profile with its own claim guard, and route repins; it ran per op (about 20 statements each).
- Choice: `Transport` implements `batchable?`, `load_batch` (the context is the transports themselves), `write_batch/4` (`Comms.TransportBatch`), `effect_batch/4` and `prepare_run/3`. A run locks the ports its ops claim (`Comms.OrderedLocks`, the same `listen_port:N` and `transport_version:m:id` names as the single writers), reads the claims on them once, after the locks, and decides op by op in memory with the check function the guard uses (`ListenClaims.start_run/2`, `admit/4`, `release/2`): an op sees what the ones before it left, a port an op frees can be taken by a later one, and a refused op leaves the state as it was. Rows then go in one statement per table, the archived transports' profiles are retired in one, the routes repinned in one pass (`RoutingRuleStore.repin_active_transport_routes_many/1`, `Batch.repin_many/2`).
- Rejected: one lock for all listen ports (serializes unrelated missions); checking claims at the end of the run (an op after a refused one would depend on a write that never happened); dropping the profile's own claim check (it costs no statement in memory).
- Still per op: the mTLS delivery-binding and listener checks (a few statements for each mTLS op; the binding is the transport, so there is nothing to share).

## DEC-R136-2: locks are taken by a loop in key order, and a set locks its ports before its first run (R136, 2026-12-20)
- Context: two runs that name the same ports in opposite orders must not deadlock, and one set splits into several runs when other kinds interleave.
- Choice: `OrderedLocks.acquire/1` reads the keys sorted (one statement) and locks them with a PL/pgSQL loop in that order (a second statement); it does not rely on the order in which a `SELECT pg_advisory_xact_lock(...) ORDER BY` calls the function. Order of all locks: ports, then transport versions, then rows (routes by rule id). `ConfigKind.prepare_run/3` (optional) is called once by `Pipeline.run` with every op of the kind and takes the port and version locks of the whole set up front, so later runs of the set never lock below a lock already held. A port the stage could not know (a provider changed since) is locked by the run itself; the residual cross-set deadlock is left to Postgres (`40P01`, nothing written).
- Test: `transport_batch_concurrency_test.exs` reads the held and waited keys of a backend from `pg_locks` while another transaction holds the highest key.

## DEC-R136-3: a lost version race is a refusal; a superseded profile does not claim (R136, 2026-12-20)
- A run re-reads its transports' latest versions under the version locks; if one changed since the run loaded it, the op answers `{:error, :transport_changed}` and the run stops (the one-by-one path silently read back the other writer's row).
- QA-13601: a materialized profile claims its endpoint only while it is the one its transport's latest version points at. An update writes a new profile and keeps the old one for the contacts booked on it, so the old profile must not hold the port. The alternative (tombstoning the old profile on update) would break the booked contacts that resolve the transport version they were booked with.

## DEC-R139-1: a preview asks for the transports it names, not the mission's whole list (R139, 2026-12-20)
QA-MS3b03: a preview of 1,000 transport updates or deletes took 0.64 and 0.89 s at quiet. R136's batched run was already constant in statements; the time was in what the preview reads around it.
- Measured (statement log with timings and the call stack of each statement, :eprof of the process, 1,000-op update and delete previews): the run itself (`TransportBatch`: decide, locks, claims, two bulk inserts) is about 60% of an update preview and does not change here. The rest was reads of rows nobody needed:
  - `Workspace.Readiness.evaluate` (the outcome now and after) listed every transport of the mission twice per call (`FramingDrift.audit` and `transport_count`), four whole-mission reads of every version of every row per preview.
  - `ActivationParticipants.uses` for each deleted transport: `GroundNetwork.ConfigUses.context` and `Contacts.Execution.ConfigUses.context` each listed the mission's transports to find the stations of the transports asked about.
  - `ConfigLabels` loaded the full document of each of the 1,000 transports to read their names.
  - `TransportKind.fetch` rebuilt and re-validated the kind's whole definition (every section and field) on each call, four times per op.
  - On a database not yet analyzed (a fresh seed), the listen-claims join planned badly (212 ms against 35 ms analyzed); the claims statements are unchanged, and this is environment (R141), recorded in the node report.
- Choice: each reader asks for what it uses. `Comms.count_transports/2` (one count over the latest versions), `Comms.transports_by_id/3` (the latest live versions of named ids, one statement, unbounded unlike `fetch_transports/3`), `ConfigKind.names/3` (optional; the display names of live entities, `Transport` selects the name alone) used by `ConfigLabels`, `FramingDrift` reads the transports its rules feed, `transport_uses` reads the asked transports (a station's uses still list its transports). The kind registry (`TransportKind`) is validated once per loaded version of its modules.
- Rejected: a memo of the transports read before the run, shared with the run's own load (a run's writes change them; `RunMemo` is only for state the run does not write, and the lock order needs the post-lock read to be fresh); a partial index on the listen port (a schema change for a statement that is a seq scan of a table of a few thousand rows once analyzed); lowering N (DEC-ORCH-9).
- Safety: R136's semantics are untouched (the run, `ListenClaims`, the lock order, and the QA-13601 claims); `transport_batch_test.exs`, `transport_batch_concurrency_test.exs` and the claims tests pass unchanged.

## DEC-R148-1: a run reads each transport's document once and checks versions by number (R148, 2026-12-21)
QA-MS3b03: after R139 a 1,000-op delete preview still read each transport's full row five times (the lock step's `load`, `load_batch`, `latest_versions` under the locks, and `transports_by_id` for each of the two readers of what uses a deleted transport), an update three; each read decodes five jsonb columns per row.
- Choice: (1) `prepare_run/3` may answer `{:ok, prepared}`; the pipeline gives it to the kind's first run through `load_batch/4` and to no later step (an earlier step may have written), so the lock step's read is the run's read. The transport kind confirms the rows after its locks by version number and rereads only the transports whose latest version moved while the locks were awaited. (2) The check under the locks (DEC-ORCH-10, a lost race is refused) reads version numbers (`TransportStore.latest_version_numbers/3`): a version is immutable, so an equal number is the same document, and the document the run decided on stands for the latest. (3) The uses readers need only where a transport is, so they read stations (`Comms.transport_stations/3`, replacing `transports_by_id/3`).
- Rejected: a cache or memo of rows kept between steps or requests (stale after a write, and DEC-R139-1); passing prepared rows to every run (a later run follows writes); dropping the check under the locks (it is what refuses a lost race).
- Safety: the lock order is unchanged (ports, then transport versions, in `prepare_run` and again in the run); R136's `transport_batch_test.exs`, `transport_batch_concurrency_test.exs`, `pipeline_batch_hooks_test.exs` and the claims tests pass unchanged. A transport changed between the lock step's read and its locks is reread (its version moved), and one changed after is refused by the number check, as before.

## DEC-ORCH-26: checkpoint timing runs alone on the machine (orchestrator, 2026-12-21)
- R141 (QA-14101) found that MS3b's single slow requests came from neighbour load on the shared Postgres: another node's test database and autovacuum across 338 databases. `quiet_wait.sh` only sees load1 and the stack's own database.
- Decision: the MS3c timing steps (the sweep, the timing crawls, R136-timing) run with no other node running. The orchestrator starts no node during them. `quiet_wait.sh` is unchanged. Grading stays median-based (`median_grade.py`).
- Rejected: making `quiet_wait.sh` watch every database on the server. The orchestrator controls what runs, so making that rule explicit is cheaper.
## DEC-R142-1: the binding set's hash encodes each distinct term once; an approval prepares the set before its transaction (R142, 2026-12-21)
- Context: QA-14001. At 500 craft an all-fleet approve took 17.8 s of which 0.6 s was the database: the binding set (5,000 instances, one packet definition repeated in each) was expanded and hashed four times (the approval's fetch and content check, the execution's fetch and content check, plus the record), 3.3 to 3.4 s each, the first two inside the approval's transaction and under the mission's configuration lock. At 1,000 craft that is over 15 s in one transaction: `DBConnection` checkout timeout. The cost was linear in the instances, with a constant set by encoding the same 400-map packet definition 5,000 times.
- Options: (a) raise the timeout (refused by the brief; the lock would still be held for the CPU); (b) skip the hash on approve (rejected: DEC-R2-1 keeps the recompute at build, approve, admit, run and replay); (c) store the hash and trust it (same objection); (d) make the recompute cheap with the same bytes, do it once, and do it outside the transaction. Chosen: (d).
- Choice: `ContentBasis` remembers the bytes of every map and list (three entries or more) it has encoded, keyed by the term, and `BindingSet.content_sha256/1` projects each distinct struct once, so equal packet definitions cost one encoding and a lookup. The bytes are unchanged (golden test, and every stored hash still verifies on read). `Approval.approve/4` calls `Preflight.prepare/1` (fetch, expand, hash) before `with_stable_policy`, passes it as `prepared:` (used only for the same set id and version, which are immutable), and `Preflight` compares the hash it was given. The execution hashes once and hands the hash to its content check, its record and the runtime spec.
- Guarantee kept: every approve and apply still recomputes the expanded hash with today's code and fails closed; only the repeats are recognised, not skipped, and the check no longer waits on a lock or holds a connection.
- Also: `Snapshot` reads each member's entry by its key through a lateral lookup (`LIMIT 1`), so the key is an index condition whatever the planner knows (a fleet just stored has no statistics, and it chose a nested loop with the key as a join filter: 499,500 discarded rows at 1,000).

## DEC-ORCH-27: R144's design is approved (orchestrator, 2026-12-21)
- Approved (`qa/nodes/R144-design.md`):
  - "Open" means queued, release_pending, in_flight and approval_pending.
  - A failed or indeterminate request is counted only inside the action queue's 24 h `failure_lookback_s`. The counts and the queue read that one value, so they agree.
  - The counting is one SQL statement in Commanding (`Queue.OpenRequests.counts`), with an equivalence test against `snapshot`. The migration adds partial indexes only. There is no API or decoder change.
- The design's open questions:
  1. **Find out what the aged mission's ~1,090 "released never verified" rows are first** (GROUP BY on the aged snapshot).
     - If the product's verifier scheduler failed to time them out, that is a product bug: fix it in this node with a test.
     - If the aged builder wrote history that bypasses the scheduler, fix the builder so its history reaches the states the product would reach. Record it in BUGS.
     - In both cases, a request whose verification window has passed is not in flight. The design must make that true in the count, not depend on the data.
  2. **No `unverified` outcome in this node.** It is a vocabulary change for the console and for attention. It goes in the report as a product question for the user.
  3. **Yes**: one shared window.
  4. **`release_pending`:** check the history (git log, DECISIONS). If nothing records why `/counts` `open` omits it, count it, keeping it consistent with `/fleet`, and register QA-14401. If a reason is recorded, keep it and say where.

## DEC-R145-1: a request hashes each distinct binding set once, in a scoped memo; the next version is numbered from one row (R145, 2026-12-21)
- Context: QA-14501. After R142 the review still hashed the binding set six times and the approve five (0.4 to 0.6 s each at 500 craft), plus two full reads of the latest set that only numbered a version.
- Options: (a) a per-node cache of verified sets (rejected in DEC-R2-1: a hot reload defeats the check); (b) carry the hash in the `BindingSet` struct (rejected: a set edited after hashing would carry a stale hash); (c) pass the hash through every call (many callers, easy to drift); (d) a memo scoped to one request, keyed by the set itself. Chosen: (d).
- Choice: `Cadence.Fleet.BindingSetHash.scoped/1` keeps up to three `{set, sha}` pairs in the calling process while its function runs, matched with `===`; a set that is not exactly equal is hashed, and nothing is kept after the call (a later call computes with the code loaded then). The review, `Approval.approve/4`, `ActivationExecution.execute/2` and `ActivationRequests.approve/5` open it; `Governance`, `Activations.request`, `Preflight` and the execution hash through `BindingSetHash.content_sha256/1`. It lives in Fleet (area map: authoring) because a package may not hold process state. `Governance.latest_binding_set_version/3` replaces the fetch of the latest set for its version number. `plan_membership` compares the two hydrated sets with `===` before hashing the second.
- Guarantee kept (DEC-R2-1): every build, approve, admit, run and replay still recomputes the hash with today's code and fails closed on a mismatch; only a repeat of the same set within one request is recognised. The runtime's own recompute (`MissionRuntimeSpec.new/1` in the reconciler) is a different process and is not memoised: it is CB-9's "run" check, kept independent on purpose.
- The CPU the review still does under the configuration lock stays there (DEC-ORCH-28 rejected the optimistic plan; `qa/nodes/R145-design.md`). Inside it R145 hydrates the set fewer times (the plan's rows form is not hydrated again; the approve passes its prepared set to the apply as a value, `prepared:`, which lives only for that call).
## DEC-R143-1: uses read the rules and names they show (R143, 2026-12-21)
`ActivationParticipants.uses` for a transport or station needs the rules over it and the names of the spacecraft in the first three items. `Comms.list_routing_rules_using/4` and `Comms.transports_at_stations/3` ask for those; `ActivationParticipants.listed_named/4` reads names through `Fleet.Directory.spacecraft_by_ids/3` in chunks of 12 until three items are found (the count stays the whole list's). Rejected: reading the names of every rule's spacecraft up front (a transport the whole fleet routes over would still read the fleet). Not changed: the spacecraft types list (`profile_routes`, jsonb documents, not fleet-sized), the mission's stations list, and Contacts' `OpenContacts.list` / `booked_ahead` (contact data, not identity).

## DEC-R146-1: the change-set preview's readiness outcome stays mission-wide (R146, 2026-12-21)
`ChangeSetOutcome` reports the mission's readiness verdict and route counts before and after the set. A finding is a cause grouped over the fleet (one framing-drift finding per profile), so its existence after the set depends on unaffected craft too; scoping to the craft the ops touch would change the counts. Kept whole-mission; the preview takes p50 30 ms at 500 craft and 40 ms at 1,000 (data class 500 ms). Rejected: an incremental readiness evaluation (a new model of every rule for a path that is already fast). Revisit if the timing at a checkpoint on a quiet machine fails, starting with `FramingDrift.audit` (it reads the feeding rules and each of those craft in full) and the route id lists, which could be counts plus the ids the ops touch.
## DEC-R144-1: the command counts are one SQL statement; failures count for the lookback, an overdue verification is not in flight (R144, 2026-12-21)
- `Commands.open_summary/2` is replaced by `Commands.open_counts/3` (`Queue.OpenRequests.counts/4`, one statement, five rows at most). Candidates are the live requests (queued, entry or release waiting, verification pending) and the requests touched inside the window; each is classified with the projection's own precedence as a `CASE`, and `Commands`'s Elixir rule stays for `snapshot/3` (rows). The two are held together by `commands/open_counts_test.exs` over every state mix.
- A failed or uncertain request counts only when its last transition is inside `Commands.QueueSource.failure_lookback_s/0` (`config :cadence_attention, :action_queue_failure_lookback_s`, 24 h): the one value the counts and the action queue read. `GET /fleet` `commands.failed` keeps its key and now means failures in that window; `/counts` and the console decoders are unchanged.
- A verification whose window has passed (every pending verifier has a `timeout_at` at or before now) reads as timed out, so `:failed`, not `:in_flight`, in the count and in `snapshot/3`, whether or not the scheduler has written the timeout. A verifier with no `timeout_at` has no window.
- Migration `20261219440001`: partial indexes for the live predicates only (`command_requests_live_idx`, `command_release_attempts_live_idx`). The R37 open-state indexes keep every failure for good. Aged database copy: 125 ms cold and 17 ms warm for the statement with them (320 ms cold before).
- Rejected: acknowledging a failure (new state, endpoint, audit, UI, for a number the console does not show); an `unverified` outcome (a vocabulary change for the console and attention: a product question for the user); dropping `failed` from the counts.
- `release_pending` is counted in `commands.open`: `CommandCounts.queued` is `queued + release_pending` (documented in `docs/apogee/api/ops.md`). The design's open question 4 was a misreading; no finding.

## DEC-ORCH-28: R145's review keeps the pessimistic configuration lock (orchestrator, 2026-12-21)
- R145's open question: the all-fleet review still runs about 1.2 s of CPU at 500 craft (about 2.4 s at 1,000) inside `ConfigurationLock.run`. Should the review turn optimistic: plan on a snapshot with no lock, then re-check under the lock and refuse `:spacecraft_configuration_changed` when something differs?
- **Decision: no.** The review keeps planning under the lock.
  - A whole-fleet review is a rare administrator action. A few seconds of lock, growing linearly, only delays other configuration writes on that one mission, and it never risks a wrong result.
  - The optimistic version adds a new refusal operators would have to retry, plus a re-check of every draft token. That is a second place to get the safety argument wrong. R136 (DEC-ORCH-10) chose the same way for the same reason: ordered pessimistic locks.
- What R145 does instead: it removes the repeated CPU inside the lock.
  - Each read of the 5,000-instance set (`hydrate_rows`) happens once per request, not 2 to 3 times.
  - `plan_membership` uses the definitions the transaction has just written in memory, instead of reading them back and decoding them again.
  - The proof is the same kind as R145's hash test: a test of the count of reads or decodes per review.
- Revisit this decision if MS3c shows the review over about 1 s of lock time at 500 craft at quiet, or if a real mission reports lock waits.

## DEC-ORCH-29: R147's design is approved with conditions (orchestrator, 2026-12-21)
- **Approved (`qa/nodes/R147-design.md`):**
  - (c) in its fallback form, which includes (a), plus (b) in its same-bytes form, done in this node.
  - Plan outside the lock. Under `ConfigurationLock.run`, reuse the plan if nothing it read has changed; otherwise compute the plan under the lock as today.
  - A lost race never produces a new refusal. Draft-token refusals stay exactly as they are.
  - This supersedes DEC-ORCH-28's rejection of the optimistic form. DEC-ORCH-28 rejected it for its new refusal and retry, and the fallback form has neither.
- **Conditions:**
  1. **The phase-two check must cover everything the plan reads.** It may compare the plan's inputs (the active set's id and version, the latest version number, each draft token, the packet definitions' ids and versions) or the set value with `===`. Use whichever is cheaper when measured, but it must be complete. Proof: a property or table test that changes each input between the phases and sees the fallback taken every time. A stale plan is never written.
  2. **Packet definitions persisted before the lock** must be harmless when the review then falls back or fails: content-addressed or immutable per id and version, idempotent, with no orphan that changes any later read. If that cannot be shown, persist them under the lock.
  3. **Keep the read-back of the new set under the lock** (design question 2: no). R145 found that a set held in memory does not always hash the same as its read-back (six `:binding_set_expansion_mismatch` cases), so a sha recorded from memory could make every later approve fail closed. With (b), the read-back and its hash are a few hundred ms.
- **Target:** lock at or under 1 s at 500 craft and about 2 s at 1,000, measured with `lockpoll`. If it is missed, report the number. Do not move the trigger.
## DEC-ORCH-30: strict crawls on the laptop are graded with one worker; three-worker runs are diagnostic (orchestrator, 2026-12-22)
- Evidence: MS3d and MS3e strict crawls (3 workers) showed single requests at 0.4–2.3 s of statement time while load1 rose to 18–47 from the user's own work and the crawl's browsers; R156 and R157 re-ran the same visits with `CRAWL_WORKERS=1` at quiet and found 0 offending (`/fleet` 76 ms against 891 ms; `setup.contact-planning` phone 150–256 ms against 3,033 ms; dashboard snapshot 138–291 ms against 2,663 ms). Statements and plans were the same (QA-MS3e01, QA-MS3e02 rejected).
- Decision: on this laptop a strict crawl is graded only with `CRAWL_WORKERS=1` at quiet (DEC-ORCH-26). A three-worker strict crawl is still run at checkpoints, and its offenders are read through the crawl report's slowest-load column (BUG-R157-1); an offender there is registered only if the single-worker crawl, or a probe with `EXPLAIN (ANALYZE, BUFFERS)`, reproduces it. The median-graded timing crawls are unchanged.
- Not lowered: no limit changed, and the aged sweep and timing crawls still grade every route. Concurrency is measured where it can be isolated (the GitHub-hosted measurement workflow when CI is used again).
- Revisit: when a load or concurrency test is in scope (the user deferred fleet load testing), or when the single-worker crawl shows an offender.

## DEC-R147-1: a review plans before the configuration lock and reuses the plan only for exactly the set it was made for (R147, 2026-12-21)
- Context: MS3c measured the all-fleet review holding the mission's configuration lock for 3,069 of 3,092 ms at 500 craft (7,358 of 7,386 ms at 1,000), with 190 ms of statements. Per stage (`qa/nodes/R147-design.md`): two hashes of the binding set 79 percent, `compress` 9 percent.
- Choice (DEC-ORCH-29): `Review.request_many` runs phase one with no lock and no transaction: the verified read of the active set, the drafts, the next set, and `Governance.plan_binding_set/2` (the packet definitions in their own short transaction, then the membership plan). Phase two, under `ConfigurationLock.run`, derives the next set again from the database by the same functions (`prepare_drafts` checks every token exactly as before) and calls `Governance.persist_binding_set/3`, which uses the plan only if the set is `===` the planned one and plans again otherwise. The active set read in phase one is used only if the active activation has the same set id, version and content hash. A failure in phase one is not an answer: phase two decides. No new refusal, no retry.
- Why the check is complete: the plan is a function of the set (its instances, rules, version and organization) and of packet definitions that are immutable per mission, id and version; the lock compares the set itself, not a stand-in. A draft change, a moved active set, a moved version number and a changed packet resolution all change the set. A change that leaves the set equal (an active set moved to the same content, an unrelated packet definition) changes nothing the plan read. Table test: `activation_hash_work_test.exs`.
- Packet definitions persisted in phase one: `PacketDefinitions.persist` inserts `ON CONFLICT DO NOTHING` on `(mission, id, version)`, never changes a stored version, and refuses other content under the same key; readers look up by exact id and version, and `resolve_versions` reuses a stored version of the same content. An abandoned phase one leaves rows equal to those a later review would write.
- The read-back of the new set and its hash stay under the lock (`Activations.request`, DEC-ORCH-29 condition 3); the request-wide hash memo spans both phases, so the read-back is a comparison with the set already hashed when it equals it.
- The hash (`BindingSet.content_sha256/1`): a packet definition is encoded once per `{packet_definition_id, version}` (`ContentBasis.fragment/1`), found again by that key and used only if it is `===` the term it was built from. Same bytes and digest; 622 to 297 ms at 500 craft.
- Rejected: a Merkle or per-instance form (275 ms against 297 and every stored hash changes); dropping the read-back.

## DEC-R150-1: the aged builder clears the audit read model with the history it truncates; the demand reads its rule columns (R150, 2026-12-21)
- QA-MS3c03 is a builder defect, not a console one: `dev/aged/clean_history.sql` truncated the commanding history and left `workspace.organization_audit_entries`, which an incremental refresh never prunes. The console is not changed (the product has no group delete; a failed read of a gone page stays visible). `clean_history.sql` clears the entries and the build row, so the first refresh after a build is a full rebuild; `invariants.sql` 12a guards it.
- QA-MS3c02: the screen needs the plan's rows (passes by page, unmet spacecraft, a focused spacecraft's entry, the rule words), so the cost was cut per row: the demand reads the eleven requirement-version columns it uses, as maps, not the validated domain struct with its constraint documents. Not done: sending only the unmet spacecraft and reading a focused spacecraft on demand (`qa/nodes/R150-design.md`), because it changes the detail's shape and the focus panel.

## DEC-R152-1: the first-visit cost on the aged restore is cold shared buffers; the restore warms the routes, in `dev/stack` (R152, 2026-12-22)
- QA-MS3d01 is the environment. Same statements, same plans, no lock wait, statistics and visibility map full; the first visit reads blocks from storage (`read=2,933` on the commands `recent` statement) and the second hits the buffers (`hit=`). Evidence in `qa/nodes/R152.md`.
- Fix in tooling: `dev/stack aged restore` (and `up --measure --aged`) now runs `aged_warm`: one pass of `routes.ms3b.txt` (two requests per route, `time_sweep.py --warmup 1 --n 1`, about 11 s) before it hands the stack over. `AGED_WARM=0` skips it.
- It lives in `dev/stack`, not `dev/aged/aged.sh`: the snapshot key is a digest of `dev/aged/*.sh`, so editing that file orphans every snapshot.
- Rejected: `VACUUM (ANALYZE)` after the restore (measured: same `read=` blocks on the first visit; the restored files already carry hint bits, a full visibility map and statistics); `pg_prewarm` (needs an extension in the product database; 2 GB of data against 160 MB of shared buffers, so the routes' pages are the ones to warm anyway); changing a plan (none is wrong).
## DEC-R153-1: an archive and a retired profile are written where the rows are; claims read the keys a claim uses; rows go in as arrays (R153, 2026-12-22)
QA-MS3b03: after R148 a 1,000-op delete preview was a create plus 20% (MS3d: delete p50 502, max 531; update max 443). The profile (`qa/nodes/R153-prof.exs`, eprof and fprof of the preview process) put the remainder in what a delete did to rows it only copies, and in work both update and delete repeated.
- Choice: (1) **Archives and tombstones are `INSERT ... SELECT` from the previous row** (`Comms.TransportArchives`, `ProfileStore.retire_materialized/3`): an archive changes the version, the lifecycle state and one time in the metadata, a profile tombstone the same, so the database copies the row and the run no longer reads the profile's documents (`fetch_provider_profiles`), builds 2,000 changesets, or encodes five jsonb documents per transport back in. The count is checked (a missing previous row or an existing successor writes nothing and is refused as before: `:transport_changed`, `:provider_profile_version_conflict`). The archived struct the run already holds is what it returns, as it returned the struct read back. (2) **A stored claim reads five keys of the stored configuration** (`ListenClaims.Columns`: mode, port, host, `delivery_auth`, `listener`): a claim another transport or profile holds is compared by endpoint, bind, mode and listener choice, never by its allowlist (only the proposed configuration is allowlist-checked, from the configuration itself), so the other keys were decoded for nothing, 2,000 rows a preview. (3) **`normalize_config/1` of the TCP kind is answered from the run's `RunMemo`**: it is a pure function of the settings and one run asked it for the same settings up to three times per op. (4) **`BulkInsert.changesets/3 arrays: true`** sends one array per column (as `insert!/3` does) instead of one bind per value, for the transport and profile versions of a run; changesets still validate every row.
- Rejected: skipping the changesets for transports (their validations are the store's guard on the row, and the cost was the 19,000 dumped values, not the checks); a cache of rows between steps (DEC-R139-1, DEC-R148-1); dropping the `previous` version check (DEC-ORCH-10: a lost race is refused); a materialized claim table or a partial index on the port (a schema change, and the claims read is one statement); not archiving the profile in the same statement as the transport (the profile and the transport retire in one transaction as before).
- Safety: the rows written are the rows the changeset path wrote (`transport_batch_test.exs` compares the archived row and the tombstone column by column with their predecessors); the lock order, the claims, the version check and the claim semantics are unchanged; `transport_batch_test.exs`, `transport_batch_concurrency_test.exs`, `pipeline_batch_hooks_test.exs` and the claims tests pass unchanged.

## DEC-R155-1: the craft a station or transport change can re-route are found by the profile rules that name it (R155, 2026-12-22)
QA-15501: `SpacecraftRoutes.affected/3` listed the mission's whole fleet for any transport create or delete and any station op.
- Choice: a set re-plans the craft its entries name (spacecraft, override, the craft pinned to an edited profile) plus the craft whose **pinned profile version** has a routing rule station entry over a changed station, or over a changed transport. A transport entry contributes its id and the stations in its previous and proposed documents (a station entry without a transport takes the station's transport, so a transport moving or appearing at a station concerns that station's entries). One statement in Fleet, `Spacecraft.ids_routing_over/4`, joins the active craft to the profile versions (`SpacecraftTypeStore.versions_routing_over_query/4`, a subquery, so no feature reads another's schema). Disabled rules and rules an override excludes still count (a superset is harmless: the materializer writes only what changed); the pinned version is used, not the latest, so a craft on an old version is found by the rules it flies.
- Rejected: starting from the existing profile-origin routes over the station (`list_routing_rules_using`): a craft whose route does not exist yet (a station created after the profile, an error cleared) would be missed; the profile rules are the cause of a route, the rows are its effect. Reading the latest profile versions (`ConfigUses`): a pinned older version is what a craft flies. Keeping the whole-fleet list when the set has a station op: a station rename or archive names its station by id like a transport does.
- Safety: a craft without a profile has no profile routes, as before. A craft can only get a profile route from a rule with a station entry, and every such entry is matched by station id or transport id; a transport's own station is read from the entry's documents (the store keeps `ground_station_id` there). `route_replan_scope_test.exs` shows the re-route for the named craft and none for the rest.

## DEC-R158-1: the settlement sweep reads an index of what is still settling; the open-request and counts reads probe by key (R158, 2026-12-22)
QA-MS3f01: the contact settlement sweep, the open-request read of the Commands list and the open-counts read each read pages that grow with the mission's history.
- Choice: (1) `realized_contacts_to_settle_idx` (contacts, `(mission_id, realized_contact_id)` where the settlement state is `settling`); the sweep (`ContactStore.list_settling_candidates/2`) is two statements, the `settling` ones from that index and the contacts ended before settlement existed that are still among `running_ids`, by primary key (a single `OR` cannot use a partial index). `unsettled` keeps its existing `realized_contacts_unsettled_idx`. (2) `command_release_attempts_live_idx` (R144) now holds `release_uncertain` as well, because the open-request read of the Commands list counts an uncertain release as open; with the narrower predicate Postgres could not use it and fell back to `command_release_attempts_open_idx`, which holds every failed release and verification. (3) `OpenRequests.counts/4` reads each candidate's request through a lateral probe (`LIMIT 1`), not a join the planner turned into a scan of the mission's every request.
- Rejected: a `settlement_state` column on `realized_contacts` (a second source of truth beside `metadata`, a backfill and a write path to keep in step, for what a partial expression index on the one existing document gives); a query that starts from the runtime's running ids (the `settling` ones are those a restart lost, which no live process knows); a second partial index on the attempts for the open-request read (two indexes for one set of states); hints or `SET enable_seqscan` (the plan would hold only until the statistics changed); caching the group progress (not history-bound: it follows the members of the page's groups).
- Safety: each index repeats the statement's condition, so a row leaves it when it settles; the plan tests (`settlement_sweep_plan_test.exs`, `open_requests_plan_test.exs` in contacts and commanding) read the rows each scan examined at a small and a large history and fail on the unchanged code.
