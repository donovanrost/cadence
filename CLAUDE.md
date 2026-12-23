We are working on Cadence -- a multi-tenant SaaS platform for managing constellation scale spacecraft operations.
Cadence's architecture is heavily inspired by Cosmos OpenC3, but adapted for Elixir idioms.

Read `docs/TEAM.md` first: it is the charter (ground rules, who owns what, how work flows).

## Code quality

- `mix compile --warnings-as-errors` must pass.
- `mix credo --strict` — we are burning down violations. Leave the codebase better than you found it.
- `mix format` on all touched Elixir files.
- Commit through the precommit hook; never `--no-verify`.
- Tests: run the tests for the area you touched, per app, from the app's directory
  (`cd apps/cadence_fleet && mix test <files>`; the apps are `cadence_platform`, `cadence_mission_runtime`,
  `cadence_attention`, `cadence_models`, `cadence_fleet`, `cadence_data_connections`, `cadence_ground_network`, `cadence_contacts`, `cadence_contact_planning`, `cadence_telemetry`, `cadence_commanding`, `cadence_workspace`, the root `cadence`, `cadence_web` and
  `cadence_simulator`). A test lives in the lowest app that can compile it. Full suites run in CI.
  To run one app from the repo root, use `mix test.<area>` (`platform`, `mission_runtime`, `attention`,
  `models`, `fleet`, `data_connections`, `ground_network`, `contacts`, `contact_planning`, `telemetry`,
  `commanding`, `workspace`), `mix test.root` for the root, and `mix test.planes` for every area's boot and
  no-start suites. Tests that drive several areas are in `apps/cadence/test/cadence/root/integration/`.
- `mix cadence.architecture.check` (`MIX_ENV=test`, from `apps/cadence_web`) must report 0 on every
  count; `scripts/gate backend` runs it.
- Frontend: from `frontend/`, lint, format check, workspace typecheck, the structure checks and the
  tests of the projects you touched (commands in `frontend/AGENTS.md`).

## QA (details: `docs/qa/strategy.md`)

- 500 spacecraft is the floor. A change to a read proves it scales with a scaling test
  (`apps/cadence_web/test/cadence_web/scaling/`, `Scaling.assert_scales`: same statements at 4 and 40).
  A new or changed GET route also runs `endpoint_sweep_scaling_test.exs` (the gate does not; a route that
  needs a query gets a line in `@queries` of `test/support/scaling_endpoints.ex`). A scaling world's listen
  ports come from `Scaling.listen_port_base/1`, never a random draw.
