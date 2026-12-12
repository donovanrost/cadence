---
title: "ADR-025: Three Planes, a Platform, Libraries, and the Read Edge"
aliases: [three planes and platform, plane namespaces, plane split]
tags: [adr, architecture, management-plane, control-plane, data-plane, platform]
status: proposed
created: 2026-12-12
---

# ADR-025: Three Planes, a Platform, Libraries, and the Read Edge

## Status

Proposed (2026-12-12). It amends
[ADR-015](015-management-control-data-plane-architecture.md) and replaces three
of its choices:
- where the read side sits;
- where identity and tenancy sit;
- how plane membership is expressed in code.

ADR-015's authority model is unchanged and still holds. It defines what
management, control and data each decide; the handoff, reconciliation and
state-ownership rules; and the test-isolation goals.

## Context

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
  - dashboard definitions.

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
- Replay over evidence.
- The dashboard telemetry query engine.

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
  fact consumers, mission events, the point catalog, and dashboard frame
  assembly.
- It may query any plane's tables directly, so cross-plane joins stay cheap per
  request.
- It never writes plane state, and it has no authority. A button beside a read
  calls the owning plane (ADR-015, "Read Models Do Not Become Write Backdoors").

**`cadence_web`** is the transport edge. It parses requests, serializes
responses, and calls plane public APIs or `Cadence.Reads`.

**Libraries (`packages/*`)** are pure flight-domain code that several planes need:
- `ccsds`, `xtce`, `sgp4` and `cadence_catalog` today;
- new packages for semantic evaluation, capability definitions and shared value
  types.

A package has no Repo, processes, ETS or schemas, and depends on nothing in
`apps/`.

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

Every module in `apps/cadence/lib` is named `Cadence.<Layer>.<Feature>...`, where
the layer is `Management`, `Control`, `Data`, `Platform` or `Reads`. Composition
modules are the only exception. The checker classifies a module by its prefix,
and the bounded context is the `<Feature>` segment. No path ledger exists.

### 4. Public surface

Another layer may reference only:
- a feature's top module, e.g. `Cadence.Control.Commanding`; or
- its handoff and value types under `Cadence.<Layer>.<Feature>.Contracts.*`,
  e.g. `Cadence.Management.Commanding.Contracts.ApprovedCommand`.

Everything else in a feature is internal to its layer. Reads is the exception
for storage: it may use any plane's schema modules for queries, never for
writes.

### 5. Schema ownership

Each Ecto schema belongs to one layer. Only Reads uses another layer's schemas,
read-only.

### 6. Data runs from exact specs

Data does not read management configuration. Control builds a runtime spec that
carries what data needs, with an exact basis (ADR-015 §3, target architecture
"Phase 3"). The spec types are owned by data, under `Cadence.Data.*.Contracts`.

### 7. Sequence

**Stage 1: namespaces inside `:cadence`.**
- Move every module to its layer.
- Split mixed features.
- Delete the delegate facades.
- Fix every wrong-way dependency properly: no wrappers, no compatibility
  aliases.
- Replace `PlaneBoundary`'s ledger with prefix classification.

Stage 1 is code-only: table names and migrations do not change. Dev databases
need `dev/stack reset` afterwards, because queued jobs and persisted module
names are not migrated.

**Stage 2: separate applications.** Extract `cadence_platform`, then
`cadence_data`, `cadence_management`, `cadence_control` and `cadence_reads`. Each
is extracted only once its layer has zero violations, so Mix enforces the
direction. Each app owns its migrations, and stage 2 also restructures the
database:
- squash migrations into one baseline per app;
- give each layer its own Postgres schema (`platform.`, `management.`,
  `control.`, `data.`, `reads.`);
- rename tables whose names mislead.

## Consequences

### Positive

- A module's name says what authority it has. The 403-path ledger and the
  "shared" bucket are gone.
- Management and data can't reach each other, which completes ADR-015's
  "exact runtime spec" handoff.
- Pure domain code is reusable and testable without booting the app.
- Stage 2 becomes a packaging step, not a redesign.

### Negative

- Nearly every file in `apps/cadence` moves. Every in-flight branch that
  touches it needs rebasing.
- Splitting dashboards (about 360 cross-layer edges today) and the
  exact-runtime-spec work are real design, not moves.
- Reads couples to every plane's storage. A table change in a plane can break
  reads; the plane's tests won't catch it, but Reads' tests will.
- Platform must stay disciplined. Tenancy makes it larger than "pure
  infrastructure", and it must not absorb flight logic.

## Supersedes in ADR-015

- **§12 and the target architecture's read/query side:** replaced by `Reads` as
  an edge layer.
- **§1 "organization, mission, identity, membership and service-identity
  administration":** moved to Platform.
- **§13 "classify modules by plane namespace or an explicit temporary ownership
  map":** namespace only.
- **Target architecture "Possible Umbrella End State":** replaced by stage 2
  above.
