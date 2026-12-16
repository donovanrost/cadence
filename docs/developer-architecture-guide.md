---
title: Developer Architecture Guide
tags: [developer, architecture, runtime, persistence, simulator, onboarding]
status: active
created: 2026-04-03
updated: 2026-12-13
---

# Developer Architecture Guide

This guide is the developer-facing companion to the ADRs in
[`docs/decisions`](./decisions/_index.md). The ADRs define accepted
architecture decisions. This document explains how those decisions currently
show up in the codebase, how the main runtime and persistence paths are laid
out, and what development patterns we want contributors to follow.

For task-oriented workflows, see the
[How-To Guides](./how-to/_index.md).

For the runtime substrate and capability model specifically, see
[Understand the Runtime Substrate and Capabilities](./how-to/understand-the-runtime-substrate-and-capabilities.md).

Use this guide when you need to answer questions like:

- where does a new runtime concern belong?
- should a new record be persisted in Postgres, archived, or kept in memory?
- what is on the hot path for telemetry ingress?
- how should providers, runtime workers, and simulator tooling interact?

If this guide and the ADRs ever disagree, the ADRs win. If this guide and the
code disagree, the code is the current reality and this document should be
updated in the same change.

## 1. System Shape

Cadence is a multi-tenant platform organised by **product area**, with a Platform underneath the
areas. The authority model (authoring never reaches live execution directly; orchestration builds exact
specs and pushes them; the runtime runs only from what it was handed) is defined by
[ADR-015](./decisions/015-management-control-data-plane-architecture.md) and kept as the *roles* inside
each area. How the code is laid out is [ADR-026](./decisions/026-product-areas.md), which amends
[ADR-025](./decisions/025-three-planes-platform-and-libraries.md) (planes became roles inside areas);
the dependency rules are in the
[area and context dependency policy](./architecture/context-dependency-policy.md). The decisions taken
while building the areas are in `docs/architecture/area-split-decisions.md`, and the earlier layer
history in [plane-split-decisions](./architecture/plane-split-decisions.md).

At the Workspace project level:

- `apps/cadence_platform` holds tenancy, identity and infrastructure, and one app per product area holds
  the domain: `cadence_mission_runtime`, `cadence_attention`, `cadence_models`, `cadence_fleet`,
  `cadence_data_connections`, `cadence_ground_network`, `cadence_contacts`, `cadence_contact_planning`,
  `cadence_telemetry`, `cadence_commanding` and `cadence_workspace` (ADR-026). Each is its own OTP
  application with its own tests, config, Postgres schema and README; inside an area the plane is the
  role of a feature (authoring, orchestration, runtime, read), declared in the area map.
- `apps/cadence` is the composition root: `Cadence.Application`, `Cadence.RootComposition`,
  `Cadence.ExtensionCatalog`, the smoke checks, the Mix tasks that need the whole system, and the
  integration tests that wire several areas together.
- `apps/cadence_web` contains the Phoenix API, the console socket and the console shell.
- `apps/cadence_simulator` contains the independently runnable external ground
  network simulator.
- `packages/*` are pure libraries (no Repo, processes, ETS or schemas):
  - `ccsds`: protocol primitives shared with external peers;
  - `xtce`: XTCE 1.3 parsing and offline schema validation;
  - `sgp4`: orbit propagation;
  - `cadence_catalog`: source-format adapters and the catalog and Mission Model compiler;
  - `cadence_boundary` (`Cadence.Boundary`): ids, content digests, fingerprints, key normalisation;
  - `cadence_semantics` (`Cadence.Semantics`): the pure evaluator for parameters, algorithms,
    monitoring and derived telemetry;
  - `cadence_capabilities` (`Cadence.Capability`): capability definitions, registry, bindings and
    selectors;
  - `cadence_flight_types` (`Cadence.Flight`): data-source, raw-evidence, listen-endpoint and
    provider-response vocabulary.

In an area app every module is `Cadence.<Area>.<Feature>...`:

