---
title: Management, Control, and Data Plane Target Architecture
tags:
  [developer, architecture, management-plane, control-plane, data-plane, target]
status: superseded
created: 2026-07-21
updated: 2026-12-13
owner: Cadence core architecture
---

# Management, Control, and Data Plane Target Architecture

> **Superseded by [ADR-026](../decisions/026-product-areas.md) (built 2026-12-17).** The code is now
> organised by product area, and the plane layer apps and `Cadence.Reads` no longer exist. The
> authority model below (authoring, orchestration and runtime, with Control translating between
> them) survives as the *roles* inside each area. Module names and paths in this document are the
> plane-era names; the current ones are in the
> [dependency policy](context-dependency-policy.md) and the area READMEs under `apps/`.

## Purpose

This document turns [ADR-015](../decisions/015-management-control-data-plane-architecture.md)
into the design the code now follows. [ADR-025](../decisions/025-three-planes-platform-and-libraries.md)
decides where the layers sit and how the code expresses them, and supersedes the earlier version of
this document wherever they differ: the read side is an edge layer (`Cadence.Reads`), identity and
tenancy live in `Cadence.Platform`, plane membership is the module namespace, and pure shared code
lives in packages. Stage 1 (namespaces inside `:cadence`) and stage 2 (separate applications
and per-layer database schemas) are both built.

```text
  EDGE       cadence_web (API, socket)  ·  Cadence.Reads
  PLANES     Cadence.Management <-- Cadence.Control --> Cadence.Data
  PLATFORM   Cadence.Platform
  LIBRARIES  packages/*
```

Management and Data never depend on each other. Control translates between them. Reads may read any
plane and has no authority. The full direction table and the checker are in the
[area and context dependency policy](context-dependency-policy.md).

## Design Principles

### Plane And Feature Are Different Axes

The plane says who has authority over a state transition. The feature (the second namespace segment)
says which flight concern it belongs to. A concern that spans authorities exists once per layer, with
a different role in each:

- `Management.Commanding` validates and approves; `Control.Commanding` queues, releases and verifies;
  `Data.Commanding` encodes and transmits.
- `Management.Contacts` and `Management.ContactPlanning` author requirements, policies and plans;
  `Control.Contacts` and `Control.ContactPlanning` book, schedule and realize; `Data.Contacts` and
  `Data.ProviderAdapters` run the contact's delivery.
- `Management.DataSources` defines sources; `Control.DataSources` provisions and probes;
  `Data.SourceHealth`, `Data.SourceWatermarks` and `Data.SourceState` observe them.

A module has a singular plane authority and a clear feature.

### Authority Follows State Transitions

The owner of a state transition owns the use case, transaction, invariants, and
public result. Storage location does not change that ownership.

Examples:

- approval of a Contact Plan is management-owned;
- transition of a provider reservation from pending to confirmed is
  control-owned;
- transition of a TCP receiver from disconnected to connected is data-owned.

### Handoffs Are Durable At Correctness Boundaries

When losing a handoff could lose an approved operation, the sending plane first
records authoritative state, then signals the receiving owner. The receiving
plane handles the request idempotently. Reconciliation repairs a lost signal.

No design relies on a PubSub message, GenServer call, or in-memory queue as the
only record that an approved operational action must occur.

### Read Models Do Not Become Write Backdoors

Dashboards, status pages, search indexes, health snapshots, and timelines may
combine facts from all planes. They remain read-side projections.

A button rendered beside a projection invokes the owning management or control
application service. It does not update the projection row and infer that the
authoritative operation occurred.

## End-State State Model

The system should make state ownership obvious from its type and storage API.

| State family | Layer owner | Durable authority | Typical runtime representation |
| --- | --- | --- | --- |
| Organization, identity, membership, mission | Platform | Postgres | request-scoped `Scope` |
| Catalog, profile, Transport, Routing Rule versions | Management | immutable/versioned Postgres rows and events | validated value objects |
| Approval and policy decisions | Management | append-only decision records plus workflow projection | none required |
| Contact Requirement and proposed Plan | Management | immutable versions plus current workflow projection | planning inputs/results |
| Approved command intent | Management | immutable request, items, approval evidence | encoded-independent command model |
| Active basis | Control | generation record pointing to exact management versions | mission-control projection |
| Provider reservation and scheduled Contact | Control | durable lifecycle and attempt records | scheduler projection and timers |
| Command queue and release attempt | Control | durable queue/lifecycle records | lane projection and timers |
| Runtime placement and applied generation | Control | desired/applied generation and ownership records | reconciler state |
| Contact, Path, and Transport execution | Data | observations and retained execution evidence | supervised processes |
| Protocol and capability state | Data | snapshots only when required for recovery or evidence | process state |
| Raw ingress and protocol records | Data | archive | ordered queues and bounded batches |
| Current telemetry and live health | Data | rebuildable or bounded projection | ETS/process state |
| Operator views and dashboard frames | Reads | rebuildable projection or query result | caches keyed by source revisions |

