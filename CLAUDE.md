We are working on Cadence -- a multi-tenant SaaS platform for managing constellation scale spacecraft operations.
Cadence's architecture is heavily inspired by Cosmos OpenC3, but adapted for Elixir idioms.

Read `docs/TEAM.md` first: it is the charter (ground rules, who owns what, how work flows).

## Code quality

- `mix compile --warnings-as-errors` must pass.
- `mix credo --strict` — we are burning down violations. Leave the codebase better than you found it.
- `mix format` on all touched Elixir files.
- Tests: run the tests for the area you touched, per app, from the app's directory
  (`cd apps/cadence_fleet && mix test <files>`; the apps are `cadence_platform`, `cadence_mission_runtime`,
  `cadence_attention`, `cadence_models`, `cadence_fleet`, `cadence_data_connections`, `cadence_ground_network`, `cadence_contacts`, `cadence_contact_planning`, `cadence_telemetry`, `cadence_commanding`, `cadence_workspace`, the root `cadence`, `cadence_web` and
  `cadence_simulator`). A test lives in the lowest app that can compile it. Full suites run in CI.
  To run one app from the repo root, use `mix test.platform|mission_runtime|attention|models|fleet|data_connections|ground_network|contacts|contact_planning|telemetry|commanding|workspace` (or
  `mix test.planes` for the no-start suites). Tests that drive several areas are in
  `apps/cadence/test/cadence/root/integration/`.
- `mix cadence.architecture.check` (`MIX_ENV=test`, from `apps/cadence_web`) must report 0 on every
  count; `scripts/gate backend` runs it.
- Frontend: from `frontend/`, lint, format check, workspace typecheck, the structure checks and the
  tests of the projects you touched (commands in `frontend/AGENTS.md`).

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

**Areas (ADR-026).** Each product area is its own OTP application under `apps/`, and every module in it is
`Cadence.<Area>.<Feature>...`; the namespace is the classification
(`docs/architecture/context-dependency-policy.md`). Inside an area, the planes are roles (authoring,
orchestration, runtime, read), recorded per feature in the area map
(`apps/cadence_platform/priv/architecture/area_map.exs`). The root `apps/cadence` is only the composition
(`Cadence.Application`, `RootComposition`, `ExtensionCatalog`, smoke checks, root Mix tasks, integration
tests); `apps/cadence_web` is the console edge and `apps/cadence_simulator` the provider simulator.