| Area | Owns |
| --- | --- |
| `Cadence.MissionRuntime` | the runtime substrate: engine, ingress, protocol, provider adapters, replay |
| `Cadence.Attention` | what needs an operator: issues from registered sources and actors |
| `Cadence.Models` | the catalog and the mission models authored over it |
| `Cadence.Fleet` | spacecraft, configuration change sets, activation, governance, mission control |
| `Cadence.DataConnections` | data sources, credentials, managed resources, source health |
| `Cadence.GroundNetwork` | ground stations, providers, comms and link profiles, ephemeris, delivery listeners |
| `Cadence.Contacts` | the contact ledger, scheduler, bookings, settlement, realized-contact execution |
| `Cadence.ContactPlanning` | contact requirements, planning policies, plans, the planner |
| `Cadence.Telemetry` | telemetry storage and query, semantics, limits, alarms, monitoring, derived telemetry |
| `Cadence.Commanding` | command requests, the command queue, groups, the uplink gateway |
| `Cadence.Workspace` | dashboards, the composed screens, settings, audit and the event log |
| `Cadence.Platform` | tenancy, identity, infrastructure; no flight logic |

Composition (`Cadence.Application`, `Cadence.RootComposition`, `Cadence.ExtensionCatalog`, smoke
checks, Mix tasks) sits outside the areas, in `apps/cadence`. The web app is the transport edge: it parses
requests and calls an area's public surface or Platform.

The most important architectural rules:

1. **Mission meaning is governed by mission-scoped configuration, not by transport artifacts
   alone.**
2. **The namespace is the classification.** A module's area is its name (`Cadence.<Area>.<Feature>`);
   its role is in the area map.
3. **Dependencies run one way** (the table in section 1.1). An upstream area never names a downstream
   one: it defines a behaviour and the downstream area is registered at composition.
4. **Runtime runs from what orchestration hands it:** an exact spec, an identified push, or a leased
   push (ADR-025 section 6). It never reads authored configuration. Runtime plug-ins
   (`Cadence.<Area>.<Feature>.Runtime.*`) may use only the Mission runtime, Platform, packages and
   `Contracts`.
5. **Screen queries live in the area that owns the screen** and may join any of that area's tables in
   one statement. The only cross-schema read is the fleet directory (spacecraft and source endpoint
   identity, views in Fleet's schema).

### 1.1 Direction

This is ADR-026 section 2 with the two amendments the code forced (DEC-X0-2): Commanding may depend on
Telemetry (command verifiers read telemetry points) and Contacts on Data connections (settlement reads
the source watermark). Both are acyclic.

| From | May depend on |
| --- | --- |
| web | every area's public surface, Platform, libraries |
| `workspace` | every other area, Platform, libraries |
| `commanding` | models, fleet, ground network, contacts, telemetry, mission runtime, attention, Platform, libraries |
| `contact_planning` | fleet, ground network, contacts, attention, Platform, libraries |
| `telemetry` | models, fleet, data connections, mission runtime, attention, Platform, libraries |
| `contacts` | fleet, ground network, data connections, mission runtime, attention, Platform, libraries |
| `ground_network` | models, fleet, mission runtime, attention, Platform, libraries |
| `fleet` | models, mission runtime, attention, Platform, libraries |
| `data_connections` | mission runtime, Platform, libraries |
| `mission_runtime`, `models`, `attention` | Platform, libraries |
| Platform | libraries |

`.workspace.exs` and each app's `mix.exs` are the source of this matrix.

Mix enforces the direction: an area app does not depend on an app above it or on the root, so a
wrong-way reference fails `mix compile --warnings-as-errors`, and `mix workspace.check` refuses the
dependency in `mix.exs`. `mix cadence.architecture.check` enforces what Mix cannot see (the surface,
schema ownership, raw SQL tables and cross-schema reads, schema prefixes, config inversion, roles inside
an area, area cycles, Contracts purity, library purity); `scripts/gate backend` runs it. The area map,
`apps/cadence_platform/priv/architecture/area_map.exs`, lists every feature's `{area, role}`; a new
feature needs its entry in the same commit.

### 1.1a Running an area's tests

Run an app's tests from its own directory: `cd apps/cadence_platform && mix test`, likewise
each area app, and `apps/cadence` for the
root and integration tests (add test file paths relative to that app to narrow the run). `mix test`
creates and migrates the app's own test database first. Each app's stack has its own database,
`cadence_test_<stack>_<partition>`, where `<stack>` is the app's name without `cadence_` (`platform`,
`fleet`, ...) and `full` for the root, web and simulator, which run the whole node. The partition is `MIX_TEST_PARTITION`.
From the repo root, `mix test.platform`, `mix test.fleet`, ... (one per area) and `mix test.root` run
one app's suite (an area's also runs its no-start `plane_test/<area>/` files), `mix test.planes` runs the no-start suites alone, and a plain `mix test`
runs everything. Tests tagged `:scale` and `:questdb` are excluded by default; see
`scripts/ci/run_scale_tests.py` for the scale selection, which spans every app.