Three similarly named things must remain distinct:

- **desired generation**: the control plane's exact runtime target;
- **applied generation**: the data plane's acknowledgement of the target it is
  executing; and
- **observed health**: current evidence about execution, which may be healthy,
  degraded, stale, or absent.

Health does not silently change desired generation. A failed apply does not
rewrite the approved management artifact.

## Plane Responsibilities

### Management

Decides what is allowed and wanted, except for tenancy and identity: catalog, mission models,
governance and change sets, comms setup, spacecraft and spacecraft types, source endpoints,
application definitions and extensions, and the authoring and approval half of each operational
feature (command requests and policy, contact requirements and plans, provider accounts, credentials
and grants, activation requests, managed-resource and data-source definitions, dashboard
definitions). Every management mutation takes a `Scope`, authorizes within organization and mission,
produces versions or explicit lifecycle transitions, records actor and policy evidence, never messages
runtime processes, and exposes domain structs and `Contracts.*` values, not Ecto rows.

### Control

Decides what happens now or next: activation execution and generations, planning execution and fleet
automation, the command queue, release, dispatch and verification, provider reservations, scheduling
and clients, provider events and evidence, mission-runtime reconciliation, uplink qualification and
readiness, managed-resource lifecycle, and **building the exact specs, pushes and leases data runs
from**. Control owns external provider scheduling APIs (they allocate capacity), not provider-delivered
telemetry sockets. Control services accept a currently authorized `Scope` or a typed approved intent
with persisted evidence. Within a recorded policy, control may decide automation, failover and safety
response without a human per transition, keeping the causation chain.

### Data

Does live execution: runtime supervision (`Cadence.MissionRuntime.Engine`), ingress, the archive and journal,
protocol and CFDP, telemetry, limits, alarms, derived telemetry, semantic execution, action requests
and provider delivery adapters, command encoding and transmission, packet routing, and replay over
evidence. Entry points accept only typed specs, action requests, ingress units, protocol events or
replay inputs, never a params map or a user session. Data owns one query surface for others,
`Cadence.Telemetry.Query` (`Query`, `Target`, `Result`): a backend-agnostic series read over the
history and current-value stores. Durable persistence stays off the ordered hot path unless
correctness requires it.

### Platform

Tenancy and identity (organizations, missions, accounts, sign-in, `Scope`) and infrastructure (Repo,
event bus, operational event store, ids, jobs, secrets, observability, notifications, listing, JSON
boundary, scoped settings, segment archive, the architecture checker). No flight logic. The
operational event store stores events opaquely; each plane registers its own payload types.

### Reads

The read edge: every screen query, projection table and its fact consumers, mission events, the point
catalog, and the dashboard engine (sources, registry, runtime cache, frame assembly). It may join any
plane's tables so a screen costs one statement; it never writes plane state. Its processes are Reads
state, not plane state.

### Libraries

`ccsds`, `xtce`, `sgp4`, `cadence_catalog`, `cadence_boundary`, `cadence_semantics`,
`cadence_capabilities`, `cadence_flight_types`: pure code with no Repo, processes, ETS or schemas.


## Cross-Plane Contract Model

Cadence uses a small family of domain-specific contracts. It has no universal untyped envelope. A
contract lives in the `Contracts.*` namespace of the feature that **owns the type**: management owns
what it approves, data owns what it executes, control produces both.

### Management To Control

Values management approves and control executes, for example
`Management.Activations.Contracts.ApprovedActivation`,
`Management.ContactPlanning.Contracts.ApprovedContactPlan`,
`Management.Commanding.Contracts.ApprovedCommand`, and provider and data-source lifecycle changes.

Every contract identifies:

```text
request identity
correlation and causation identity
organization and mission scope
artifact identity, version, and content hash
requesting and approving actor references
policy decision and change class
idempotency key
approval and effective timestamps
```

Control verifies that the referenced artifact and approval still form a valid immutable basis. It
does not re-run authoring logic against a mutable draft. Where management must validate against live
operational state, control hands the basis in (DEC-C1-3). Text ordered for an identity, content hash,
digest, persisted basis, or cursor uses bytewise order.

### Control To Data

Data runs from what control hands down. There are three forms (ADR-025 section 6):

