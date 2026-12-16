---
title: "ADR-025: Three Planes, a Platform, Libraries, and the Read Edge"
aliases: [three planes and platform, plane namespaces, plane split]
tags: [adr, architecture, management-plane, control-plane, data-plane, platform]
status: accepted
created: 2026-12-12
---

# ADR-025: Three Planes, a Platform, Libraries, and the Read Edge

## Status

Accepted; amended by [ADR-026](026-product-areas.md) (the planes became roles inside product areas, and
the layer apps were replaced by area apps). Stages 1 and 2 were complete. Proposed 2026-12-12. Stage 1 put every module under its layer's
namespace inside `:cadence` and made the public-surface rule strict for every feature. Stage 2
extracted the five layer applications and gave each layer its own Postgres schema and migrations
(see [Stage 2 as built](#stage-2-as-built)). It amends
[ADR-015](015-management-control-data-plane-architecture.md) and replaces three
of its choices:
- where the read side sits;
- where identity and tenancy sit;
- how plane membership is expressed in code.

ADR-015's authority model is unchanged and still holds. It defines what
management, control and data each decide; the handoff, reconciliation and
state-ownership rules; and the test-isolation goals.

## Context

This section describes the code as it was on 2026-12-12, before stage 1.

ADR-015 defined three authority planes, plus a read side and archives as
"cross-cutting structures". The code that grew from it doesn't have three
planes. In `Cadence.Architecture.PlaneBoundary` it has **eight categories**:

| Category | Files on 2026-12-12 |
|---|---|
| management | 425 |
| projections (the read side) | 420 |
| control | 315 |
| data | 305 |
| shared | 98 |
| platform | 68 |
| adapter | 40 |
| composition | 17 |

Five problems follow from this:

1. **Plane membership is a ledger, not a location.** About 1,330 of the 1,688
   core files live outside a plane namespace. They get their plane from 403
   hand-kept path entries. A reader can't tell a module's plane from its name.
2. **Eleven feature folders span more than one plane.** For example,
   `commanding/` holds control 48, management 7 and data 1 files, and
   `contacts/` holds control 79, management 18 and data 3. The plane
   namespaces themselves partly hold delegate facades, such as
   `Management.DataSources` (39 `defdelegate`s and no logic) and the
   `LegacyCommanding` alias in `Control.Commanding`.
3. **The read side behaves as a fourth plane.** It is the largest category
   and has its own allowed directions.
4. **"Shared" is a fifth category with no rule.** Measured: 96 of its 98 files
   are pure (no Repo, no processes, no schemas, about 10k lines). They are
   vocabulary that both management and data need: semantic evaluation,
   capability definitions, and value types.
5. **The data plane is called `Cadence.Runtime`.** It also does not yet run
   only from exact specs: it reads management configuration (capabilities,
   comms, catalog, data sources) at runtime.

Cadence has no production deployment and no users. Breaking changes to modules,
APIs, the console, persisted jobs and dev databases are acceptable.

## Decision

### 1. The layers

```text
  EDGE       cadence_web (API, socket)  ·  Cadence.Reads
  PLANES     Cadence.Management ◄── Cadence.Control ──► Cadence.Data
  PLATFORM   Cadence.Platform
  LIBRARIES  packages/*
```

**`Cadence.Management`** decides what is allowed and what is wanted (ADR-015 §1),
except for tenancy and identity.
- Catalog, mission models, governance, change sets, comms setup, spacecraft and
  spacecraft types, source endpoints.
- Application definitions and installations, capability configuration,
  extensions.
- The authoring and approval half of each operational feature:
  - command requests, approvals and policy;
  - contact requirements, plans, policies and approvals;
  - contact profiles, paths and bindings;
  - provider accounts, credentials, grants and audit;
  - activation requests;
  - managed-resource and data-source definitions;
  - dashboard definitions, versions, sharing, library and playlists
    (`Cadence.Management.Dashboards`, sealed).

**`Cadence.Control`** decides what happens now or next (ADR-015 §2).
- Activation execution and generations.
- Planning execution, fleet automation and repairs.
- The command queue, release, dispatch and verification.
- Provider reservations, scheduling and clients, plus provider events and
  evidence.
- Mission-runtime reconciliation, uplink qualification and readiness, and the
  managed-resource lifecycle.
- Building the exact runtime specs that data runs from.

**`Cadence.Data`**, renamed from `Cadence.Runtime`, does live execution
(ADR-015 §3).
- Runtime supervision, ingress, the archive and journal, protocol and CFDP.
- Telemetry, limits, alarms, derived telemetry, semantic execution and its
  observations.
- Action requests and provider delivery adapters.
- Command encoding and transmission.
- Packet routing.
- Replay over evidence, from a `ReplaySpec` that control builds.
- The telemetry series query, `Cadence.Data.TelemetryQuery` (`Query`, `Target`, `Result`): a
  backend-agnostic read over the history and current-value stores. It is its own sealed feature.
  The dashboard engine, sources, registry and frame building are not Data: they read
  cross-plane projections, so they are Reads (DEC-ORCH-12.1).

**`Cadence.Platform`** is the multi-tenant base and infrastructure. It holds no
flight logic.
- **Tenancy and identity:** organizations, missions, accounts, sign-in,
  administration and `Scope`. Missions come along because `Scope` carries the
  mission, and platform may not depend on a plane. What *configures* a mission
  (spacecraft, catalog, models) stays in management.
- **Infrastructure:** Repo and persistence helpers, the event bus, the
  operational event store, ids, clock, jobs, secrets, observability,
  notifications, listing, JSON boundary, ProcessNamespace, the segment archive,
  scoped settings, and the architecture checker.
- **The operational event store stores events opaquely.** Each plane owns its
  event payload types and registers them; the store never names a plane module.

**`Cadence.Reads`** is the read edge (option A of the 2026-12-12 discussion).
- It holds every screen query, every kept-up-to-date projection table and its
  fact consumers, mission events, the point catalog, and the dashboard engine
  (sources, registry, runtime cache, frame assembly). Projection tables are
  features of Reads named for what they hold, for example `Reads.AlarmEpisodes`.
- It may query any plane's tables directly, so cross-plane joins stay cheap per
  request. **A query that serves a screen and needs several features' tables
  belongs in Reads, as one statement; it is never replaced by Elixir-side merging
  of several owners' results to satisfy a dependency rule** (DEC-ORCH-8).
- It never writes plane state, and it has no authority. A button beside a read
  calls the owning plane (ADR-015, "Read Models Do Not Become Write Backdoors").
  The one write it may make is a Platform audit event from the dashboard resolve path
  (capability posture and selected clock), which is not plane state (DEC-ORCH-12.4).
- Its processes are Reads state, not plane state. `Reads.Supervisor` and
  `Reads.Dashboards.Supervisor` are started by `Cadence.Application` beside the plane
  supervisors; plane processes live under their own plane's supervisor (DEC-ORCH-11,
  DEC-ORCH-12.2).

**`cadence_web`** is the transport edge. It parses requests, serializes
responses, and calls plane public APIs or `Cadence.Reads`.

**Libraries (`packages/*`)** are pure flight-domain code that several planes need:
- `ccsds`, `xtce`, `sgp4` and `cadence_catalog`, which existed before;
- `cadence_boundary` (`Cadence.Boundary`): ids, content digests, fingerprints,
  contract-key normalisation, secret metadata;
- `cadence_semantics` (`Cadence.Semantics`): the pure evaluator for parameters,
  algorithms, monitoring and derived-telemetry expressions, and the plan values it
  runs on;
- `cadence_capabilities` (`Cadence.Capability`): capability definitions, the
  definition registry, bindings and selectors, and the dispatch value types they
  configure;
- `cadence_flight_types` (`Cadence.Flight`): the data-source, raw-evidence,
  listen-endpoint and provider-response vocabulary management and data share.

A package has no Repo, processes, ETS or schemas, and depends on nothing in
`apps/`. Its modules never carry a layer prefix (`Cadence.Management.` and so on).
`LibraryPurity` checks every package without a baseline; the only allow-listed
`persistent_term` is the `Ids` boot nonce.

The 96 files the old checker called "shared" are in these packages or were re-homed
to the layer that owns them (DEC-ORCH-1, DEC-ORCH-6.1).

**Composition** is outside the layers and may reference any of them:
`Cadence.Application`, the extension catalog, smoke checks, and Mix tasks.

### 2. Dependency direction

| From | May depend on |
|---|---|
| web | Reads, every plane's public surface, Platform, libraries |
| Reads | Management, Control, Data (read-only), Platform, libraries |
| Control | Management and Data public surfaces, Platform, libraries |
| Management | Platform, libraries |
| Data | Platform, libraries |
| Platform | libraries |
| libraries | other libraries |

Further rules:
- No plane or Platform depends on Reads or web.
- Management and Data never depend on each other. Control translates between
  them: it turns approved management artifacts into the runtime specs data
  executes (ADR-015 §6).

### 3. Namespace is classification

Every module in a layer app's `lib` is named `Cadence.<Layer>.<Feature>...`, where
the layer is `Management`, `Control`, `Data`, `Platform` or `Reads`. Composition
modules, which live in the root app `apps/cadence`, are the only exception: `Cadence.Application`,
`Cadence.RootComposition`, `Cadence.ExtensionCatalog` and the smoke checks. The checker
(`Cadence.Platform.Architecture.Layer`) classifies a module by its prefix, and the
bounded context is the `<Feature>` segment. No path ledger exists.

A feature that spans authorities is split by authority, one feature name per layer:
`Management.Commanding`, `Control.Commanding`, `Data.Commanding`; likewise Contacts,
ContactPlanning, DataSources, ManagedResources and others. Delegate facades and
`Legacy*` aliases do not exist; callers use the owning module.

### 4. Public surface

Another layer may reference only:
- a feature's top module, e.g. `Cadence.Control.Commanding`; or
- its handoff and value types under `Cadence.<Layer>.<Feature>.Contracts.*`,
  e.g. `Cadence.Management.Commanding.Contracts.ApprovedCommand`.

Everything else in a feature is internal to its layer. A top module carries only
what outsiders call. Reads is the exception for storage: it may use any plane's schema
modules for queries, never for writes.

The rule holds for every plane and Platform feature; there is no exemption list. Reads features
are never sinks of it (DEC-ORCH-17.2): nothing outside Reads references them, so they have no top
module to hold to. A port behaviour that another layer implements is surface, so it lives under the
owning feature's `Contracts` (DEC-ORCH-19). The wrong-way baseline is empty: no edge against the
direction table in section 2 is tolerated.

After stage 2 Mix enforces the direction table in section 2 and the composition rule below: a
layer app has no dependency on a higher layer or on the root, so a wrong-way reference fails
`mix compile --warnings-as-errors`, and `mix workspace.check` refuses the wrong-way `deps` entry.
The checker (`mix cadence.architecture.check`) enforces the rules Mix cannot see, which keep the
surface honest:
- **Raw SQL tables.** Table names in SQL strings and `x in "table"` sources have the same owners as
  schemas (taken from `__schema__(:source)`). A statement that joins several features' tables belongs
  in `Cadence.Reads`. Cross-feature SQL that a plane needs for an operational decision stays one
  statement in Reads, and the plane reaches it through a port behaviour in its own layer, wired by
  config (DEC-ORCH-19).
- **Config inversion** (DEC-SP-4). A `config :cadence_<layer>, :key, Module` that a layer reads
  with `Application.get_env`, where that layer may not depend on the module, needs a behaviour with
  `@callback`s in the reader's layer or in Platform. Its `@moduledoc` carries the line
  `Inversion (DEC-SP-4): config :cadence_<layer>, :<key>`.
- **Reads writes nothing** (DEC-ORCH-22, DEC-ORCH-23). Reads may not write another layer's schema,
  and may not call a plane or Platform function whose name starts with a write verb, except four
  reviewed Platform entries (`OperationalEvents.persist_event`, `Jobs.enqueue` for its own rebuild,
  `Observability.record_metric`, `ScopedReadUpdates.publish`). The verb heuristic is a name check:
  it does not see calls through `apply/3`, captures or a module in a variable, nor a write whose
  name is not a listed verb, so review still matters. Actions the console takes are the console's
  calls to the owning plane; Reads builds the items only.
- **Contracts purity** (DEC-ORCH-20, DEC-AZ-3). A `Contracts` module references only other
  `Contracts` modules, libraries and Platform top modules, and reads no application or system
  environment (`Application.get_env/2`, `System.get_env/1` and the like). A configured value
  reaches it from the feature's top module as an argument. Clock and id calls
  (`DateTime.utc_now/0`, `System.system_time/1`) stay allowed as defaults.
- **Schema prefix.** Every schema module's `@schema_prefix` is its layer's Postgres schema, and a
  SQL qualifier is the owner's schema.

**Composition.** No plane, Reads or Platform module may reference a composition module
(`Cadence.Application`, `ExtensionCatalog`, `Smoke.*`, Mix tasks) except `Cadence.RootComposition`;
an extension registry is reached through a Platform port with a config key
(`Platform.ExtensionPorts`). Mix enforces this since stage 2, because no layer app depends on the
root.

### 5. Schema ownership

Each Ecto schema belongs to one layer and is private to its feature: another feature
may not reference it, in its own layer or another. Only Reads uses another feature's
schemas, read-only (a clause that names a foreign schema beside a `Repo` write is
flagged). Where an owner must give another layer a row, it hands over a value under
`Contracts.*`.

### 5a. Sanctioned inversions

Data may let a behaviour that data defines be implemented by another layer when:
- the behaviour module lives in data;
- the data call site names only the behaviour, never a control module; and
- a config key holds a module of another layer only if the behaviour's moduledoc
  documents it.

`Data.Runtime.SessionQualification` and its `:uplink_session_policy` key are the one such
inversion (DEC-SP-4, DEC-ORCH-13.4). A config key that fails these rules, as the old
`:scid_routes` did, is replaced by a push from control.

### 6. Data runs from exact specs

Data does not read management configuration. Control builds what data needs and hands
it down; the types are owned by data, under `Cadence.Data.*.Contracts`, and control
produces them (ADR-015 §3, target architecture "Phase 3"). Three forms exist:

1. **Exact spec.** A run starts from a spec carrying exact versions and fully resolved
   inputs, for example `RealizedContactRuntimeSpec`, `MissionRuntimeSpec`, and
   `Data.Replay.Contracts.ReplaySpec` (replay's configuration, including its SCID routes,
   is resolved by `Control.Replay`). A data worker never queries the latest management
   row while starting. A spec's `content_sha256` is the identity of its static content.
2. **Identified push.** A value that must change while a run is live is pushed by control
   as a data-owned contract that carries its own identity, for example
   `Data.Protocol.Contracts.ScidRoutesBasis` (`UpdateScidRoutes`, answered by
   `ScidRoutes` or `ScidRefused`; routes are pushed before the generation applies,
   DEC-SP2-2). Data trusts it by that identity and applies it idempotently; data answers
   with an applied observation.
3. **Lease.** A value that must follow a revocation within seconds, such as a delivery
   listener's credential index, is a **leased** push. Control derives a
   `Data.ProviderAdapters.Contracts.ListenerAuthorization` (binding keys, verdict,
   `issued_at`, `lease_ms`, `content_sha256`), puts it in the spec at start and pushes
   updates while the run lives. It sits outside the spec's content hash, so a renewal or
   revocation is a new authorization, not a new spec, and never restarts a run
   (DEC-SP-2). Rules (DEC-SP-1, DEC-SP-3, DEC-ORCH-13.2):
   - the lease is measured from receipt on the monotonic clock; a lapsed lease fails
     closed: the adapter refuses handshakes and drops a connected peer, so a control
     outage longer than the lease drops live listener peers, as a database outage did;
   - an older push (by `issued_at`) is ignored, an equal one renews, and revocation is
     sticky: a revoked fingerprint is refused for the adapter's life whatever a later
     push says;
   - control reconciles desired against applied on a tick shorter than the lease (30 s
     against 60 s), on the credential fact, and when an adapter announces it started
     (`ListenerStarted`, DEC-BF1-1); data answers with `ListenerAuthorizationApplied` and
     `ListenerAuthorizationStatus`.

Data depends on neither control nor management for any of these: it publishes data-owned
types and control answers them.

### 7. Sequence

**Stage 1: namespaces inside `:cadence`.**
- Move every module to its layer.
- Split mixed features.
- Delete the delegate facades.
- Fix every wrong-way dependency properly: no wrappers, no compatibility
  aliases.
- Replace `PlaneBoundary`'s ledger with prefix classification.

Stage 1 is built. It was code-only: table names and migrations did not change. Dev databases
needed `dev/stack reset` afterwards, because queued jobs and persisted module names are not migrated.

**Stage 2: separate applications.** Built; see below.

### Stage 2 as built

The code is the five layer applications, the root, the edge and the simulator, in dependency order:

| App | Layer tag | Starts |
|---|---|---|
| `cadence_platform` | platform | `Cadence.Platform.Supervisor` (the shared processes) |
| `cadence_data` | data | `Cadence.Data.Supervisor`: the runtime root, the loose children and Data's retention |
| `cadence_management` | management | nothing (it owns no process; its boot check asserts it) |
| `cadence_control` | control | `Cadence.Control.ApplicationSupervisor`: the Control root and its two sweepers |
| `cadence_reads` | reads | `Cadence.Reads.ApplicationSupervisor`: the three caches and the two Reads supervisors |
| `cadence` | composition | `Cadence.Application`: the job supervisor, the post-start steps and the drain hook |
| `cadence_web`, `cadence_simulator` | application | the console edge and the simulator |

Platform < {Data, Management} < Control < Reads < root < web. Management and Data never depend on each
other. `.workspace.exs` and each `mix.exs` state the allowed dependencies, so a wrong-way
dependency is refused by `mix workspace.check` and by the compiler.

- **Postgres.** One `Cadence.Platform.Repo` (one pool, one sandbox: no transaction is split across
  repos). Five Postgres schemas, `platform`, `management`, `data`, `control` and `reads`, named by
  `@schema_prefix` on every schema module; there is no `search_path`, so an unqualified table fails
  loudly, and raw SQL is qualified. Each app owns one baseline migration
  (`apps/<app>/priv/repo/<layer>/`, versions `20261213000001` to `05`), and `mix cadence.db.migrate`
  runs them lowest layer first. A read-only Reads database role is a follow-up (it needs a second
  Repo).
- **Configuration.** Each app owns `config :cadence_<layer>`; a layer reads its own app env or a
  lower app's. Each layer's keys live in its `config/layer.exs`, imported in dependency order. The
  root's `config/config.exs` holds the composition block: the values a lower layer reads through a
  documented port and that name a higher layer's module. `:semantic_algorithm_implementations` is
  the one key that stays `config :cadence`, because only the root's `ExtensionCatalog` reads it.
- **Tests.** A test lives in the lowest app that can compile it, and runs on that app's database,
  `cadence_test_<stack>_<partition>` (`platform`, `data`, `management`, `control`, `reads`, and `full`
  for the root, web and simulator). `mix test` in an app runs its own suite; the root's remaining
  tests are the composition and integration tests.
- **Start order.** OTP's application order is the start order. It changed in three places, each
  accepted (DEC-ORCH-27, -28, -29): the Reads caches start after the whole Data tree; Data's retention
  sweepers start with Data; Control starts before the root's own processes (the pass-prediction
  sweeper and the ephemeris-upload retrier start in Control's supervisor ahead of the job
  supervisor), and Reads follows Control. None depends on anything above its layer.