- No whole-fleet reads outside Fleet and Now: ask for names, ids or a page (`fleet-roster-outside-fleet-now`
  lint; the crawler's `fleetReads`).
- Time is the target, query counts are a diagnostic (`x-cadence-db`): add no query ceilings. Time is graded on a
  quiet machine at a checkpoint, not by each change, with nothing else running; a strict crawl is graded
  with `CRAWL_WORKERS=1` (three workers are diagnostic).
- After a migration (yours or one you merged), run `mix db.setup.test` in the app you test (`apps/cadence`
  for `cadence_web`); a stale test database fails with missing columns the code is not to blame for.
- Known findings are registered, not hidden: a strict entry keyed by its `QA-n` in `docs/qa/AUDIT.md`. Never skip,
  weaken or delete a test to pass; when the product passes, the entry fails until you remove it.
- Tests must be fast: REST setup, saved sessions, no fixed waits, one journey per test, small data; measure a browser
  test with `--repeat-each=3` against its budget (`docs/apogee/qa/e2e.md`).
- Rendering is the floor: no `[object Object]`, `undefined`, `NaN` or `Invalid Date` on screen.

## UI rules (non-negotiable)

The console (`frontend/apps/console`, Vue 3 + `@cadence/apogee-ui`) is the only UI (DECISIONS #116).
Apps are headless: they have no pages or surfaces of their own, and the console shows them.
How the console is built: `frontend/apps/console/ARCHITECTURE.md`.

1. **Compose `@/ui`.** Screens use the `Ap*` components from `@cadence/apogee-ui`, imported through
   `@/ui` (with `ApRemote` for remote data). No third-party UI kit, no hand-rolled lookalikes. A
   component only one feature uses stays in that feature; a new shared primitive goes in
   `apogee-ui` (console reviews).
2. **Exactly one `<h1>` per screen, via `<ApPageHeader>`.** One `<main>`, a labelled `<nav>`, the
   shell's `<header>`. Ops screens you act from fit the viewport and scroll their panes; setup,
   reading and admin screens scroll `main`.
3. **Decode everything.** Every response goes through a reader from `@/api` `decoders`; types are
   inferred from readers. Closed vocabularies use `known`/`knownText`, ids are branded, errors are the
   closed `ApiResult` union handled exhaustively. One function per endpoint in `features/<area>/api.ts`.
4. **Remote state through `useRemoteQuery` and `<ApRemote>`.** Loading, failure and retry are shown,
   never skipped. Live data comes from the one socket (`@/live`); when `useConnection()` isn't `live`,
   show data as stale, never as nominal.
5. **Words.** Speak flight (AOS, LOS, pass, uplink, GO / HOLD / NO-GO), never "items" or "records".
   Name + SCID on every target row, never a dash for an identity. Times and numbers only through
   the `@/ui` formatters (UTC with `Z`, `T−`/`T+`). Word maps are keyed by the vocabulary's union.
   Source: `docs/apogee/ux/design-language.md` §4, §8.
6. **Accessibility.** WCAG 2.1 AA (axe clean). State is mark + color + word and reads in grayscale.
   Real elements, every icon-only control labelled, focus never lost to `<body>`, menus and sheets
   per the kit. Source: `docs/apogee/ux/design-language.md` §6 and `docs/apogee/ux/a11y-checklist.md`.
7. **500 spacecraft is the floor.** No per-spacecraft requests from the client; ask the server for
   the aggregate or a page. Long lists paginate or virtualize. Group identical findings by cause.
8. **Real data only.** If the backend lacks something, add it or show an honest empty state. No
   fixtures or invented numbers in the console.
9. **Row navigation is the Name-cell link.** In an `ApTable` (or list), the Name cell is a
   `RouterLink` to the row's page; never a whole-row click. Secondary actions go in one
   `ApMenuButton` per row, and only when there are real ones beyond View (drop a View-only menu).
   Never put several action buttons in one cell.
10. **No file over 400 lines.** `test:tools` enforces it with a shrink-only baseline; split by
   concern before you get there.
11. **Read the most similar existing screen first** and match its patterns.

## Architecture quick reference

**Areas (ADR-026, built).** The code is organised by product area. Each area is its own OTP application under
`apps/`, and every module in it is `Cadence.<Area>.<Feature>...`; the namespace is the classification
(`docs/architecture/context-dependency-policy.md`). The root `apps/cadence` is only the composition
(`Cadence.Application`, `RootComposition`, `ExtensionCatalog`, smoke checks, root Mix tasks, integration
tests); `apps/cadence_web` is the console edge and `apps/cadence_simulator` the provider simulator. Every
area app has a `README.md` (what it owns, its features, contracts, registrations, schema, dependencies).

| Area (app) | Owns |
| --- | --- |
| `Cadence.Platform` (`cadence_platform`) | tenancy, identity (`Scope`, `Accounts`, `Auth`), policy, jobs, secrets, observability, event bus, operational events, scoped settings storage, the architecture checker; no flight logic |
| `Cadence.MissionRuntime` (`cadence_mission_runtime`) | the shared live-execution engine: partitions, protocol, provider adapters, ingress journal and archive, transport and uplink sessions, capability registry. Names no other area; areas plug in |
| `Cadence.Attention` (`cadence_attention`) | what needs an operator: the issue contract, ranking and grouping by cause, acknowledge/resolve/retry. Areas register sources and actors |
| `Cadence.Models` (`cadence_models`) | what a spacecraft is and speaks: command and telemetry catalog, mission models, declarations, plans, submitted revisions |
| `Cadence.Fleet` (`cadence_fleet`) | which spacecraft we fly and how they are configured: spacecraft, types, assignments, source endpoints, change sets, governance, activation, model promotion, the application framework, the per-mission process tree, the fleet directory |
| `Cadence.DataConnections` (`cadence_data_connections`) | where a mission's data lives: data-source definitions and bindings, credentials, health probes, watermarks, managed stores |
| `Cadence.GroundNetwork` (`cadence_ground_network`) | stations, providers and accounts, comms (transports, routing, link profiles), element sets, ephemeris, pass prediction, provider clients and events, delivery listeners |
| `Cadence.Contacts` (`cadence_contacts`) | a pass from booking to settlement: `Bookings`, `Schedule`, `Execution`, `Settlement` |
| `Cadence.ContactPlanning` (`cadence_contact_planning`) | requirements, planning policies, plans and their approval, the planner, repairs, plan execution |
| `Cadence.Telemetry` (`cadence_telemetry`) | telemetry storage and query, observations, limits, alarms, derived telemetry, packet bindings and decom, monitoring config |
| `Cadence.Commanding` (`cadence_commanding`) | command requests, approval, the queue, release, dispatch, verification, groups, the COP-1 uplink gateway (a runtime plug-in) |
| `Cadence.Workspace` (`cadence_workspace`) | dashboards and their engine, composed screens, event log, timeline, organization audit, settings, search |
| `packages/*` | pure libraries: `ccsds`, `xtce`, `sgp4`, `cadence_catalog`, `cadence_boundary`, `cadence_semantics`, `cadence_capabilities`, `cadence_flight_types`, `cadence_contributions` |

**Direction (ADR-026 section 2 with the two X0 amendments; each app's `mix.exs` is the source and Mix
enforces it).** An area may depend on the areas listed, on Platform and on the libraries:

| From | May depend on |
| --- | --- |
| web | every area |
| `workspace` | every other area |
| `commanding` | models, fleet, ground network, contacts, **telemetry**, mission runtime, attention |
| `contact_planning` | fleet, ground network, contacts, attention |
| `telemetry` | models, fleet, data connections, mission runtime, attention |
| `contacts` | fleet, ground network, **data connections**, mission runtime, attention |
| `ground_network` | models, fleet, mission runtime, attention |
| `fleet` | models, mission runtime, attention |
| `data_connections` | mission runtime |
| `mission_runtime`, `models`, `attention` | Platform and libraries only |
| Platform | libraries only; nothing in `apps/` |

The two bold edges are the amendments (commanding reads telemetry for verifiers; contacts reads the source
watermark). Nothing in an area depends on web or the root. An upstream area never names a downstream one:
it defines a behaviour (a `Contracts.*` module with `@callback`s) and the downstream area is registered
in a `config :cadence_<upstream>, :<key>` list that only the root's composition block names. Mission
runtime and Attention know no area; their lists (`:runtime_plugins`, `:attention_sources`,
`:attention_actors`, `:attention_directory`) are the composition.

**Roles inside an area.** The planes survive as roles, recorded per feature in the area map
(`apps/cadence_platform/priv/architecture/area_map.exs`, `{area, role}`): `authoring` (what is allowed
and wanted), `orchestration` (what happens now or next), `runtime` (live execution), `read` (screen
queries and projections). Authoring never calls runtime code; runtime is reached only through the exact
specs orchestration pushes into the Mission runtime; runtime plug-ins are
`Cadence.<Area>.<Feature>.Runtime.*` and may use only the Mission runtime, Platform, packages and
`Contracts`. A new feature needs its area-map entry in the same commit.

**Per area:** its Postgres schema (`@schema_prefix` on every schema module; Attention has no tables), its
baseline (`apps/cadence_<area>/priv/repo/<area>/`; `mix cadence.db.migrate` runs the baselines of the apps
on the code path in baseline order, and `scripts/db/verify_baselines.sh` checks that each area's stack migrates alone; `--adr026-proof` also reruns the one-off comparison with the pre-ADR-026 tree), test database
(`cadence_test_<app>_<partition>`: a stack of the area's schema and the schemas of the areas it depends on;
`full` for the root, web and the simulator) and config namespace (`config :cadence_<area>`, in the app's
`config/layer.exs`; only the root's composition block names a higher area's module).

**Where things go.**
- Reach another area only through a feature's top module (`Cadence.Commanding.Queue`) or its
  `Contracts.*` types (a port another area implements lives under the owning feature's `Contracts`).
  Schemas are private to their feature.
- A screen query is one statement in the screen's own area, and may join any of that area's tables in any
  role. Never merge another area's results in Elixir to satisfy a rule.
- The only cross-schema read is the **fleet directory**: views `fleet.fleet_spacecraft_directory` and
  `fleet.fleet_source_endpoint_directory` (Name + SCID identity), plus the `Fleet.Contracts` refs. Other
  areas join identity through the views; live nodes get identity by push.
- Cross-area screens (several areas on one screen) are composed in Workspace through registered
  contributions (dashboard observable kinds, organization audit sources, settings sections, attention
  sources), never by Workspace reading another area's tables.
- A feature has one name, in its area (`Cadence.Commanding.Queue`). No delegate facades, aliases or root
  `Cadence` facade; call the owning module.
- Pure code several areas need goes in a package (no Repo, processes, ETS or schemas).
- Fix a wrong-way dependency by moving the decision, adding a `Contracts.*` type, having the orchestrating
  area pass the value down, or registering a behaviour the downstream area implements. There is no
  baseline: `mix cadence.architecture.check` must report nothing (`--siblings` lists the informational
  sibling-internal references inside one area).

**Console API:** `/api/v1` (session-cookie authenticated, CSRF header on writes, JSON 401),
the console socket at `/socket`. The server checks org/mission scope and authorization on
every endpoint; client capability checks only hide affordances.

**Console serving:** Phoenix serves `/console/*` (`CadenceWeb.Console.Shell`). In dev, Phoenix stays
the origin and loads modules from the Vite dev server on `127.0.0.1:5181`.