1. **Exact spec.** `Data.Runtime.MissionRuntimeSpec`, `Data.Runtime.RealizedContactRuntimeSpec`,
   `Data.Replay.Contracts.ReplaySpec`, `Data.Commanding.Contracts.TransmitCommand`. A spec carries
   exact versions and fully resolved inputs; a data worker never queries the latest management row
   while starting. `content_sha256` identifies its static content.
2. **Identified push.** A value that changes while a run is live, such as
   `Data.Protocol.Contracts.ScidRoutesBasis`, arrives as a data-owned contract with its own identity.
   Data applies it idempotently and answers with an applied or refused observation.
3. **Leased push.** A value that must follow a revocation within seconds, such as
   `Data.ProviderAdapters.Contracts.ListenerAuthorization`, carries `issued_at`, `lease_ms` and a
   content hash. It sits outside the spec's hash. The lease runs from receipt on the monotonic clock;
   a lapsed lease fails closed. An older push is ignored, revocation is sticky, and control
   reconciles desired against applied on a tick shorter than the lease, on the credential fact, and
   when an adapter announces that it started.

Runtime apply commands identify the desired generation and expected prior generation. Duplicate
application is harmless. Applying an older generation after a newer one is rejected.

One sanctioned inversion exists: `Data.Runtime.SessionQualification` is a data-owned behaviour that
control implements (`:uplink_session_policy`). Data names only the behaviour, and the config key is
documented in its moduledoc. Nothing else lets data call control.

### Data To Control

Observations are data-owned types: for example the applied generation, `ListenerAuthorizationApplied`,
`ListenerAuthorizationStatus`, `ListenerStarted`, SCID route applied or refused, source health and
watermarks, downlink observations and command transmission outcomes. They identify the runtime
owner, generation, correlation, evidence references and observed time. Control decides whether an
observation advances operational lifecycle: a transport observation does not itself mark a command
verified; the control workflow correlates it with verifier policy and writes the transition.

### Facts To Reads

Each plane publishes attributable facts after authoritative transitions (`Contracts.Facts`,
`Contracts.OperationalEvents` per feature). Reads consumes facts and public query services and builds
timelines, command narratives, runtime health, audit history, dashboard frames and notification
projections. Projection lag and source revision are explicit. A read model never pretends to be the
authoritative write model.


## Supervision Topology

`Cadence.Application` starts, in order, with `one_for_one`:

```text
Cadence.Supervisor
|
+-- Cadence.Platform.Supervisor        Repo, event bus, jobs, observability, shared registries
+-- Cadence.Management.Supervisor      management workers
+-- Cadence.MissionRuntime.Engine.Supervisor    capability registry, mission data-plane dynamic supervisor
|       partition runtimes, realized contact runtimes, path runtimes,
|       provider delivery adapters, transport runtimes, ingress executor and projector
+-- Cadence.Control.Supervisor         mission control owners, reconcilers (missions, SCID routes,
|       delivery listeners, provider reservations), contact scheduler, command dispatch
+-- Cadence.Workspace.Supervisor           durable projectors, fact consumers, health projections
+-- Cadence.Workspace.Dashboards.Supervisor   dashboard frame cache, source breaker, fact consumer
```

A plane's processes live under that plane's supervisor. A mission control owner is not a child of
the data supervisor: control failure rebuilds desired state and reconciles the data plane; data
failure restarts execution and reports observed state without taking down the control owner. Control
may deliberately restart a data scope to apply a new generation. `Control.ProcessNamespace`,
`Data.ProcessNamespace` and `Platform.ProcessNamespace` are the value-only process-address contracts
each layer owns.


## Vertical Workflows

Each workflow crosses the planes in the same pattern: management authors and approves, control
executes and reconciles, data runs.

- **Activation.** author -> validate -> request -> approve -> `ApprovedActivation` -> control writes
  active generation N -> control builds the runtime spec for N -> data applies N -> applied
  observation -> control records convergence. Desired generation (control), applied generation
  (data) and observed health are three separate things; health never silently changes the desired
  generation.
- **Contact planning and execution.** requirement -> search evidence -> plan version -> approval ->
  `ApprovedContactPlan` -> execution items -> provider reservations -> scheduled contact ->
  `RealizedContactRuntimeSpec` -> contact, path and transport runtime. Provider opportunity search is
  control even when started while authoring; management keeps the bounded result as decision
  evidence.
- **Commanding.** stage -> request -> validate -> approve -> `ApprovedCommand` -> queue -> release
  target selection -> release attempt -> `TransmitCommand` -> encode, frame, protocol, provider
  delivery -> observations -> control-owned verification. The final bytes derive from the approved
  immutable basis; control does not re-read a mutable stage, and the data encoder does not decide
  whether approval was adequate.