- **Checker.** The compile-time direction and composition rules were deleted; surface, schema
  internal, Reads writes, raw SQL, schema prefix, config inversion, Contracts purity and library
  purity remain. The gate summary line (`dependency boundaries:`) must report zero for each.

## Consequences

### Positive

- A module's name says what authority it has. The 403-path ledger and the
  "shared" bucket are gone.
- Management and data can't reach each other, which completes ADR-015's
  "exact runtime spec" handoff; the handoffs that must stay live are typed pushes and
  leases (section 6).
- Pure domain code is reusable and testable without booting the app.
- Stage 2 was a packaging step, not a redesign: Mix now enforces the direction between layers.

### Negative

- Nearly every file in the old `apps/cadence` moved, twice (stage 1, then the extraction into five
  apps). Every in-flight branch that touches it needs rebasing.
- Splitting dashboards (about 360 cross-layer edges before the split) and the
  exact-runtime-spec work were real design, not moves; a leased push costs a control
  reconciler and a fail-closed outage mode.
- Reads couples to every plane's storage. A table change in a plane can break
  reads; the plane's tests won't catch it, but Reads' tests will.
- Platform must stay disciplined. Tenancy makes it larger than "pure
  infrastructure", and it must not absorb flight logic.

## Follow-ups

- Retiring one of the two limit systems and a single binding-set storage form are decided
  later (DEC-ORCH-4), not by this ADR.
- The credential generations read still joins three management features' tables by string
  name (DEC-SP-6); an owner-side view could replace it.

## Supersedes in ADR-015

- **§12 and the target architecture's read/query side:** replaced by `Reads` as
  an edge layer.
- **§1 "organization, mission, identity, membership and service-identity
  administration":** moved to Platform.
- **§13 "classify modules by plane namespace or an explicit temporary ownership
  map":** namespace only.
- **Target architecture "Possible Umbrella End State":** replaced by stage 2
  above (built as the five layer apps in one workspace).