Migrations are per area: `apps/cadence_<area>/priv/repo/<area>/` holds that area's baseline and later
migrations, and every table lives in its area's Postgres schema (`platform`, `mission_runtime`, `models`,
`fleet`, `data_connections`, `ground_network`, `contacts`, `contact_planning`, `telemetry`, `commanding`,
`workspace`). `mix cadence.db.migrate` (from any app) runs the directories of the apps on its code path,
in baseline order; `mix db.setup.test` creates and migrates the test database.

A test file lives in the lowest app that can compile it, because every module it references (and
every support module it uses) lives in that app or below. A test that drives several areas, or
needs several areas' test support (a runtime case with Commanding's `RunningMissionsTestSupport`),
is an integration test in `apps/cadence/test/cadence/root/integration/`, and pins its home with
`# planes:home root`. Support modules follow the same rule. `scripts/architecture/check_test_homes.exs`
checks it from the compiled graph (run it in an app under `MIX_ENV=test`) and must report 0. A test of a lower area that must name a higher area's module
(for example to assert its supervisor is not running) names it as a string
(`Cadence.TestSupport.NotRunning`), because a module name is a compile-time reference.

Cases: `Cadence.DataCase` (Platform: the sandbox), `Cadence.RuntimeCase`, `Cadence.ConfigCase` and
`Cadence.ProcessDataCase` (Telemetry's support, over the mission runtime). A test above Contacts passes
`support: Cadence.RunningMissionsTestSupport` so the case also stops the running missions and contact
settlers. `mix test` starts the app under test and the apps below it. An area's no-start `plane_test`
files start its supervisors by hand with the application down and assert no higher area came up.

### 1.2 Where a new thing goes

1. **Pick the area** by the product concern, using the table above (and the area's `README.md`). One
   change works inside one area unless it is a seam between areas.
2. **Pick the role** inside it:
   - a decision about what is allowed or wanted (validation, approval, policy, authoring): `authoring`;
     it hands the result down as a `Contracts.*` value;
   - a decision about what happens now or next (execute, schedule, retry, reconcile, qualify):
     `orchestration`; it also builds the specs, pushes and leases the runtime runs from;
   - live execution (sockets, ordered ingress, decoding, encoding, current values, limits, delivery
     adapters): `runtime`, as a plug-in under `Cadence.<Area>.<Feature>.Runtime.*` that the Mission
     runtime loads from the registered `:runtime_plugins` list. If runtime needs a value authoring
     owns, orchestration passes it in;
   - a screen, list, status or timeline: `read`, in the area that owns the screen. If it needs several
     of that area's tables, it is one statement that joins them. Do not merge several owners' results
     in Elixir to appease a dependency rule.
3. **Cross-area needs** go through the owner's top module or `Contracts.*`. Spacecraft identity comes from
   the fleet directory views (a join) or `Fleet.Contracts` refs. A screen that spans areas is composed
   in Workspace through registered contributions (dashboard observable kinds, organization-audit
   sources, settings sections, attention sources), not by reading another area's tables.
4. **Upstream needs downstream behaviour:** define a behaviour in the upstream feature's `Contracts`,
   have the downstream area implement it, and register it under `config :cadence_<upstream>, :<key>` in the
   root's composition block (activation participants, booking-outcome listeners, pass contributions,
   attention sources are examples).
5. **Tenancy, identity, a bus, jobs, secrets, observability**: Platform. **Pure flight code several areas
   need** (evaluation, definitions, vocabulary): a package.
6. **A feature has one name, in its area.** Do not add a delegate facade or compatibility alias.
7. **A new button next to a read** calls the owning feature's application service; it does not update a
   projection row.

## 2. Runtime Scopes

The accepted runtime scope model comes from
[ADR-001](./decisions/001-mission-scoped-runtime-and-selector-model.md),
[ADR-005](./decisions/005-runtime-partitioning-and-workload-isolation.md), and
[ADR-006](./decisions/006-contact-link-and-transport-runtime-model.md).

The scopes matter because they determine where code and state belong.

### Organization

- Tenant boundary
- Owns missions, identities, and authored records
- Not a hot runtime scope

### Mission

- Semantic root of the runtime
- Owns active basis, selectors, source endpoints, spacecraft associations, and
  mission-scoped operational meaning
- Root runtime workers live under `Cadence.MissionRuntime.Engine`

### Realized contact and path

- Operational scope for live link activity
- Path-local provider and transport workers live here
- A path can have provider adapters and transport runtimes attached to it

### Source endpoint

- Default live partition identity for ingress semantics
- The runtime commonly reasons about live traffic in terms of
  `source_endpoint_ref`

Do not treat `APID`, port number, or one specific provider transport as the
semantic root. Those are inputs to mission-scoped interpretation.

## 3. Provider Boundary

The provider model is defined by
[ADR-012](./decisions/012-provider-adapter-and-ground-station-simulator-model.md).

Provider integration spans three deliberately separate responsibilities:

- provider account, credential, grant, and mission-provider administration is
  Ground network authoring work;
- provider capabilities, inventory, opportunities, reservations, and recovery
  use the orchestration-role `Cadence.GroundNetwork.Providers.Client` boundary (its canonical types
  are under `Cadence.GroundNetwork.Providers`); and
- live data delivery uses path-local provider adapters in the Mission runtime.

Runtime provider adapters own:

- external socket or session lifecycle
- connect/listen/accept logic
- provider-native framing into ingress message units
- provider-local metadata
- transport-local status and error reporting

Runtime provider adapters do **not** own:

- mission semantic interpretation
- selector matching
- telemetry extraction
- command approval or release policy
- durable persistence strategy

The current TCP provider implementation is
`Cadence.MissionRuntime.ProviderAdapters.TCPSocket`.

When adding a new provider data adapter, the correct question is:

> How do I convert external I/O into canonical Cadence ingress or transport
> events?

Not:

> How do I reimplement mission logic or provider reservation policy inside the
> delivery adapter?

## 4. Telemetry Ingress Path

The current downlink path is intentionally split into an ordered execution lane
and an async persistence lane.

### 4.1 Ordered live lane

Current flow:

1. A provider receives bytes from an external system.
2. The provider turns those bytes into fixed-size message units or transport
   events.
3. The provider enqueues those units into a path-local
   `Cadence.MissionRuntime.Engine.ProviderIngressExecutor`.
4. The executor performs the mission-facing live work:
   - source resolution
   - runtime processing
   - current-value updates for hot-path-safe backends
5. The executor emits a compact processed batch to the async persistence
   projector.

This ordered lane is the place where latency matters most.

### 4.2 Async sink lanes

The current implementation routes several durable side effects through
`Cadence.MissionRuntime.Engine.IngressPersistenceProjector`. ADR-019 accepts a more explicit
target: raw archive replication, protocol archive, telemetry history, and sparse
operational-event projection have separate sink contracts, acknowledgements,
retry state, and observability.

Those responsibilities include:

- archive writes
- protocol anomaly writes
- history store writes
- current-value fallback writes for non-hot-path-safe backends
- other low-rate projections that are not required to complete inline

Each required sink is backpressured by bytes, items, and oldest-work age. The
provider and executor prefer bounded flow over unbounded memory growth, while a
slow sink remains identifiable instead of disappearing behind one generic
projector backlog.

The generic projector remains migration code while these sink contracts are
introduced. Do not add another high-rate effect to it.

### 4.3 Why this split exists

We explicitly moved away from the earlier model where one ingress step tried to
do everything synchronously:

- full Postgres writes
- current-value updates
- sample history writes
- frame and packet record writes
- dispatch persistence

That approach made Postgres the hot-path bottleneck and made throughput tuning
much harder than it needed to be.

## 5. Storage Tiers

One of the main lessons from the telemetry performance work is that not all
operational data belongs in the same storage system.

Cadence now uses multiple storage tiers.

| Concern | Default runtime backend | Hot path? | Notes |
| --- | --- | --- | --- |
| Current telemetry values | `Cadence.Telemetry.Storage.CurrentValueStore.ETS` | Yes | Runtime state, latest-per-point reads |
| Telemetry sample history | `Cadence.Telemetry.Storage.HistoryStore.Noop` | No | Pluggable; Postgres compatibility exists for tests |
| Raw ingress evidence | `Cadence.MissionRuntime.IngressArchive.FileSystem` | Async projector | Filesystem archive plus lightweight index rows |
| Packet and frame records | `Cadence.MissionRuntime.Protocol.RecordArchive.FileSystem` | Async projector | Archive-oriented, not default OLTP rows |
| Protocol anomalies | Postgres | Async projector | Low-rate operational facts worth querying live |
| Numerical ingress/runtime metrics | OpenTelemetry metrics backend | No | Histograms, counters, and gauges; never one operational-event row per observation |
| Authoring and orchestration records | Postgres | N/A | Missions, governed configuration, approvals, activations, reservations, queues, and lifecycle state |

### 5.1 Current value store

`Cadence.Telemetry.Storage.CurrentValueStore` is a behavior. The default runtime
backend is ETS.

This is runtime state, not a canonical history store.

Use this when the question is:

- what is the latest value right now?

Do not use it as a durable history mechanism.

### 5.2 History store

`Cadence.Telemetry.Storage.HistoryStore` is also a behavior. Runtime defaults to
`Noop`, because full telemetry history does not belong in the synchronous live
path by default.

### 5.3 Ingress and protocol archives

High-rate append-only artifacts are archived through explicit archive
boundaries:

- `Cadence.MissionRuntime.IngressArchive`
- `Cadence.MissionRuntime.Protocol.RecordArchive`

Those default to filesystem segment writers in runtime and use Postgres-backed
compatibility implementations in tests.

These archives exist because raw evidence and packet/frame artifacts are much
closer to event or recording data than to OLTP control-plane data.

### 5.4 What should not be default OLTP data

As a working rule:

- current values are runtime state
- history and raw evidence are archive data
- high-rate per-packet/per-frame decisions are usually archive or event-stream
  data
- low-rate anomalies and control-plane state are good Postgres candidates

`ingress.processing_latency_ms` is a numerical observation. It belongs in
runtime health and the metrics/time-series boundary. Only a sparse transition,
such as entering or clearing a sustained latency alarm, belongs in the
operational event spine.

This rule is more important than any one backend implementation.

## 6. Replay Model

Replay should not depend on live OLTP tables as its primary data source.

The intended replay basis is:

1. durable archived ingress and protocol artifacts
2. governed mission configuration and active/runtime materializations
3. explicit replay scope selection

The replay path in `Cadence.MissionRuntime.Replay` already reads through archive abstractions
instead of assuming raw evidence is always stored as Postgres rows.

When designing a new historical feature, prefer:

- archive + lightweight discovery index

over:

- large permanent Postgres rowsets on the live path

## 7. Development Patterns

These patterns are the practical rules we want developers to follow.

### 7.1 Keep Postgres off the hot path unless the record is truly operational

Before adding a new write, ask:

- Is this a low-rate operational fact that must be queryable live?
- Or is this archive, replay, or forensic data?

If it is archive or forensic data, it should probably go behind an archive
boundary or event stream, not directly into live OLTP tables.

### 7.2 Keep provider adapters narrow

Providers should own I/O. Runtime workers should own mission logic.

If a provider change needs to know too much about selectors, dispatch, replay,
or activation, the boundary is probably wrong.

### 7.3 Preserve ordering only where semantics require it

The ordered lane should stay as small as practical.

Good ordered-lane work:

- transport framing into ingress message units
- source resolution
- runtime processing
- immediate current-value updates

Good async work:

- archive flush
- Postgres projections
- analytics-like views
- UI/event fan-out

### 7.4 Prefer bounded backpressure over unbounded buffering

We explicitly chose backpressure and queue watermarks instead of letting the
provider, executor, or projector grow without limit.

When adding a new async stage, include:

- queue depth visibility
- oldest buffered age if buffering is time-based
- high/low watermarks or other bounded flow control

### 7.5 Add observability with the stage

If you add a new hot-path stage or queue, add:

- snapshot visibility
- profiler visibility, if it materially affects ingress timing
- enough counters to tell whether that stage is saturated or merely noisy

### 7.6 Keep compatibility backends explicit

Several subsystems have a runtime backend and a compatibility backend:

- current value store
- history store
- ingress archive
- protocol record archive

That is intentional.

Compatibility backends are useful for:

- tests
- migration
- temporary bridging to older assumptions

They should not silently become the production default again.

## 8. Developer Tooling Workflow

The preferred local workflow is profile-driven.

### 8.1 Start Cadence

Run the server as a named node when you want to use the profiler tasks:

```bash
dev/stack up
```

### 8.2 Optional environment administrator

Cadence supports an environment-backed platform administrator for development
and operator-directed administration.

Relevant environment variables:

- `CADENCE_ADMIN_EMAIL`
- `CADENCE_ADMIN_PASSWORD`
- `CADENCE_ADMIN_DISPLAY_NAME` (optional)
- `CADENCE_ADMIN_MODE_TTL_SECONDS` (optional)

Email and password must be set together. The reserved administrator exists only
while they are configured, signs in through the normal browser form, and enters
admin mode immediately. Durable users granted platform-admin eligibility must
reauthenticate before entering admin mode.

### 8.3 Run the external simulator

Start the provider simulator in its own application directory and BEAM:

```bash
cd apps/cadence_simulator
CADENCE_SIMULATOR_HTTP_ENABLED=true mix run --no-halt
```

Cadence neither supervises this process nor exposes simulator administration in
its web UI. Configure its scheduling API and telemetry delivery settings on an
ordinary mission provider profile.

See [Simulator Provider Integration Flow](simulator_provider_integration_flow.md)
for the complete setup.

### 8.4 Runtime profiling

The Cadence-owned profiler task remains available for inspecting a running
Cadence node:

```bash
mise exec -- mix cadence.profile demo_spacecraft
```

Named profiler defaults live under `dev/profiles`. These files are Cadence-side
developer tooling, not simulator lifecycle configuration.

### 8.5 Provider integration boundary

The simulator implements a provider-style HTTP control API. Cadence discovers
opportunities and reserves contacts through the provider client configured on
the mission's `ProviderProfile`. Telemetry then arrives through the same
contact-time TCP ingress used by other providers.

The simulator may use authenticated runtime lookup to discover an already
realized contact's runtime endpoint. It must not create or administer
Cadence mission resources.

## 9. Where Code Lives

When adding new code, these are the first places to look. Paths are under the area app's `lib/cadence`
(`apps/cadence_<area>/lib/cadence/<area>/<feature>`) unless they start with `apps/` or `packages/`. Every
area app's `README.md` lists its features by role, its contracts and what it registers.

### By area

- `apps/cadence_platform`: tenancy, identity and infrastructure (`platform/persistence`, `platform/repo`,
  `platform/event_bus`, `platform/operational_events`, `platform/segment_archive`) and the architecture
  checker (`platform/architecture`, the area map in `priv/architecture/area_map.exs`).
- `apps/cadence_mission_runtime`: the live-execution engine (`mission_runtime/engine`, workers under
  `Cadence.MissionRuntime.Engine`), `ingress`, `ingress_journal`, `ingress_archive`, `protocol`,
  `provider_adapters` (the path-local delivery adapters), `replay`, `capabilities`.
- `apps/cadence_attention`: the issue contract (`attention/issues`).
- `apps/cadence_models`, `cadence_fleet`, `cadence_data_connections`, `cadence_ground_network`,
  `cadence_contacts`, `cadence_contact_planning`, `cadence_telemetry`, `cadence_commanding`,
  `cadence_workspace`: one product area each. A feature folder holds its authoring, orchestration, read
  and (under `runtime/`) plug-in code, with `contracts/` for what other areas may name.
- `apps/cadence/lib/cadence`: `application.ex`, `root_composition.ex`, `extension_catalog.ex`,
  `smoke/` (composition) and `apps/cadence/lib/mix/tasks` (the root's Mix tasks);
  `apps/cadence/config/config.exs` holds the composition block (the registered lists).

### Runtime and supervision

- Each area app that runs processes starts its own tree (`Cadence.Platform.Supervisor`,
  `Cadence.MissionRuntime.Supervisor`, `Cadence.Fleet.Supervisor`, `Cadence.Contacts.Supervisor`,
  `Cadence.Commanding.Supervisor`, `Cadence.Workspace.Supervisor`, ...), in OTP dependency order.
  `apps/cadence`'s `application.ex` then starts the job supervisor, the post-start steps and the
  drain hook.
- `mission_runtime/engine` for mission, contact and path workers; Fleet owns the per-mission process
  tree (`fleet/mission_control`).

### Provider adapters

- `cadence_mission_runtime/.../provider_adapters`: path-local delivery adapters (runtime).
- `cadence_ground_network/.../provider_clients` and `providers`: provider clients and their
  canonical types (orchestration).
- `cadence_ground_network/.../provider_accounts`, `provider_credentials`, `provider_grants`:
  provider administration (authoring).

### Persistence and archive boundaries

- `cadence_platform`: `platform/persistence`, `platform/repo`, `platform/segment_archive`
- `cadence_mission_runtime`: `mission_runtime/ingress_archive`, `mission_runtime/protocol/record_archive*`
- `cadence_telemetry`: `telemetry/storage/current_value_store*`, `telemetry/point_history*`

### Web/API boundary

- `apps/cadence_web/lib/cadence_web` (console controllers are grouped by area under
  `console/<area>/`)

### Libraries

- `packages/ccsds/lib/ccsds`, `packages/xtce`, `packages/sgp4`
- `packages/cadence_catalog`, `packages/cadence_boundary`, `packages/cadence_semantics`,
  `packages/cadence_capabilities`, `packages/cadence_flight_types`

### External simulator

- `apps/cadence_simulator/lib/cadence_simulator`

## 10. Documentation Expectations

Architectural work should update docs in the same change.

Use this rough rule:

- new long-lived architectural rule or boundary: update or add an ADR
- current implementation shape or developer workflow: update this guide
- narrow debugging or operator flow: update a focused how-to document

This guide is intended to be the first document a developer reads after the
README. Keep it current enough that new contributors can answer:

- how the system is divided into areas, and which area and role a new module belongs to
- where hot-path code belongs
- how data should be stored
- how to run and profile the system locally