- **Provider integration.** provider account, credential, grant and mission-provider configuration
  (management) -> capability, inventory, opportunity and reservation APIs (control) -> exact delivery
  configuration in the realized contact spec, plus a leased listener authorization (data). The
  provider client registry (control) and the delivery adapter registry (data) meet only through
  durable references and exact specs.
- **Telemetry ingress.** provider bytes -> path-local ordered ingress -> protocol decode -> mission
  partition and capability execution -> current-value and live projections -> async archive and
  durable projectors. Almost entirely data; control observes capacity and lifecycle; management
  approves the catalog, selectors and capability basis.
- **Dashboards.** Definition, versioning, publication and sharing are management
  (`Management.Dashboards`). Resolution is a Reads operation: it queries exact configuration
  revisions, control facts and data facts, and asks `Data.TelemetryQuery` for series. Data-source
  provisioning follows the normal split: management records the desired change, control executes it,
  Reads presents desired, actual and observed health separately.


## How It Is Built

- **Stage 1 (built):** every module is `Cadence.<Layer>.<Feature>...`; the
  checker classifies by prefix, and the old path ledgers are gone. The public-surface rule covers every
  plane and Platform feature, and each layer's tests run alone (`mix test.<layer>`). Delegate facades
  and compatibility aliases were deleted; wrong-way dependencies were redesigned (the baseline is empty). Schemas are
  private to their feature; Reads reads them. Pure code moved to packages. Table names and migrations
  did not change.
- **Stage 2 (built):** `cadence_platform`, `cadence_data`, `cadence_management`, `cadence_control`
  and `cadence_reads` are Mix applications under `apps/`, so Mix enforces the direction; the thin root
  `apps/cadence` composes them (`Cadence.Application`, `RootComposition`, `ExtensionCatalog`). Each layer
  owns one Postgres schema (`platform`, `management`, `data`, `control`, `reads`), one baseline
  migration, its config namespace (`config :cadence_<layer>`) and its test database. See
  [ADR-025](../decisions/025-three-planes-platform-and-libraries.md), "Stage 2 as built".

## End-State Completion Criteria

| Criterion | State |
| --- | --- |
| Every authoritative mutation has one documented plane owner | built |
| Activation, contact, commanding, provider and managed-resource flows use typed adjacent-plane handoffs | built |
| Management cannot manipulate runtime processes directly | built |
| Data starts from exact specs, identified pushes and leases; it does not select mutable management state | built; one sanctioned inversion (`SessionQualification`) |
| Desired, applied and observed state are independently visible | built for generations, SCID routes and listener authorization |
| Mission control and mission data-plane supervision are separate restart domains | built |
| Cross-feature schema references are zero (Reads excepted) | built |
| Architecture checks reject reverse dependencies | built; Mix rejects them at compile time and the baseline is empty |
| The public-surface rule covers every feature | built |
| Each plane's tests can run without unrelated runtime setup | built |
| An application split follows the dependency graph | built (stage 2): five layer apps, the root, the edge |

## Explicit Non-Goals

- No generic management-plane or control-plane user navigation.
- No immediate microservice decomposition.
- No replacement of aerospace product nouns with infrastructure terminology.
- No event sourcing requirement for every aggregate.
- No mandate that all cross-plane interactions be asynchronous.
- No persistence of every runtime snapshot merely to make it visible.
- No compatibility facade that preserves mixed-plane APIs.

## Open Design Work

1. Whether control-to-data handoffs use direct calls plus durable desired state, a transactional
   outbox, or a combination, once the planes are separate applications.
2. The multi-node ownership and placement mechanism for mission control and data scopes.
3. The minimum runtime-spec snapshot needed for deterministic restart and replay.
4. Event retention and projection rebuild strategy for cross-plane operator timelines.
5. A restarted listener adapter waits for control's re-push; the announce-and-push path
   (`ListenerStarted`) shortens that to a round trip, and a control outage longer than the lease
   still drops live listener peers.

## Related Documents

- [ADR-015: Management Plane, Control Plane, and Data Plane Architecture](../decisions/015-management-control-data-plane-architecture.md)
- [ADR-025: Three Planes, a Platform, Libraries, and the Read Edge](../decisions/025-three-planes-platform-and-libraries.md)
- [Area and Context Dependency Policy](context-dependency-policy.md)
- [Developer Architecture Guide](../developer-architecture-guide.md)
- [Understand the Runtime Substrate and Capabilities](../how-to/understand-the-runtime-substrate-and-capabilities.md)
