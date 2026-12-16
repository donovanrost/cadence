---
title: "ADR-026: Product Areas"
aliases: [product areas, area split, vertical areas]
tags: [adr, architecture, product-areas, ownership]
status: accepted
created: 2026-12-15
---

# ADR-026: Product Areas

## Status

Accepted (built 2026-12-17). Proposed 2026-12-15. It amends [ADR-025](025-three-planes-platform-and-libraries.md). Under ADR-025 the
plane (Management, Control, Data) was the primary way the code is organised. Under this ADR the
**product area** is primary, and the planes are **roles inside an area**. The authority model of
ADR-015 and ADR-025 is unchanged:
- authoring never reaches live execution directly;
- Control builds exact specs and pushes them;
- Data runs only from what it was handed.

[As built](#as-built) says what differs from the proposal. [Sequence](#sequence) is the plan as it was
written.

## Context

Cadence started as a C2 product, and the planes follow C2's lifecycle: a command is authored and
approved (Management), dispatched (Control) and sent (Data). The product has since become a full
operations platform. It now covers the ground network and contact scheduling, telemetry and
monitoring, fleet configuration, dashboards and data sources. Commanding is now about 6% of the code.

Measured on develop 640fb087c, using a feature dependency graph:
- One edge per file of feature A that names feature B.
- 340 features, 1,911 edges, 320k lines.
- Clustered with Louvain at several resolutions.

The findings:

- **The code is more cohesive by area than by plane.**
  - Cutting the plane features by plane splits **39%** of the dependency weight between features.
  - Cutting by the clusters the code forms on its own splits **18–21%**.
  - Five clusters are stable at every resolution: telemetry and runtime, fleet configuration,
    contact planning, commanding and data sources. Every cluster spans planes.
- **The plane rules pushed logic into the wrong homes.**
  - `Control.Configuration` hosts about 1,370 lines of other areas' logic:
    - commanding holds and cancellation;
    - pokes to the contact scheduler (the closed `:contacts` impact atom);
    - limit-definition and monitoring kinds;
    - station and transport in-use checks;
    - SCID sharing across providers.
  - Platform carries flight features that had no other home under the plane direction:
    `PassPredictionJobs`, `EphemerisUploadJobs`, `PassReviewSettings`, `ConfigurationSettings`,
    `PointCatalog`.
- **Reads is a detour.**
  - DEC-ORCH-8 moved every statement that crosses features into Reads.
  - Of its roughly 25k lines of screen queries for a single area, only **two** statements cross an
    area boundary: ephemeris pairs and event density.
  - The other cross-area screens call plane surfaces and merge in Elixir. `Reads.OperationalState`
    is a delegate facade over eight features.
  - Dashboards are 54% of Reads.
- **The rest of the stack already splits by area.**
  - The console's feature folders map one-to-one onto the areas below.
  - Every one of the 219 tables has exactly one owning feature.
- **Nobody owns a product area.**
  - Contacts alone spans four apps and over 20 features.
  - Agents working one concern regularly touch another, because the boundary between them is a
    plane and not a product.

## Decision

### 1. The areas

| Area | Owns |
|---|---|
| **Platform** | Tenancy, identity (`Scope`, accounts, auth, organizations, people, platform admins, platform audit), policy, jobs, secrets, observability, event bus, operational events, retention, notifications, scoped settings storage. No flight logic. |
| **Mission runtime** | The shared live-execution engine: mission runtime and partitions, protocol, provider adapters, ingress journal and archive, transport and uplink sessions, dispatch, capability registry, mission generations, process namespace. It names no other area. Areas plug in (§3). |
| **Models** | What a spacecraft is and speaks: the command and telemetry catalog, mission models and their declarations and plans, and the revisions authors submit. Promoting a revision to the fleet, with its approval gate and apply refusals, is Fleet's (X0 amendment, DEC-X0-3). Its pure parts stay in `packages/cadence_catalog` and `packages/xtce`. |
| **Fleet** | Which spacecraft we fly and how they are configured: spacecraft, spacecraft types (profiles), assignments, source endpoints, change sets and the ledger, governance, activation (requests, policy, locks, generations, execution), model promotion and the revision decisions, the fleet snapshot, the application framework, and the **fleet directory** (§4). |
| **Data connections** | Where each mission's data lives and is read from: data-source definitions and bindings (including platform-wide defaults), credentials, health probes, provisioning of managed stores. |
| **Ground network** | Stations and their geometry, providers, provider accounts, credentials, grants and audit, comms (transports, routing rules, link profiles, path templates), element sets, ephemeris and its uploads, pass prediction, provider clients, opportunity search, provider events, delivery listeners, SCID sharing. |
| **Contacts** | A pass from booking to settlement, in four sub-features: **Bookings** (provider reservations, changes and approvals, single bookings, reconciliation, uplink legs), **Schedule** (scheduled contacts, the scheduler, revisions, cancellations), **Execution** (realized contacts, lifecycle, start failures, listener refusals, uplink qualification and readiness), **Settlement** (settlement, SCID mismatch, journal reclaim, pass results and their review settings). |
| **Contact planning** | Contact requirements, planning policies, plans, approval and supersession, skipped passes, station conflicts, planning runs, fleet automation and repairs, plan execution. |
| **Commanding** | Command requests, approval and policy, the queue, release, dispatch and verification, command groups, the COP-1 uplink gateway (as a runtime plug-in). |
| **Telemetry & monitoring** | Telemetry storage and query, the semantic observation store, limits, alarms, derived telemetry, packet bindings, decom and APID selection, the limit and monitoring config kinds. |
| **Attention** | What needs an operator: the issue contract every area contributes to, ranking and grouping by cause, acknowledge, resolve and retry, and later alerting and escalation (§5). |
| **Workspace** | The operator's composed views: dashboard documents and the dashboard engine, the event log, mission timeline, organization audit, search. |

### 2. Direction

```text
  Platform  ◄─────────────────────────────────────────── every area
  Mission runtime ◄── each area's runtime plug-ins (Cadence.<Area>.Runtime.*)
  Attention       ◄── each area's issue sources (registered)
  Models ◄── Fleet ◄── Ground network ◄── Contacts ◄── Contact planning
     ▲         ▲  ▲                          ▲
     │         │  └──────── Commanding ──────┘
     └─────────┴─────────── Telemetry & monitoring ──► Data connections
  Workspace ──► area read contracts, Data connections
```

- **Amendments of X0 (DEC-X0-2).** Two edges the code forces are added to the matrix: Commanding may
  depend on Telemetry (command verifiers read telemetry points) and Contacts may depend on Data
  connections (settlement reads the source watermark). Both are acyclic. The pseudo-area `wiring`
  of the area map holds the four Control wiring features until W1 splits them per area.
- **Upstream areas never name downstream ones.** Where an upstream area needs downstream behaviour,
  it defines a behaviour and the downstream area registers an implementation at composition. Two
  cases are already planned:
  - activation participants (§6, S1);
  - the booking-outcome callback (§6, S2).
- **Mission runtime and Attention depend only on Platform.** Areas depend on their top modules and
  `Contracts`. They never name an area; the composition root supplies the registered lists.
- **No cycles.** A cross-area cycle is fixed the same way ADR-025 fixes a wrong-way edge: move the
  decision, add a `Contracts.*` type, or register a behaviour.

### 3. Roles inside an area

The planes survive as **roles**. A feature's role is declared in the area map (§8):
- **authoring**: what is allowed and wanted;
- **orchestration**: what happens now or next;
- **runtime**: live execution.

The rules:
- Authoring features never call runtime code.
- Runtime code is reached only through the exact specs that orchestration pushes into Mission runtime.
- Runtime plug-ins live under `Cadence.<Area>.Runtime.*` and may depend only on Mission runtime,
  Platform, packages and `Contracts`.

Separate execution nodes therefore stay one extraction away: the runtime plug-ins and Mission runtime
can move to their own app or release without untangling them.

Areas that do not need all three roles (Workspace, Attention, Data connections, Models) do not pretend
to.

### 4. Shared kernel: the fleet directory

Every area needs spacecraft identity (Name + SCID on every target row, UI rule 5). Fleet publishes a
narrow, read-only directory:
- **Spacecraft ref:** `{spacecraft_id, mission_id, organization_id, display_name, scid, lifecycle_state}`.
- **Source endpoint ref:** `{id, spacecraft_id, scid, source_ref, display_name}`.

It is available both as `Contracts` and as **views in Fleet's schema**, so another area's screen query
can join identity in its single statement. These views are the only reads allowed across schemas. Live
nodes keep receiving identity by push, as SCID routes and runtime specs already do.

Ground-station identity is part of Ground network's contract and does not belong in the kernel.

### 5. Attention

Attention is a backend area for now. The re-evaluation later is described in [Follow-ups](#follow-ups).

**The issue contract** (`Cadence.Attention.Contracts`) is a behaviour each area implements and
registers. A source answers a mission's open issues, already grouped by cause (UI rule 7). Each issue
carries its own ranking fields:
- `priority` (P1/P2/P3, per the U11 rules, now assigned by the area that knows the cause);
- `cause_key`;
- `due_at`;
- `since`;
- `supersedes` (the cause keys this item hides);
- the actions it accepts (acknowledge, resolve, retry).

A source also answers counts and `resolved_since`, and performs its actions.

**The merge is generic:** collect, drop superseded items, then sort by priority, `due_at`, `since`.
Attention knows no area.

This one contract replaces:
- the about 15 `*_attention` sources and the `Reads.Attention` registry;
- the `ActionQueue.*Items` modules (alarms, failed commands, stale spacecraft, setup gaps, change
  sets, contacts), which are the same idea built separately;
- `CadenceWeb.Console.AttentionActions`, the per-source dispatch table in web. An action goes to the
  source that issued the item.

**Cost:** a fixed number of queries per source, under a memo. The count grows with the number of
sources, not with fleet size. The attention load is measured during S4, and Attention moves to a
projection of its own only if that measurement says so.

### 6. Seams

The value of this ADR is in the seams, not the moves. Each seam:
- preserves behaviour;
- is worth doing on its own;
- lands before any namespace moves (see [Sequence](#sequence)).

- **S1 Activation participants.** Fleet defines `ActivationParticipant` and each area implements it.
  - `config_kinds/0`: each kind has a phase (`:entity | :derived | :holds`), which replaces ordering
    by position in the global kinds list.
  - `assess/3`: read-only holds and refusals. Commanding's waiting and in-flight checks move here.
  - `on_apply/4`: work inside the apply transaction. Commanding's cancellation and telemetry's
    packet-input resync move here.
  - `after_activation/3`: replaces the `:contacts` atom, the timeline settle and the decom hook.
  - `uses/3`: "is this still used?". Replaces `ConfigUsers` and `SpacecraftTraffic`.
  - The about 1,370 foreign lines in `Control.Configuration` go to their areas. The impact vocabulary
    becomes open.
- **S2 Contacts ↔ Contact planning.**
  - Move the five plan-execution functions from `Control.Contacts` into Contact planning.
  - Booking outcomes reach plans through a callback that Contacts defines and Contact planning
    registers. It runs in the same transaction as today, so behaviour is identical.
  - Split booking resolution: resolving an item moves to Planning, and conflict detection by
    reservation stays in Bookings.
  - Move `OpportunityCapability` to Bookings.
  - Move `ProviderScheduling` and the provider clients to Ground network.
  - Split `Control.Contacts` (78 public functions) into its four sub-features.
  - Give Commanding a narrow contract: `Contacts.command_window/4` and a batched
    `Contacts.release_candidates/3`. This replaces reads of `ProviderReservations` and `UplinkLegs`
    internals, and fixes the per-contact lookups in release target selection.
- **S3 Runtime plug-ins.**
  - The capability registry is supplied by composition and is no longer hard-coded in Data.
  - An output-sink behaviour lets telemetry storage, observations and alarm episodes receive partition
    results without the engine naming them.
  - `UplinkGateway` becomes Commanding's plug-in.
  - `Data.Contacts` folds into Mission runtime as its contact API.
- **S4 Attention.** §5.
- **S5 Workspace contributions.**
  - Dashboards get an observable-kind registry below the logical source. Today
    `operational_observables` hard-codes ground-network, runtime and commanding kinds.
  - `Management.Dashboards` joins the engine in Workspace.
  - The event log and audit become projections of facts that areas publish, extending
    `FactConsumers.Domain`.
  - Delete `Reads.OperationalState`.
- **S6 Fleet directory.** §4.
- **S7 Platform and Applications cleanup.**
  - The Platform flight features go to their areas:
    - pass-prediction and ephemeris-upload jobs to Ground network;
    - pass review settings to Contacts;
    - configuration settings to Fleet;
    - `PointCatalog` to Telemetry.
  - Settings sections are registered by each area instead of hardwired in `Management.Settings`.
  - `Management.Applications` splits: the framework goes to Fleet, and packet bindings, decom and APID
    selection go to Telemetry.

### 7. Layout

- **One umbrella app per area**, plus `cadence_platform`, `cadence_runtime` (Mission runtime) and the
  root composition app. Mix enforces the direction between areas, which is the boundary agents most
  need. The plane-role rule (§3) moves to the checker.
- **Modules:** `Cadence.<Area>.<Feature>`, sealed as under ADR-025 (top module and `Contracts` only).
- **Reads dissolves.** Each area owns its screen queries and may join any of its own tables in one
  statement, which keeps DEC-ORCH-8's request-cost rule. Cross-area identity comes from the fleet
  directory views. Workspace composes through registered contributions and its own projections; it
  never reads another area's tables.
- **Database:** one Postgres schema per area, and one migration baseline per area. Tables move with
  their owning feature, and every table already has exactly one.
- **Web:** controllers are grouped by area. The console's features already are.

### 8. Enforcement and ownership

- **The area map** is a checked-in file listing every feature's area and role. It is the source the
  checker reads.
- **`mix cadence.architecture.check` gains:**
  - cross-area edges against the direction in §2;
  - role edges inside an area;
  - cross-schema reads other than the fleet directory views.

  It must report 0, with no baseline, the same as today.
- **An explicit cycle check** over the area graph. Mix apps only prevent cycles between apps, and
  the areas are namespaces before phase 3.
- **Violation messages** are stable and sorted, and each one names the rule and the fix, so an agent
  can act on it.
- **Per-area test suites** (`mix test.<area>`), and selective CI by area once the apps exist.
- **Ownership:**
  - each area gets an owner in `docs/TEAM.md`;
  - each area gets a short README stating what it owns, its contracts and what it registers;
  - agents work inside one area per change unless the change is a seam.

#### Direction and sealing: the Boundary spike

Direction and sealing may move to [Boundary](https://hex.pm/packages/boundary), a compiler tracer.
Each area's top module would declare `use Boundary, deps: [...], exports: [...]`:
- `deps` is the direction in §2;
- `exports` is the top module plus `Contracts`.

Boundary sees aliases and struct usage, not only calls, and reports violations as compiler warnings,
which is the fastest feedback an agent gets.

If it is adopted, it replaces the checker's direction and sealing rules (`DependencyBoundary`,
`Layer`, about 400 lines) and the new area-direction rule. The checker keeps the rules no library
offers:
- Reads writes (until phase 3) and cross-schema reads;
- Contracts purity and library purity;
- raw-SQL tables and schema prefix;
- config inversion;
- roles inside an area, unless Boundary's sub-boundaries can express them;
- test placement.

ExArchUnit was considered and rejected:
- It is at v0.1.0, with one maintainer and very little use.
- It reads `:xref` call edges from BEAM files, so it misses struct-only and alias-only references.
  Contracts structs are what crosses areas.
- It has no public-surface (sealing) rule.

Two ideas from it are kept: the cycle check, and deterministic messages written for agents.

## Sequence

| Phase | Work | Moves code? |
|---|---|---|
| 0 | This ADR; the area map; the checker reports cross-area and role edges (as information first); the cycle check; the Boundary spike (below) | No |
| 1 | Seams S1–S7, each a node that ships on its own | Within today's layout |
| 2 | Namespace moves `Cadence.<Layer>.<Feature>` → `Cadence.<Area>.<Feature>`; Reads modules into their areas | Renames, using `scripts/refactor/move.exs` |
| 3 | Area apps and schemas; the plane apps and `cadence_reads` dissolve; the checker's area rules become blocking | Apps and migrations |
| 4 (optional) | Separate execution nodes: a distributed event bus or facts over the database, journal reclaim not tied to a disk path, no direct process inspection from screens | Only if separate nodes are wanted |

**The Boundary spike (phase 0).**
1. Add Boundary and declare two areas, with `deps` and `exports`, on the current tree:
   - one upstream area, Fleet;
   - one with many dependencies, Contacts.
2. Compare its findings with the checker's on the same code. They must match, or Boundary must find
   more; every difference gets explained.
3. Measure the compile-time cost on a full `--force` compile and on an incremental one.
4. Check references across umbrella apps (the phase 3 layout). Check whether sub-boundaries can
   express roles inside an area.
5. Decide: adopt Boundary for direction and sealing from phase 1, or keep the checker. Record the
   decision in the decision log either way.

Phase 1 carries the value and the risk: S1 and S2 change code inside the apply and reservation
transactions. Phases 2 and 3 are mechanical once the seams exist. They use the same tooling and DAG
process as ADR-025.

## Decisions taken

1. **Models is its own area** and does not sit inside Fleet. It is the shared language of Commanding
   and Telemetry; Fleet consumes it, it does not own it, and it changes for different reasons.
2. **Bookings is a sub-feature of Contacts**, sealed with its own top module. It can become an area
   later, when someone owns provider integration. Because it is sealed, that is a move, not a
   redesign.
3. **Data connections is its own area**, upstream of Telemetry and Workspace. Dashboards can read
   stores Cadence did not write (bring your own), so it is broader than telemetry storage.
4. **Booking outcomes reach plans in the same transaction**, through a callback Contacts defines and
   Contact planning registers. It is behaviour-preserving, and it avoids relying on the in-process,
   non-durable event bus.
5. **Attention is a backend area** with the generic issue contract in §5.

## Consequences

- An area is a product unit that one owner, or one agent, can hold in mind. Its authoring,
  orchestration, runtime plug-ins, screen queries and tables sit together.
- Mix enforces the dependency direction between areas. The plane direction is enforced by the checker
  instead of by Mix.
- Some inversion is intrinsic and stays. Fleet still asks "is this station used?", now through a
  registered callback rather than by naming Ground network.
- The work is about the size of ADR-025's stages together, and it re-moves code stage 2 just moved.
  Every open branch rebases again at phases 2 and 3.
- Reads' role as "the only layer that may read every schema" ends. The fleet directory views are the
  only sanctioned cross-schema read.

## As built

Built 2026-12-17 on `areas/integration` (the DAG scaffolding was removed at landing; the decision
log is `docs/architecture/area-split-decisions.md`). The eleven area apps plus Platform exist, the plane apps
(`cadence_management`, `cadence_control`, `cadence_data`) and `cadence_reads` are gone, and
`mix cadence.architecture.check` reports 0 with no baseline. What differs from the proposal above:

- **Namespaces, apps, names.** The apps are `cadence_<area>` with the area in snake case, so the Mission
  runtime is `cadence_mission_runtime` (not `cadence_runtime`); config is `config :cadence_<area>`;
  test databases are `cadence_test_<app>_<partition>`. A feature keeps its name unless it collided inside
  its area (DEC-X0-1). Contribution contracts needed by several areas are a library package,
  `packages/cadence_contributions` (DEC-X0-7).
- **Pre-extraction nodes.** The seams S1-S7 were not enough on their own. Ten extra nodes landed before
  any area was extracted: `X0i`, `X1`, `W1` (the Control wiring features split per area), `D1`
  (contribution contracts), `T1`, `F1a`, `G1a`, `G1b`, `F1b` and `C1` (`Control.Contacts` split in
  place into Bookings, Schedule, Execution and Settlement) (DEC-X0-10, DEC-X0-8). Extraction moved
  module and file in one step, upstream area first, one node per area (DEC-ORCH-1), so there was no
  separate namespace phase.
- **Two matrix amendments** (DEC-X0-2): Commanding may depend on Telemetry (verifier evaluation reads
  telemetry points) and Contacts on Data connections (settlement reads the source watermark). Both are
  acyclic; section 2 above is patched.
- **Re-homes.** 26 features moved to a different area than the proposal's table implied (DEC-X0-3), for
  example the per-mission process tree, model promotion's apply side, and the screens that compose
  several areas (to Workspace). Fleet owns the per-mission process tree and the registered
  `MissionProcess` plug-ins (DEC-X0-6).
- **Boundary was not adopted** (DEC-BS-1). The spike found the same area edges as the checker, but it
  needed about 30,000 generated dependency entries, could not express roles or the plug-in exemption,
  silently disabled cross-app sealing when several apps ran the compiler, and added 18% CPU to a forced
  compile. The checker keeps direction and sealing; strict areas are the only mode (DEC-AZ-1) and the
  surface rule applies between areas (DEC-AZ-2).
- **The in-area-join rule** (DEC-AZ-3). Inside one area a statement of any role may read and join all the
  area's tables. Cross-schema reads are findings except the fleet directory views, which live in Fleet's
  schema. Three in-area ports that existed only to dodge the old rule were deleted.
- **Sibling references** inside one area are counted, not blocking (DEC-AZ-4); 482 file edges in 200
  feature pairs at the end of AZ.
- **Attention and the pass contribution.** The attention contract began in Platform (DEC-S4-1) and moved into
  the Attention area (`Cadence.Attention.Issues`), which reads the sources, actors and directory
  registered in `config :cadence_attention` (DEC-E2-1, DEC-E2-3); the queue kinds are attention sources, so `Attention.load` is the action queue
  (DEC-S4b-1). Pass contributions are Contacts' port, registered by the areas that contribute to a pass
  row (DEC-C1-4, DEC-E7-2). Dashboard observable kinds, organization-audit sources and settings sections
  are registered per area and read by Workspace (DEC-S5a-1, DEC-S5b-1, DEC-S7b-4).
- **Roles stayed as a checker feature.** The planes survive only as roles in the area map; the checker's
  plane vocabulary is gone (DEC-AZ-5). Runtime plug-ins are `Cadence.<Area>.<Feature>.Runtime.*`, not
  `Cadence.<Area>.Runtime.*` (DEC-X0-4).
- **Databases.** One Postgres schema and one baseline per area that owns tables (eleven; Attention has
  none), `20261217003801..11`. A test database is the area's stack: its schema plus the schemas of the
  areas it depends on (DEC-DB-1). The fleet directory views are in `fleet`.
- **Residual coupling.** Five foreign keys point from an earlier area to a later one
  (`contacts.provider_reservations` to contact planning, three keys; `models.mission_model_authored_versions`
  to fleet, two keys). The later area's baseline adds them (DEC-DB-2). Removing them is a design change
  for a future node.
- **`test.planes` kept its name** (DEC-CI-1): it runs every area's boot test and its no-start
  (`plane_test/<area>/`) suites, because the roles are still the planes. CI keeps two partitioned core
  jobs; selective CI by area is deferred. `mix test.<area>`, `mix test.root` and the test-home check are
  as proposed.
- **Console.** Controllers are grouped by area, `CadenceWeb.Console.<Area>.*` (DEC-WB-1). Routes and JSON
  shapes are unchanged except where a seam said otherwise (DEC-S4-3, DEC-E2-2).
- **Open follow-ups.** The ownership questions in [Follow-ups](#follow-ups) remain open; the
  config-inversion check should also require the behaviour in the reader's area or upstream (DEC-ORCH-37).

## Follow-ups

- **Attention re-evaluation.** Once S4 has landed, review how much of Attention could be composed in
  the console from each area's public API, and whether what remains (alerting, escalation) is better
  placed elsewhere.
- **Mission runtime ownership questions:**
  - Whether alarm episodes keep opening inside the telemetry persistence transaction once they go
    through the output sink.
  - Whether `Limits`' definition store belongs to Telemetry's authoring role.
  - Whether COP-1 is Commanding's or the runtime's protocol.
- **Pass prediction.** If local pass prediction is meant to drive planning, it moves from Ground
  network to Contact planning. Today it only enriches screens; the planner books from the provider's
  opportunity search.
- **Fleet entry switches.** Whether the fleet entry's per-area switches (`commanding_enabled`)
  become a `capabilities` map keyed by participant.
