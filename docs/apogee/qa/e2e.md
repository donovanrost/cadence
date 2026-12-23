# Console e2e suite

Location: `frontend/apps/console/e2e/` + `frontend/apps/console/playwright.config.ts` (qa owns
both; lead owns the app's `package.json` / tsconfig wiring). Runner: `@playwright/test` 1.62.1
(same version as the workspace `playwright` catalog entry), headless Chromium as pinned by that
Playwright version (`pnpm exec playwright install chromium` once locally).

## Run it

Needs the live dev stack (see [dev environment](../../dev-environment.md)); e2e is **not** in the workspace `test` script.
Check `uptime` first: above a 1-minute load of 16, run single specs, not the whole suite.

```sh
cd frontend/apps/console                      # under `mise exec --`, against a stack that is up
corepack pnpm test:e2e                        # routine run: desktop, desktop-serial, the a11y diagonal pair, scale at 1,000 (budget 3 min)
corepack pnpm test:e2e:full                   # milestone run: all four a11y projects, scale at 500 and 1,000 (budget 5 min)
corepack pnpm test:e2e:scale                  # the scale project alone (it never shares the machine)
corepack pnpm exec playwright test now        # one spec by name (or -g "phone" for one test)
E2E_MUTATE=1 corepack pnpm exec playwright test changes catalog-import   # writes
E2E_WORKERS=3 …                               # forces a worker count (see Speed)
```

`test:e2e` runs everything except `scale` in one pooled `playwright test`, then `scale` alone on one
worker, and prints the run total against its budget (`e2e/run.ts`).

**The CI way, locally.** `dev/stack up --measure` brings up the shape of CI's `console-e2e` job on
loopback: the production console build served by Phoenix, `CADENCE_CI_SERVER=1`, CI's seed env
(`EARENDIL_SEED_APPROVE_CONFIGURATION=0`, `EARENDIL_SEED_COMMAND_FIXTURE=1`) and 500 spacecraft
(`EARENDIL_SPACECRAFT_COUNT=1000` for stress). Then, with the slot's values from `mise.local.toml`:

```sh
cd frontend/apps/console
CI=1 BASE_URL=http://127.0.0.1:<PORT> E2E_ORG_ID=$(sed -n 1p ../../../var/stack/seed.ids) \
  E2E_MISSION_ID=$(sed -n 2p ../../../var/stack/seed.ids) \
  corepack pnpm exec playwright test --project=desktop
```

For a measurement run with every spacecraft active (it seeds the command fixture too, like `ci`) use `dev/stack up --measure --profile=reference`; seed variables exported in your shell override either profile.

Use this, not the Vite-served stack, for any timing; `dev/stack down` stops it.

**When.** Run the routine suite on your own stack when you add or touch a browser test, and the full
run at a milestone on a quiet machine. The suite is run on laptops, so it has to be fast: a test you add
or touch is measured (`--repeat-each=3`) and its time quoted against its budget. CI does not run the
budgeted suite yet ([QA strategy](../../qa/strategy.md), "What is not done yet"). The speed rules are
in the next section.

Report: `frontend/apps/console/playwright-report/index.html`; failure screenshots in
`test-results/` (both gitignored, as is `e2e/.auth/`). A trace is recorded on failure only when `CI` is set or `E2E_TRACE=on`; a local run records none
(recording costs about a tenth of every test's time, R154), so set `E2E_TRACE=on` when a local failure needs one
(the `CI=1` run above records too).

**Writes.** By default the suite writes nothing permanent. Staged changes it creates carry the
`QA-E2E` marker and are discarded after each test, and specs skip when someone else has changes
staged. `E2E_MUTATE=1` enables the tests that create permanent records: the change-set apply
round-trip (rename EARENDIL-499 and back, r2/r3), a catalog re-import of `demo_spacecraft.yaml`,
planning-policy versions, and the K1 submit race (a template version plus, if needed, a draft).

## Speed

Nobody runs a slow suite. Every test has a time budget, a run has a wall budget, and a test over
its budget fails. The numbers are in `docs/qa/targets.json` (`test_performance`); the code is
`e2e/support/budget.ts`. Where the two meet, the code is what is enforced (`budget.test.ts` checks the
journey, a11y, scale, setup and mutate classes against the file).

**The rules.** These hold for every browser test you write or touch:

- **Set up through the REST API, never through the UI.** A test clicks only through the journey it is
  about. Seed state with `page.request` or the support helpers.
- **Reuse sessions.** Use the persona's saved `storageState`; sign in inside a test only when sign-in
  is the subject (`e2e-no-sign-in-in-tests`).
- **No fixed waits.** No `waitForTimeout`, no `networkidle`, no timers. Wait for a role or text
  locator, `body[data-shell-ready]`, the screen-ready mark (`waitForScreen`) or a specific response.
- **Parallel by default.** A spec runs in `desktop-serial` only if it stages a change set (see "Specs
  that touch shared state"); say why in the spec.
- **One journey per test, small data.** Assert on the seeded data; do not create hundreds of rows to
  test one row. Scale behaviour belongs to the `scale` project and the crawler.
- **Measure it.** `--repeat-each=3`, median and max against the class budget. A test over its budget
  is a defect you fix; only a keyed finding in `docs/qa/AUDIT.md` puts it on the allowlist.

**Per test.** The class comes from the project (and an `@mutate` tag), never from the test.

| Class | Projects | Warn | Fail |
| --- | --- | --- | --- |
| journey | `desktop`, `desktop-serial` | 3 s | 5 s |
| a11y | `a11y-*` | 5 s | 8 s |
| scale | `scale` | 6 s | 10 s |
| setup | `setup` (sign-in) | 1 s | 5 s |
| mutate | tests tagged `@mutate` (permanent writes) | 10 s | 20 s |
| crawl | `crawl`, `crawl-prepare` (one visit) | 5 s | 20 s |
| confirm | tests tagged `@confirm` (20-load confirmation of one offender) | 60 s | 120 s |

The `budget` auto fixture in `support/fixtures.ts` fails a test in place over its fail line, so the
HTML report shows it red with the message. `support/budget-reporter.ts` prints the summary (the
format every node report uses: per project the tests, wall, median, p95, slowest, warns, fails and
allowlisted) as `BUDGET-SUMMARY`, writes `test-results/budget.json`, and turns the run red for a
test that was over budget even if the spec bypassed the fixture. Over a project's wall budget (at
the default workers) also fails.

**Wall.** Routine run 3 min (180 s), full run 5 min (300 s suite budget). Per project at the default workers: desktop 30 s,
desktop-serial 15 s, a11y desktop 50 s, a11y phone 40 s, scale 60 s routine and 120 s full.

**Fresh stack, then measure.** A browser budget is taken on a fresh `dev/stack reset --measure` (the
`ci` profile; a `reference` reset also seeds the alarm fixture) with `E2E_WORKERS=3 --repeat-each=3`,
after `scripts/qa/measure/quiet_wait.sh` and with nothing else running (DEC-ORCH-26); a reporter wall
covers the three repeats, so one repeat is wall / 3. A stack that was last built for dev needs
`CADENCE_CI_SERVER=1 mix compile --force` in `apps/cadence_web` first
([QA strategy](../../qa/strategy.md#how-to-measure-on-a-laptop)).

**Workers.** Half the cores, between 2 and 3 (3 on this 8-core machine; DEC-T2-1: 4 and 6 doubled per-test times and broke budgets), and 2 when the 1-minute load is
above 0.75 x cores; the summary prints which and the load. `E2E_WORKERS` forces a count. Wall budgets are enforced only at
the default. `desktop-serial` and `scale` are `workers: 1` in the config; `scale` also runs alone.

**Timeouts.** 30 s per test, 5 s `expect`, 15 s for a screen to be ready, `maxFailures: 10` (a stack
that is down ends the run after ten failures, not after every test has burned 30 s).

**a11y.** The routine run covers the diagonal pair, `a11y-desktop-admin` and `a11y-phone-member`. All
four run in a full run, and whenever the diff touches the a11y specs and their helpers, the shell
(`src/shell`), `src/ui.ts` or `@cadence/apogee-ui`: `e2e/run.ts` reads that from `git diff` against
`--base` (default `$E2E_DIFF_BASE`, `$GATE_BASE`, `origin/develop`); an unreadable diff runs all four.
`--project=a11y-desktop-member` always works.

**Scale.** Every load is cold (its own browser context) and nothing is traced or recorded. The routine
run is 1,000 only (`E2E_SCALE_SIZES=1000`, 6 tests); the full and measurement runs set `500,1000`;
`E2E_SCALE_LOADS=5` for a measurement run. The probe times the frames the app is given: install it
after `serveScaledFleet`. (Before T2 it hooked `WebSocket.prototype.onmessage`, which Playwright's
socket mock also uses for its own inner socket, so it timed the server's frames and waited about
10 s per load for the next one.)

**The allowlist** (`support/budget-allowlist.ts`). A test over its budget because of a finding in
`docs/qa/AUDIT.md` has an entry keyed `QA-<n>` with a ceiling (today's worst plus 25%). It is strict: when
the test fits its class budget the entry is `stale` and fails until you remove it, when it exceeds its
ceiling it fails, and `budget.test.ts` fails for an entry whose test no longer exists. Entries only
shrink; nobody adds one without a finding.

**Skips.** A skip states why: `test.skip(condition, "reason")`. A skip with no reason fails the run
(it reads as a pass and takes no time, so it hides lost coverage). The summary counts skips per project.

**The bans** (ast-grep, `frontend/ast-grep/README.md`), over `apps/console/e2e/**`:

| Rule | Instead |
| --- | --- |
| `e2e-no-fixed-wait` (`waitForTimeout`) | a role or text locator, `waitForScreen`, a response |
| `e2e-no-networkidle` | `waitForScreen` |
| `e2e-no-raw-timer` (`setTimeout`, `setInterval`, also in `page.evaluate`) | wait for a state |
| `e2e-no-sign-in-in-tests` | the persona's saved `storageState` (`shell.e2e.ts` is the one spec whose subject is the session) |
| `e2e-no-raised-timeout` (`test.setTimeout`, `test.slow`) | make the test faster; the two long mutate specs are on a shrink-only baseline |
| `e2e-test-from-fixtures` | import `test` and `expect` from `support/fixtures.ts` |

**Measuring a test.** `playwright test <spec> --repeat-each=3`, read the list reporter's times or
`test-results/budget.json`, and quote the median and the max against the class budget.

## Personas

Sessions are saved per persona by `e2e/auth.setup.ts` (users seeded by `dev/seed/qa.exs`).
The default is `admin`; switch with `test.use({ storageState: storageStateFor("operator") })`.

| Key | User | Use for |
| --- | --- | --- |
| `admin` | env administrator (platform admin; signs in outside admin mode, steps up with `enterAdminModeByApi`) | default |
| `operator` | `qa-operator@example.com`, member | capability gating (no admin actions) |
| `second` | `qa-second@example.com`, member | second operator / approver |
| `orgAdmin` | `qa-org-admin@example.com`, organization admin | admin UI without platform admin (default) |
| `orgAdmin2` | `qa-org-admin-2@example.com`, organization admin | approvals the author can't give (#38, policy versions) |

The persona password comes from `E2E_PERSONA_PASSWORD` and the admin password from
`CADENCE_ADMIN_PASSWORD`; `dev/stack env` writes both to the gitignored `mise.local.toml`.
Run Playwright through `mise exec --` so it reads the same credentials as the seeds. `BASE_URL`
defaults to the slot's Phoenix URL.

## Specs that touch shared state

- Run CI without `E2E_MUTATE`. With it unset, permanent writes in `changes`, `catalog-import`,
  `planning-policy`, and `planning-submit-race` are skipped.
- `changes`, `setup-stations`, and `setup-add-spacecraft` stage a `QA-E2E` change set and discard
  it. Each skips if another change set is staged. Run these in the serial Playwright project on
  one shard with one worker against a given server.
- Other specs are read-only or use `page.route` fixtures and can run in parallel.

## Layout

| File | Purpose |
| --- | --- |
| `support/fixtures.ts` | `test`/`expect` with an **auto fixture that fails the test** on page errors, console errors, or app requests that fail or return ≥400. Allow expected ones with `test.use({ allowedDiagnostics: allow(/…/, /…/) })` (one RegExp: Playwright reads arrays as `[value, options]`) |
| `support/console.ts` | `openConsole(page, path)` (waits for `body[data-shell-ready]`), `missionPath`, `missionApi` (route globs), `jsonData` / `jsonProblem` |
| `support/sign-in.ts` | `signInByApi` saves a persona's session without a page (used by `auth.setup.ts`); `signIn` drives the console's own `/sign-in` page |
| `support/env.ts` | `BASE_URL`, personas, seeded demo ids/slugs |
| `support/accessibility.ts` | `expectAccessible(page, { exclude })`: axe WCAG 2.1 A/AA |
| `support/fleet.ts` | `routeDegradedNow`: real `/fleet` rows with synthetic states, plus a contract-shaped `/action-queue` from the same fleet |
| `support/alarms.ts` | `/alarms` fixture with server-side filtering (Investigate B1/B4) |
| `support/episodes.ts` | Stateful alarm-episode fixture (acknowledge/assign, injectable failures) and a read-only list fixture |
| `support/budget.ts`, `budget-allowlist.ts`, `budget-reporter.ts`, `skips.ts`, `run-plan.ts` | Time budgets and their judge, the strict allowlist, the summary reporter, the skip guard, and what a routine or full run covers (`e2e/run.ts`) |
| `support/config.ts` | Change-set API helpers: stage a rename, QA-only discard, foreign-staged guard |
| `support/planning.ts` | Contact-planning helpers: `utcDay`, `plansForDay`, `bumpTemplate` (a rule change "from another tab") |

## Coverage

| Spec | Screen / journey | Data |
| --- | --- | --- |
| `shell` | Shell contract, capability-gated nav | real |
| `now` | J1 Now | fixture over real fleet + action queue |
| `investigate`, `investigate-lifecycle` | J2 Investigate, alarm lifecycle (decision 6) | real history; alarm + episode fixtures |
| `alarms` | Ops › Alarms (episodes) | episode fixture |
| `palette` | J5 ⌘K query line, chords | real |
| `telemetry` | Telemetry explore | real history |
| `setup-readiness` | S1 Readiness | real + fixtures |
| `setup-spacecraft`, `setup-detail`, `setup-add-spacecraft` | S2 directory, detail, wizard; profiles; catalog index | real |
| `catalog-import` | S3 import | real (upload opt-in) |
| `changes`, `setup-stations` | Change sets (decision 1), stations edit/add | real, staged then discarded (apply opt-in) |
| `planning-requirements`, `planning-policy` | CP1 contact rules, CP2 planning policy | real (policy versions opt-in) |
| `planning-submit-race` | K1 submit loses a race with a template change: 409 `plan_superseded`, nothing booked | real, opt-in (saves a template version, which supersedes every open draft, so it skips while another day has a live draft; drafts today+4 if needed) |

## Conventions

- Import `test`/`expect` from `./support/fixtures.ts`, not `@playwright/test`, so the
  diagnostics guard, the rendering sweep and the time budget apply (`e2e-test-from-fixtures`).
- Set up through the REST API, reuse the persona's `storageState`, wait for a condition (never a
  time), and keep one journey per test: see Speed.
- Locate by role and accessible name. If a control can't be found that way, that's an accessibility
  bug: file it rather than adding a `data-testid`.
- Assert on seeded real data (Reflect Orbital / Earendil), never on canvas sample values.
- Each journey spec covers: happy path, empty state, error state (`page.route` → 4xx/5xx),
  keyboard completion of the primary action, and `expectAccessible`.
- A known defect is a `test.fail(true, "qa issue #N: …")` test; it flips (and fails loudly) when
  fixed, which is the signal to remove the marker and close the issue.

## Shell contract (agreed with lead; see frontend/apps/console/ARCHITECTURE.md)

1. `/console` signed out → redirect to `/sign-in`.
2. Signed in, `/console` renders a `banner` landmark showing the current org **and** mission names
   (takeover routes show them in the takeover header instead, ux U19).
3. A labelled `navigation`, one `main`, exactly one `h1` per screen.
4. Any `/console/*` path returns 200 + the SPA index on full reload.
5. No console errors and no app request ≥400 on load.
6. axe WCAG 2.1 AA clean.

## Waiting for a screen

Wait for the screen, not for time: `waitForScreen(page, "ops.fleet")` from `e2e/support/screen.ts`
waits for `body[data-screen-ready]` (route resolved, no read pending, first live frame applied).
After an action that navigates, read `readScreenSeq(page)` first and pass `{ after }`, so the
previous screen's mark cannot satisfy the wait. A `degraded` screen (a read failed) fails the wait
unless the test passes `allow: ["degraded"]`; a screen never ready fails with the components still
pending. Tests never assert a ready time (the crawler and Faro measure it). No `waitForTimeout`,
no `networkidle`.

## The crawler (D2a)

`pnpm test:crawl` (from `frontend/apps/console`, under `mise exec --`) visits **every console route once per persona** and records, per visit, the route, persona, ready state, time and gate outcome. It is not part of the routine suite (`desktop`, `a11y-*`, `scale`); run it on a stack that is up, for reference conditions `dev/stack up --measure`.

- **The inventory is generated, never listed.** `e2e/support/crawl-routes.test.ts` loads the real router with `import.meta.env.DEV` off (so `kit` is absent, as in the built console) and dumps its route table to `e2e/.crawl/routes.json`. `crawl-prepare` (`e2e/crawl/prepare.crawl.ts`) fills every route parameter over REST (`e2e/crawl/fill.ts`: the endpoint that lists the entity and the field that names the first one) and writes `e2e/.crawl/inventory.json`. A new route is crawled with no edit. A new parameter with no filler (or a new optional segment not in `UNFILLED_OPTIONAL` with a reason) fails the unit test and the prepare step, naming the route; an entity the seed lacks fails prepare, listing every empty kind at once.
- **Personas** (`e2e/crawl/personas.ts`): `orgAdmin`, `operator`, `admin` (platform admin mode, one step-up in prepare) and `anonymous`. `second` and `orgAdmin2` are checked to hold the same capabilities as the persona that stands for them. The **gating table** (`GATES`) says which routes a persona should find gated; a gate the page shows that the table does not predict is an `unexpected-gate`, a predicted gate that is absent is a `missing-gate`. Both fail the visit. When a route is correctly gated for a persona, change `GATES`, not the visit.
- **A visit** is a fresh context with the persona's saved session, waits on `waitForScreen(..., { allow: ["degraded", "stale"] })` (a `never` ready fails, naming the pending reads) and writes `test-results/crawl/visits/*.json`; `merge.ts` merges them into `var/qa/crawl/crawl-<UTC>-<condition>-inventory.json` (format in `e2e/crawl/record.ts`). 

## The crawler measures (D2b)

Each visit now measures and judges. `pnpm test:crawl` (or `CRAWL_MODE=timing pnpm test:crawl` for timing-grade numbers) runs preflight (production console build, the quiet-machine check), the route dump, prepare and the visits, then writes a report to `var/qa/crawl/crawl-<UTC>-<condition>-<mode>.json` and a readable `.md` beside it. The raw per-visit files (every load) go to `~/qa-artifacts/crawl/<id>/`, outside git.

- **A visit** (`e2e/crawl/visit.ts`): a fresh context (cold HTTP cache) takes a cold load, then 3 warm hops (the operator takes 1 and escalates to 3 above 70% of its limit), each a router navigation in the booted app entered from the `account` screen (not-found for `account`), then the rendering sweep (`renderingSweep`, once, on the last load) and, for `orgAdmin`, the scripted interactions (palette, sort, filter, open a row; lab INP). Nothing is intercepted. Every load records `screen-rest`, `bootMs`, long tasks and TBT (a `PerformanceObserver` in the page, `probe.ts`), layout shift, the `/api/v1` requests of its window (Resource Timing: count, wire and decoded bytes, serial depth and chain, the slowest with `x-request-id` and the `traceparent` trace id, which is null while Faro is off) and fan-out (repeated endpoint, distinct spacecraft in the URLs).
- **Judging** (`judge.ts`): limits come from `docs/qa/targets.json` by class and condition (`targets.ts`; a missing key fails loudly; the report records the file's version and sha-256). Warm gates on the max of the warm hops, cold on the max of the cold loads taken (1; `CRAWL_MODE=timing` takes 3 for the ops class, DEC-D1-1). Layout shift is graded on cold loads only (a warm hop enters from the anchor's shell, which itself shifts the layout; DEC-D2b-1). A visit is red with the judge's text for any offender.
- **Known findings** (`e2e/crawl/known-findings.ts`, `CRAWL_KNOWN`): `{finding, visit, persona, class, check, ceiling | match}`. Strict and shrink-only: a numeric entry holds up to its `ceiling` (the worst value plus 25%); when the check passes again the entry is `stale` and the visit fails until it is removed; a list check (`errors`, `rendering`, ...) covers only the messages its `match` covers; an entry for a visit not in the inventory fails prepare. Nothing is added without a finding in `docs/qa/AUDIT.md`.
- **Compare**: the report ends with a comparison against the newest earlier report of the same condition and mode (`CRAWL_COMPARE=<path>` to choose, `CRAWL_COMPARE_FORCE=1` across conditions). Thresholds are in `compare.ts`.
- **Confirm**: `sh e2e/crawl/run.sh --confirm <report.json>` re-runs only that report's offenders with 20 warm and 20 cold loads and writes `confirm-<UTC>-<condition>-<mode>.json`: an offender is `confirmed` when the p95 of its 20 loads is over the limit, `not-confirmed` otherwise (noise, not a finding).
- **A craft in contact** (`CRAWL_IN_CONTACT=1`, not the default; QA-12501): the default crawl reads the alarm fixture's craft at rest, because the seed waits for its pass to end. With `CRAWL_IN_CONTACT=1 CRAWL_ONLY=ops.spacecraft sh e2e/crawl/run.sh`, `run.sh` first books a fresh 300 s downlink pass over REST on the spacecraft whose pass begins soonest (`dev/seed/earendil_streaming_pass.exs`, which reuses the alarm fixture's booking), waits for that craft's first alarm (up to 120 s after AOS). Every craft's values cross a limit at AOS, so a craft with no alarm lost its start: the booking takes the earliest offer with no `listener_overlap` (a station listener takes one connection, `dev/seed/earendil_offer_pick.exs`), and if no alarm comes anyway it books another craft's pass, up to 3 times (BUG-R126-2), and writes the craft and the pass's end to `e2e/.crawl/in-contact.json`; `crawl-prepare` then crawls that craft (`fill.ts` `inContact`) instead of the first alarm's. After the visits `e2e/crawl/in-contact.ts check` fails the run when the pass ended before they did (the crawl would have read a craft at rest). Every run books another craft's pass, so each run needs about 15 to 120 s of waiting for AOS plus the visits (about 1 minute); the judge is the same strict one (serial depth, layout shift).
- Env: `CRAWL_MODE` (`sweep` | `timing`), `CRAWL_IN_CONTACT=1`, `CRAWL_ONLY`, `CRAWL_PERSONAS`, `CRAWL_WARM_LOADS`, `CRAWL_COLD_LOADS`, `CRAWL_COLD_CLASSES`, `CRAWL_VIEWPORT` (`phone`), `CRAWL_CONDITION`, `CRAWL_WORKERS` (default: the e2e default, 1 in timing mode), `CRAWL_OUT`, `CRAWL_RAW`, `CRAWL_ALLOW_BUSY=1` (timing on a busy machine; the report says so).