| Area (app) | Owns |
| --- | --- |
| `Cadence.MissionRuntime` (`cadence_mission_runtime`) | the mission runtime area (ADR-026): the engine, ingress, protocol, provider adapters, replay; plug-ins register through `config :cadence_mission_runtime, :runtime_plugins` |
| `Cadence.Attention` (`cadence_attention`) | the attention area (ADR-026): what needs an operator, as issues from registered sources and actors; no processes; registrations through `config :cadence_attention, :attention_sources`, `:attention_actors`, `:attention_directory` |
| `Cadence.Models` (`cadence_models`) | the models area (ADR-026): the catalog and the mission models authored over it, packet definitions, the revision-plan cache; `Models.Application` starts the cache; registrations through `config :cadence_models, :job_handlers` |
| `Cadence.Fleet` (`cadence_fleet`) | the fleet area (ADR-026), first half: spacecraft, types, configuration change sets, activation, governance, the fleet directory; the orchestration and read halves join at E4b; registrations through `config :cadence_fleet` |
| `Cadence.DataConnections` (`cadence_data_connections`) | the data connections area (ADR-026): data sources, credentials, managed resources and their operations and writes, source health, state and watermarks, the probe scheduler; `DataConnections.Application` starts its supervisor; registrations through `config :cadence_data_connections` |
| `Cadence.GroundNetwork` (`cadence_ground_network`) | the ground network area (ADR-026), ground stations, providers and their accounts, credentials, grants and audit, comms and link profiles, provider events and cursors, ephemeris and pass prediction, delivery listeners; `GroundNetwork.Application` checks the outbound allowlist and starts its supervisor; registrations through `config :cadence_ground_network` |
| `Cadence.Contacts` (`cadence_contacts`) | the contacts area (ADR-026), the contact ledger and its scheduler (`Schedule`), provider bookings (`Bookings`), what is recorded after a contact ends (`Settlement`), the realized-contact engine (`Execution`), uplink qualification and readiness, pass screens and their attention sources; `Contacts.Application` starts its supervisor; registrations through `config :cadence_contacts` |
| `Cadence.ContactPlanning` (`cadence_contact_planning`) | the contact planning area (ADR-026), contact requirements, planning policies, contact plans, their approval, supersession and updates, the planner with its automation, repairs and plan execution (`Planner`), the planning screens and attention sources; it runs no processes; registrations through `config :cadence_contact_planning` |
| `Cadence.Telemetry` (`cadence_telemetry`) | the telemetry area (ADR-026): telemetry storage, history stores and latest values, semantics, limits, alarms, derived telemetry, the telemetry query, packet bindings and decommutation, monitoring and replay orchestration, the telemetry screens, audit and attention sources; its runtime plug-ins start under the Mission runtime supervisor; registrations through `config :cadence_telemetry` |
| `Cadence.Commanding` (`cadence_commanding`) | the commanding area (ADR-026): command requests and their approval (`Requests`), the command queue with release, dispatch and verification (`Queue`), command groups, the uplink gateway and its runtime plug-in (`Uplink`), the command screens, audit and attention sources; `Commanding.Application` starts its supervisor; registrations through `config :cadence_commanding` |
| `Cadence.Workspace` (`cadence_workspace`) | the workspace area (ADR-026): dashboards (their definitions in `DashboardDefinitions`, the engine in `Dashboards`), the composed screens (fleet status, spacecraft and mission screens, readiness), settings, the organization audit and event log, the mission events and the attention directory; `Workspace.Application` starts its supervisors; registrations through `config :cadence_workspace` |
| `Cadence.Platform` (`cadence_platform`) | tenancy, identity (`Scope`, `Accounts`, `Auth`), infrastructure; no flight logic |
| `packages/*` | pure libraries: `ccsds`, `xtce`, `sgp4`, `cadence_catalog`, `cadence_boundary`, `cadence_semantics`, `cadence_capabilities`, `cadence_flight_types`, `cadence_contributions` |

Direction (ADR-026 section 2; `.workspace.exs` is the one source, Mix enforces it): an area may depend on
Platform, the libraries, `attention`'s top module and the areas below it: the Mission runtime, Models and
Data connections depend on no other area; Fleet on Models; Ground network on Fleet; Contacts on Fleet,
Ground network and Data connections; Contact planning on those and Contacts; Telemetry on Models, Fleet
and Data connections; Commanding on Models, Fleet, Ground network, Contacts and Telemetry; Workspace on
every area; web on all of them. Platform depends on nothing in `apps/`. Nothing in an area depends on web.
The checker enforces the rest (cross-area edges, role edges, cycles).

**Per area:** its Postgres schema (`@schema_prefix` on every schema module), its baseline
(`apps/cadence_<area>/priv/repo/<area>/`; `mix cadence.db.migrate` runs the baselines of the apps on the
code path, and `scripts/db/verify_baselines.sh` proves them), test database
(`cadence_test_<app>_<partition>`, holding the area's schema and the schemas of the areas it depends on;
`full` for the root, web and the simulator) and config namespace (`config :cadence_<area>`, in the
app's `config/layer.exs`; only the root's composition block names a higher area's module). A test goes in the
lowest app that can compile it.

**Where things go.**
- Reach another area only through a feature's top module (`Cadence.Commanding.Queue`) or its
  `Contracts.*` types. Schemas are private to their feature; only Reads reads another feature's tables.
- A screen query spanning features is one statement in the screen's area, never Elixir-side merging.
- A feature has one name, in its area (`Cadence.Commanding.Queue`). No delegate facades, aliases or root
  `Cadence` facade; call the owning module.
- Pure code several layers need goes in a package (no Repo, processes, ETS or schemas).
- Fix a wrong-way dependency by moving the decision, adding a `Contracts.*` type, or having the
  orchestrating area pass the value down. There is no baseline: `mix cadence.architecture.check` must report nothing.

**Console API:** `/api/v1` (session-cookie authenticated, CSRF header on writes, JSON 401),
the console socket at `/socket`. The server checks org/mission scope and authorization on
every endpoint; client capability checks only hide affordances.

**Console serving:** Phoenix serves `/console/*` (`CadenceWeb.Console.Shell`). In dev, Phoenix stays
the origin and loads modules from the Vite dev server on `127.0.0.1:5181`.
