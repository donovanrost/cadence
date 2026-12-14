# Plane split, stages 1 and 2: work DAG

Goal: the end state of [ADR-025](../docs/decisions/025-three-planes-platform-and-libraries.md).

**Stage 1** (through MS2): every module in `apps/cadence/lib` sits under `Cadence.{Management,Control,Data,Platform,Reads}`
or in a pure package under `packages/`. The checker classifies by prefix alone, and there are zero
wrong-way dependencies, and each layer has its own test suite and boot-isolation check.

**Stage 2** (through MS3): each layer is its own umbrella app, Mix enforces the direction, and the
database has one Postgres schema per layer with squashed migrations.

Inputs:
- [AGENT_GUIDE.md](AGENT_GUIDE.md): how a node agent works.

Each node is run by one Sonnet agent. The orchestrator (an Opus session) schedules nodes, sets up
worktrees, merges, reviews the ◆ gates and triages milestones.

## Orchestration protocol

- **Branches.**
  - Integration branch: `planes/integration`, cut from `origin/develop` e2f5de614, with no upstream.
  - Node branches: `planes/<ID>`, in `~/.herdr/worktrees/cadence/planes-<id>`, cut from the
    integration branch once every dependency is merged (`planes/scripts/new-node.sh <ID>`).
- **Ready rule.** A node is ready when all its dependencies are merged.
  - At most **3 nodes at once**, because laptop 1 is shared.
  - A ■ barrier runs **alone**: drain in-flight nodes first.
  - **Nothing starts until the user says go** (12-12: other agents were still finishing work on
    the laptop).
- **Merge.** `planes/scripts/merge-node.sh <ID>` makes a `--no-ff` merge titled
  `Merge node <ID>: <summary>`. After each code merge, the orchestrator runs the gate on the
  integration branch.
  - Rename conflicts get the node's move script replayed on the new base. Every move goes through
    the P2 tool, so a move can always be replayed.
- **Strict checker.** `cadence.architecture.check` classifies by module prefix alone and fails on
  every finding: there is no MAP, no baseline and no list of exempt features (Z1a deleted the first
  two, Z1z the third). The surface rule covers every plane and Platform feature (Reads is never a
  sink), and only `Cadence.RootComposition` may be referenced from a plane, Reads or Platform.
- **◆ Review gate (P1, L1, EV, SP, B0, S0).** The node writes its design as
  `planes/nodes/<ID>-design.md` and stops. The orchestrator approves it, or sends it back, before
  the node implements it or any dependent starts.
- **Milestones.**
  - **MS1** follows the foundations. The full local gate runs, then CI is dispatched on the pushed
    integration branch, with the user's OK before the first push.
  - **MS2** ends stage 1 (after Z1z, Z2b and T1), with the same steps plus the browser e2e.
  - **MS3** ends stage 2, with the same steps as MS2.
  - Failures go to BUGS.md; a BF-n node is scheduled when a fix is worthwhile.
- **Done.** After MS3, X1 deletes `planes/`. The landing decision is the user's.

Size: **S** less than half a session · **M** about one session · **L** a long session.

## Graph

```mermaid
flowchart TD
  subgraph P0[Tooling]
    P1{{P1 prefix checker + baseline ◆}}; P2[P2 move tool]
  end
  subgraph P1x[Foundations]
    PF1[[PF1 platform infra ■]]; PF2[[PF2 tenancy + identity ■]]; RN[[RN Runtime → Data ■]]
    EV{{EV event store ◆}}; L1{{L1 library design ◆}}; L2a[L2a boundary + wiring]; L2b[L2b semantics]; L2c[L2c capabilities]; L2d[L2d flight types]
    MS1([MS1 milestone])
  end
  subgraph P2x[Single-layer moves]
    D1[D1 data: telemetry family]; D2[D2 data: ingress family]
    M1[M1 mgmt: catalog family]; M2[M2 mgmt: setup family]; R1[R1 reads merge]
    SP1[SP1 listener authorization]; SP2[SP2 SCID routes push]
  end
  subgraph P3x[Feature splits]
    C1[C1 commanding]; C2[C2 contacts]; C3[C3 contact planning]; C4[C4 ground networks]
    C5[C5 activations + plane facades]; C7[C7 data sources]
  end
  subgraph P4x[Dashboards]
    B0{{B0 dashboards design ◆}}; B1[B1 definitions → mgmt]; B2[B2 telemetry query → data]; B3[B3 frames → reads]
  end
  subgraph P5x[Finish]
    Z1a[Z1a strict checker]; ZS[Z1-S1..S9 seal nodes]; S5a[Z1-S5a split]; S5b[Z1-S5b re-home + basis]; S5c[Z1-S5c Reads + seal]; Z1c[Z1c composition ports]; Z1z[[Z1z close ■]]; Z2[Z2 docs]; Z2b[Z2b docs touch-up]; T1[T1 per-layer suites + boot isolation]; MS2([MS2 milestone])
  end
  subgraph S2x[Stage 2 · apps and database]
    S0{{S0 stage 2 design ◆}}; CT[[CT Contracts purity ■]]; CP[[CP layer compositions ■]]; TS[[TS test homes ■]]; DB[[DB per-layer schemas + squashed migrations ■]]
    AP[[AP extract cadence_platform ■]]; AD[[AD extract cadence_data ■]]; AM[[AM extract cadence_management ■]]
    AC[[AC extract cadence_control ■]]; AR[[AR extract cadence_reads ■]]; AZ[AZ root app + checker trim + docs]
    MS3([MS3 milestone]); X1[X1 remove planes/]
  end
  P1 --> PF1; P2 --> PF1; PF1 --> PF2; PF2 --> RN
  PF1 --> EV; P1 --> L1; L1 --> L2a; PF1 --> L2a; L2a --> L2b & L2c & L2d
  RN --> MS1; EV --> MS1; L2b & L2c & L2d --> MS1
  MS1 --> D1 & D2 & M1 & M2 & R1
  D1 & D2 & M1 & M2 --> SP1 & SP2
  C4 --> SP1
  D1 & D2 & M1 & M2 & R1 --> C1 & C2 & C3 & C4 & C5 & C7
  SP1 --> C2
  R1 --> B0; L2d --> B0; B0 --> B1 & B2; D1 --> B2; B1 & B2 --> B3
  C1 & C2 & C3 & C4 & C5 & C7 & B3 & SP1 & SP2 --> Z1a & Z2 & T1
  Z1a --> ZS & Z1c; ZS & Z1c --> Z1z
  Z1a --> S5a --> S5b --> S5c --> Z1z
  Z1z & Z2 & T1 --> Z2b; Z1z & Z2b & T1 --> MS2
  MS2 --> S0 --> CT & CP; CP --> TS; CT --> TS; TS --> DB --> AP --> AD --> AM --> AC --> AR --> AZ --> MS3 --> X1
```

The gate nodes are deliberately not on the critical path for unrelated work. L1 runs in parallel
with the PF barriers. B0 can start as soon as R1 and L2d land, while the C nodes run.

## Nodes

Every node:
- moves its MAP rows (lib modules plus their tests) with the P2 tool;
- updates every caller, including `cadence_web`, `config/`, `dev/` and `scripts/`;
- fixes the wrong-way baseline entries it owns;
- runs the gate plus the targeted tests of everything it moved.

"Fix" means redesign the call: move the decision to its owning layer, add a `Contracts.*` type, or
have control build a spec. It never means a wrapper, alias or `defdelegate`.

### Tooling

**P1 ◆ Prefix checker and baseline** · L · deps: none
- Rewrite `Cadence.Architecture.PlaneBoundary` and `ContextBoundary` to the ADR-025 rules:
  - a layer from the `Cadence.<Layer>.` prefix; `packages/*` is library, `cadence_web` is web;
  - a fixed composition list;
  - context = the `<Feature>` segment;
  - the direction table in ADR-025 §2;
  - the public-surface rule in §4 (a feature's top module or `Contracts.*`);
  - the Reads read-only schema exception.
- Unmoved files take their layer from `planes/MAP.tsv` and their context from today's context
  ledger, as a **temporary fallback** that Z1 deletes.
- Generate the baseline of current wrong-way edges, each tagged with the MAP node of its source
  file. The check fails on a new edge, and also on a stale entry.
- Keep the summary line the gate parses (`dependency boundaries: 0 ...` = nothing new).
- The design doc covers: the rule encoding, the baseline format and location, how Reads'
  read-only rule is detected (schema use vs `Repo` writes), and the edge count per node.

**P2 Move tool** · M · deps: none
- `planes/scripts/move.exs`. Given a list of `old module → new module` pairs (prefix or exact),
  it:
  - `git mv`s the lib and test files to the paths the new names imply;
  - rewrites every reference in `apps/`, `packages/`, `config/`, `dev/`, `scripts/` and `docs/`;
  - runs `mix format`.
- References to rewrite include:
  - full names;
  - `alias A.{B, C}` groups;
  - `as:` aliases;
  - `"Elixir.X"` strings, and atoms in config and job handler lists;
  - `Module.concat` literals.
- It reports alias collisions (two modules left with the same last segment in one file) instead
  of guessing.
- Prove it on a throwaway rename in its own worktree: compile `-W` and the test-file compile pass.
  Ship the move manifest format each node commits under `planes/scripts/<ID>/`.

### Foundations

**PF1 ■ Platform infrastructure** · M · deps: P1, P2
- Rows marked PF1: Repo, persistence, jobs, secrets, ids, listing, JSON boundary, notifications,
  observability, architecture, dev profile → `Cadence.Platform.*`.
- `Cadence.Repo` becomes `Cadence.Platform.Repo`, which touches every query module. Hence the
  barrier.
- Fix observability's references into contacts, commanding and control: the planes emit;
  observability attaches to event names, not plane modules.
- `config/*.exs` changes with the move (the `ecto_repos` and Repo config keys).

**PF2 ■ Tenancy and identity** · L · deps: PF1
- Rows marked PF2: accounts, auth (`Scope`), organizations, administration, missions →
  `Cadence.Platform.*`.
- Fix the platform → plane edges this exposes: account and mission code calling management or
  control. Each becomes either a plane calling platform, or an event the plane consumes.
- `Scope` is used nearly everywhere, hence the barrier.

**RN ■ Runtime → Data** · M · deps: PF2
- `Cadence.Runtime.*` (110 files) → `Cadence.Data.*`, including
  `Runtime.ProcessNamespace` → `Data.ProcessNamespace`. Supervisor names follow.
- Fix data → composition edges (the 27 `runtime → runtime` edges into composition values are the
  ProcessNamespace and registry; they become plain Data-internal references).

**EV ◆ Operational event store into platform** · M · deps: PF1
- Design how `operational_events` stops naming plane modules: today it has 12 edges into runtime,
  6 into data_sources and about 4 into contacts and activations. Planes own and register their
  payload types; the store keeps them opaque.
- Then move it to `Cadence.Platform.OperationalEvents` and implement the design.

**L1 ◆ Library design** · M · deps: P1 · approved; see `planes/nodes/L1-design.md`
- Four packages: `cadence_boundary`, `cadence_semantics`, `cadence_capabilities`,
  `cadence_flight_types`. 50 of the 96 L2 rows are library files; 46 are re-homed to their plane
  (design 4.5, DEC-ORCH-6.1).

**L2a Boundary package and wiring** · M · deps: L1, PF1
- Start by re-verifying every re-homed file's users against the compiled graph on the current
  tree (PF1 has renamed things), and correct MAP (46 rows: `target_layer`, `node`) before any move.
- Skeletons and wiring for all four packages (mix.exs, locks, app deps, root `@child_apps`, CI
  `test-packages`, `.dockerignore`, ingress-benchmark Dockerfile), so L2b-d only add files.
- `cadence_boundary`: move `Platform.Ids`, `ContractNormalization`, `Fingerprint`,
  `SecretMetadata`, `Platform.ContentBasis` (from `cadence_catalog`) and delete `Catalog.Ids`;
  `JSONBoundary` → `Cadence.Platform.JSONBoundary`. Tests move with them.
- `Cadence.Architecture.LibraryPurity` in `mix cadence.architecture.check` (allow-lists exactly the
  `Ids` boot-nonce `:persistent_term` call, reason in a comment).
- Owned baseline entries (23): 16 `-> Ids`, `DataSource -> SecretMetadata`,
  `SourceCapabilities` and `SourceWatermark -> ContractNormalization`, `SourceHealthEvent` and
  `SourceWatermarkEvent -> Fingerprint`, `DeploymentStatus -> Jobs.Job`, `Facts -> EventBus`.
- The move tool renames within a project only: run the manifest, commit, then a committed
  `git mv` script moves renamed files and tests into the package, committed separately.

**L2b Semantics package** · M · deps: L2a
- 18 files → `cadence_semantics` (`Cadence.Semantics.*`), the `PlanSource` protocol split of
  `PlanIndex` (library map form, data ETS form), registry as a required argument with the default
  in `ExtensionCatalog.registered_algorithms/0` (callers pass it in where they can), the `Terms`
  prefix/application fix, 7 test files and 1 support file.
- Owned baseline entry (1): `SemanticRuntime -> PlanIndex`.

**L2c Capabilities package** · S · deps: L2a
- 19 files → `cadence_capabilities` (`Cadence.Capability.*`), 2 test files. No owned baseline entry.

**L2d Flight types package** · M · deps: L2a
- 13 files → `cadence_flight_types` (`Cadence.Flight.*`), `AdapterRegistry` policy as an argument
  with the default in `ExtensionCatalog.adapter_policy/0`, delete `Validation.sanitize/1` and point
  its 18 control callers at `RedactedJson`.
- Owned baseline entry (1): `GroundNetworks.Validation -> Platform.RedactedJson`.

**MS1 milestone** · deps: RN, EV, L2b, L2c, L2d. The full local gate, then CI on the pushed integration
branch.

### Single-layer moves (up to 3 in parallel)

**D1 Data: telemetry family** · M · deps: MS1
- Telemetry, limits, alarms, derived telemetry, semantic observations, action requests, and the
  non-pure semantic runtime files → `Cadence.Data.*`.
- Fix this family's data → management edges that don't need SP (capability lookups that L2 made
  library calls). Leave the spec-shaped ones to SP and record them.

**D2 Data: ingress family** · M · deps: MS1
- Protocol, ingress, ingress archive, ingress journal, CFDP, provider adapters, replay (today
  classified control; it moves to data) and the 4 stateful `application_dispatch` files →
  `Cadence.Data.*`.
- Routing-rule authoring, if any is found, goes to management.

**M1 Management: catalog family** · M · deps: MS1
- Catalog, mission models, governance, configuration (change sets) → `Cadence.Management.*`.
- Fix management → data edges, e.g. governance → application_dispatch (13) and mission_models →
  semantic_runtime (5): after L2 they should be library calls; otherwise redesign.

**M2 Management: setup family** · M · deps: MS1
- Comms, spacecraft and its store, spacecraft type and its store, source endpoints, applications,
  capabilities (non-library remainder), extensions → `Cadence.Management.*`.

**R1 Reads merge** · M · deps: MS1
- `projections/`, `mission_events`, `ops` → `Cadence.Reads.*`. `reads/dashboards` stays put for
  B3.
- Fix plane → reads edges: control → projections (2), telemetry → projections (2), applications
  → reads (3), and others. A plane may not read Reads; it uses its own store or a plane public
  read.

**SP ◆ Exact runtime spec** · done as design; see `planes/nodes/SP-design.md` (approved, DEC-ORCH-13.1 to 13.5)
- Survey result: data already runs from exact specs except two live reads: the listener credential
  index (the one baselined edge) and the SCID routes pulled through `config :cadence, :scid_routes`.
  Pattern: control derives a data-owned, identified, leased value and pushes it with a typed
  request; data reports what it holds; control reconciles (design sections 2 to 4).

**SP1 Listener authorization** · M-L · deps: D1, D2, M1, M2, C4 (hard: both touch
`provider_delivery_credentials.ex`; start after C4 merges)
- Scope: design sections 3 and 8. `Data.ProviderAdapters.Contracts.*`, a pure `Authorization`, the
  spec field outside the hash, `update_listener_authorization/6` and `listener_authorizations/1`;
  `Control.DeliveryListeners` (Eligibility, Reconciler, `runtime_spec` hook); `Management.Comms` top
  module, the credential fact and `generations/5` at the credential owner; delete
  `ProviderDeliveryListenerRead`. Removes the D2 baseline entry.
- Tests (design section 5): data tests build the spec directly; control eligibility and reconciler
  tests; `inbound_delivery_tls_test.exs` re-cut into data, control and integration files.
- Must precede C2 (both edit `Control.Contacts.runtime_spec/2` and `start_realized_contact/1`).

**SP2 SCID routes push** · M · deps: D1, D2, M1, M2
- Scope: design section 4. `ScidRoutes` to `Data.Protocol.Contracts`, `ScidRoutesBasis` and
  `UpdateScidRoutes`, the coordinator holds the basis, `ScidRoutesCache` reads it, `Control.ScidRoutes.Reconciler`,
  `config :cadence, :scid_routes` deleted. No interim exception.
- Tests: `scid_routes_cache_test` pushes a basis; control reconciler test; first-partition ordering.
- Does not touch contacts; blocks only Z1.

### Feature splits (up to 3 in parallel; all depend on D1, D2, M1, M2, R1)

Each splits one mixed feature into `Management.<F>`, `Control.<F>` and/or `Data.<F>`. Each half
gets a top module plus `Contracts.*`. Existing facades for the feature in `management/` and
`control/` are deleted, not ported.

- **C1 Commanding** · L
  - Requests, approvals and policy → management.
  - Queue, release, dispatcher and verifier → control.
  - Encoder → data.
  - Delete `Management.Commanding` (3 delegates) and `Control.Commanding`'s `LegacyCommanding`
    alias.
- **C2 Contacts** · L · also deps: SP1
  - Profiles, paths, templates and bindings → management.
  - Reservations, scheduling and provider clients → control.
  - Downlink records and diagnostics → data.
  - Delete `Management.Contacts` (16 delegates) and the delegates in `Control.Contacts`.
  - Seal `Data.ProviderAdapters` (DEC-ORCH-13.5).
- **C3 Contact planning** · M
  - Requirements, plans, approvals, policies and repair links → management.
  - Planner, fleet automation, repairs and executions → control.
- **C4 Ground networks** · M
  - Accounts, credentials, grants and audit → management.
  - Provider events, evidence, errors and validation → control.
  - Delete `Management.Providers` (7 delegates). `Control.Providers` conforms to the convention.
- **C5 Activations and the existing plane folders** · M
  - `activations/` → control (requests → management).
  - The rest of `management/` and `control/`: delete the remaining delegate facades
    (`Control.{Configuration, ConfigurationGeneration, DerivedTelemetry, ManagedResources,
    MissionModelPromotion, Scheduling}`, `Management.ManagedResources`), and put the survivors in
    feature form.
- **C7 Data sources** · M
  - Definitions → management; health and watermarks → data (Reads projects them, it does not own them); value types → library
    (if L2 didn't already).
  - Delete `Management.DataSources` (39 delegates). The two "host adapter" files
    (`writes.ex`, `platform_bindings.ex`) get an owning layer.

### Dashboards

**B0 ◆ Dashboards design** · M · deps: R1, L2d · done; see `planes/nodes/B0-design.md`
- Result: definitions → `Management.Dashboards` (70 files, 29 of them `Contracts`); the engine,
  registry, sources, resolver, data links, readiness, cache, breaker and screens → `Reads.Dashboards`
  (149 files); Data gets only `Data.TelemetryQuery`, a sealed backend-agnostic series query
  (DEC-ORCH-12). The MAP `dashboards:*` guesses are replaced by the design's per-file table.

**B1 Definitions → management** · M-L · deps: B0
- Moves 67 files by `planes/scripts/B1/moves.txt` (manifest in the design), splits
  `Dashboards.Management` into sharing, library and playlist modules, deletes the `Contracts`,
  `Lifecycle` and `Personalization` facades, adds the `Management.Dashboards` top module (keyed
  reads and use-case commands) and `Contracts.Facts`. Edits about 18 web files.
- Publishing use cases take `publish_readiness:` (a function the web layer supplies).
- Commit order: first fix the 8 management→Reads edges (the 5 baselined, plus the 3 new ones
  `Lifecycle → PublishReadinessPayload`, `StatelessAuthoring → PublishReadinessPresentation`,
  `WidgetRegistry → RuntimeCacheKey`) while MAP still says management; then move; then re-home all
  219 MAP rows (Management 70 → B1, Reads → B3, new Data rows → B2) and `--prune-baseline`; then web.
- Owns every remaining B0 baseline entry (re-tag them to B1). Seals `Management.Dashboards`.

**B2 `Data.TelemetryQuery`** · M-L · deps: B0, D1 (C7 soft)
- Carves the fetch half of `Sources.Telemetry`, `QueryOptions`, `PhysicalSampleRequest`,
  `RevisionState` and `SampleInspection` into `Data.TelemetryQuery` with `Contracts.{Query, Target,
  Result, SampleQuery}`; Reads keeps the warning-bearing planning and calls it. Tests move from
  injected funs to a stub `HistoryStore` backend. Runs in parallel with B1; no baseline entries;
  seals `Data.TelemetryQuery`. Fallback if the seam is too entangled: "Data owns nothing", logged.

**B3 Engine, sources and runtime → reads** · L · deps: B1, B2
- One manifest: `Cadence.Dashboards.* -> Cadence.Reads.Dashboards.*` plus
  `EffectiveInterval -> Cadence.Reads.OperationalIntervals.EffectiveInterval`. Needs B1 first,
  because the prefix rule would capture management modules.
- Builds `Reads.Dashboards.Supervisor` (cache, breaker, fact consumer) as an Application sibling and
  removes those children from `Reads.Supervisor`; the fact consumer subscribes to the dashboard fact
  and starts whenever invalidation is enabled. Owns no baseline entries; `Reads.Dashboards` stays
  unsealed.
- Option: cut at the engine into B3a (engine, planner, registry, cache, supervisor, readiness) then
  B3b (`Sources.*`, resolver, data links) if one session is too small.

### Finish

**Z1 ◆ Strict checker and sealing plan** · M (design, DONE) · deps: all C, B3, SP1, SP2, BF-1
- Design: `planes/nodes/Z1-design.md` (DEC-ORCH-17). Replaced by the nodes below. The measuring script
  is `planes/scripts/Z1/unsealed.exs` (776 plane edges, 716 Platform edges). Every seal node runs it
  before and after and pastes both totals into its report.
- Common rules for the seal nodes (S1-S9): triage table first (`planes/nodes/<node>-triage.tsv`, one
  row per outside-referenced sink module with its shape: Contracts, top module, Reads, re-home); moves
  through the move tool; tests move with their modules; no function-body edits except forwards and
  moves; remove the node's features from `planes/unsealed_features.txt`; gate green. No `Queries.*`
  surface without the orchestrator's approval (DEC-ORCH-17.1).
- Waves (3 at once): 1 Z1a, S1, S5 design (done); 2 S2, S3, S6; 3 S4, S7, S8; 4 S5a-c in order, S9, Z1c; 5 Z1z alone.

**Z1a Strict checker** · M · DONE · deps: none (design section 4; `planes/nodes/Z1a.md`)
- Delete `PlaneMap` and `planes/MAP.tsv`, `LegacyContext`, `LegacyRowLedger`, `Baseline` and its file,
  `DashboardBoundary`, the "disagrees" count; replace `sealed_features.txt` with the shrinking
  `planes/unsealed_features.txt`, seeded with every plane and Platform feature that has a surface edge;
  a listed feature with no surface edge fails.
- Add the raw-SQL string-table check, the config-inversion check (DEC-SP-4; adds the management-owned
  `GenerationBuilder` behaviour for `:configuration_generation`) and fix its two real findings
  (`Control.Ephemeris` SQL, `ProviderDeliveryCredentials` reading `mission_providers`). Keep the gate
  summary line shape. Update AGENT_GUIDE rule 3 and this file's baseline text.

**Z1-S1 Platform surface** · M (mechanical) · deps: Z1a (716 edges)
- Persistence helpers to one-module features, `Auth.Scope` to `Auth.Contracts.Scope`, `Platform.Policy`,
  `ActorRef` to `Accounts.Contracts`, Accounts, Secrets, SegmentArchive, Administration, Jobs, Listing,
  Missions, Observability, Organizations, Notifications (design 3.5).

**Z1-S2 Fleet configuration** · L · deps: Z1a, S1 (217 edges)
- `Management.{Comms, Spacecraft, SpacecraftTypes}`; `StationRefs` to Reads; the Ephemeris routing read.

**Z1-S3 Catalog and models** · M · deps: Z1a, S1 (93)
- `Management.{Catalog, MissionModels, Governance}`.

**Z1-S4 Applications and configuration** · M · deps: Z1a, S1, S3 (91)
- `Management.{Applications, Configuration, Extensions, SourceEndpoints}`; `ConsoleContext` to Reads.

**Z1-S5 ContactPlanning** · XL in three nodes · deps: Z1a, S2 (`station_ref_index/2`) (101 edges)
- Design DONE and approved: `planes/nodes/Z1-S5-design.md` (DEC-ORCH-18), triage
  `planes/nodes/Z1-S5-triage.tsv`. `Management.ContactPlanning` becomes three features (A plans and
  results, B `ContactRequirements`, C `PlanningPolicies`); the run lifecycle re-homes to
  `Control.ContactPlanning`; control reads authored inputs through one `PlanningBasis`.
- **Gate for S5a-c (hard):** the authorization and approval tests listed in design section 8 stay
  byte-identical (only aliases, module names and paths differ; the `git diff -M ... | grep` check in the
  design returns nothing). S5a adds a test that two concurrent approvals still serialize on the moved
  `FOR UPDATE` requirement lock (same transaction, statement verbatim).
- **S5a Split and Contracts** · L, mechanical · deps: Z1a, S2. Design sections 3, 6 (Contracts), 8
  commits 1-3: Contracts moves, split C then B then the A residue, B and C top modules, the web callers.
  Includes the approval-time requirement lock move into B and the new concurrency test.
- **S5b Re-home and PlanningBasis** · L · deps: S5a. Design sections 2, 4, 7, 8 commits 4-7: the seven
  fleet-start functions on B, the run lifecycle, start, optimizer, lock, reviews, repair links and
  `PlanResubmission`/`PlanOperations`/`PlanSubmissions` to control, `PlanningBasis` and its tests, A's
  results and updates groups, control switched.
- **S5c Reads moves and seal** · M · deps: S5b. Design section 6 (Reads) and commits 8-9; deletes
  `Management.ContactPlanning` from `planes/unsealed_features.txt`; pastes the 101 to 0 totals.
- S7 and S8 do not touch the planning folders or Reads planning modules, so no edge is kept; they stay in
  the same wave as before. If a rebase shows a shared file, name it here.

**Z1-S6 Contacts and attention** · L · deps: Z1a, S1 (84)
- `Control.{Contacts, UplinkReadiness}` and the `ActivationExecution` attention source; attention
  sources move to Reads, two are split (design 3.4, 3.5).

**Z1-S7 Commanding** · M · deps: Z1a, S6 (34)
- Group workflows to the top module, group screen reads to Reads, `ExpiredGroupAttention`.

**Z1-S8 Telemetry** · M · deps: Z1a, S1 (64)
- `Data.{Telemetry, DerivedTelemetry}`: point reads into `Data.TelemetryQuery`, Contracts for samples and facts.

**Z1-S9 Rest of Data** · M · deps: Z1a, S8 (92)
- `Data.{Runtime, Limits, Semantics, Alarms, Protocol, Replay, Dispatch, ActionRequests, IngressJournal}`;
  runtime spec types to `Data.Runtime.Contracts`.

**Z1c Composition ports** · S · deps: Z1a, S1 (23 references)
- `Platform.ExtensionPorts` behaviour, config key `:extension_ports` implemented by `ExtensionCatalog`
  (documented inversion line); replace the layers' `ExtensionCatalog` references (DEC-ORCH-17.6).

**Z1r Reads writes nothing** · M · deps: S6, S8 (DEC-ORCH-22)
- Reads must not write plane state (ADR-025 §1). Moves the writers out of Reads:
  - `Reads.{TelemetryLatestValues, TelemetryLatestLimitStates, DerivedTelemetryLatestValues}` replace data's
    current-value stores, so they become data projections;
  - the acknowledge/resolve actions of `Reads.{ContactStartAttention, ContactSettlementAttention,
    ScidMismatchAttention}` write contact lifecycle rows, so they move to control, with the Reads halves only
    reading (the S6/S7 split shape).
- Sweeps every Reads module for calls to plane functions that write, and lists or fixes each one. Platform
  audit writes are the documented exception (DEC-ORCH-12.4).
- Adds a checker rule if one is feasible: a Reads module may not call a plane top function whose name or
  `@doc` marks it as a write. At least, the rule is documented and listed for Z2b.

**Z1w Console actions call planes** · M · deps: Z1r, S9 (DEC-ORCH-23)
- The console's attention actions (acknowledge, resolve, retry, discard, approve) call the owning plane
  or Platform function directly. The Reads source only builds the item. This applies to the Z1r
  allow-list wrappers: `PassResolutionAttention`, `ExpiredGroupAttention`, `ArchiveQuarantineAttention`,
  `JobOutcomeUnknownAttention`, `IngressBackpressureAttention`, the three contact sources, and
  `Reads.MissionModelApprovals.approve`.
- Authorization moves with the action (IngressBackpressure's authorization leaves Reads).
- The `ReadsWrites` allow-list ends with only the Platform audit and notification entries
  (DEC-ORCH-12.4).

**Z1z Close** · S ■ · deps: S1-S9, Z1c, Z1r, Z1w · DONE
- Delete `unsealed_features.txt` and its loader; turn on `composition_reference` (only
  `RootComposition` allowed); the surface rule now applies to every plane and Platform feature (Reads
  never a sink); final full local gate.

**T1 Per-layer suites and boot isolation** · M · deps: all C, BF-1 (DEC-ORCH-16)
- ADR-015 §14 for the new layers.
  - Give each layer a `mix` alias that runs only its tests: `test.platform`, `test.management`,
    `test.control`, `test.data`, `test.reads`. Tests move with their modules, so `test/cadence/<layer>/` is
    the natural root; tests that span layers go under `test/integration/`.
  - Give each layer a boot-isolation test proving its supervisor starts with only Platform (and,
    for Control, Management and Data).
- Replace today's boot-isolation suites for the old categories (Management, Control, Runtime,
  Projections, Platform) rather than keeping both. Wire the aliases into CI as separate jobs if
  that is cheaper than the current split; say so in the report rather than changing CI's shape
  unasked.
- Moves before T1 keep the existing suites green; T1 only re-cuts them.

**Z2 Docs** · M · deps: all C, BF-1 (DEC-ORCH-16); final touch-up after the Z1 nodes
- Developer architecture guide, context dependency policy, the plane target doc (rewrite it to
  ADR-025, or mark it superseded), the CLAUDE.md architecture reference, how-tos naming moved
  modules.
- ADR-025 → Accepted for stage 1.
- ADR-025 §6: add the exact-spec and lease rule (leased, identified, pushed values; DEC-ORCH-13.5).
- ADR-025 §1: reword "the dashboard telemetry query engine" (Data) to the telemetry series query
  (`Data.TelemetryQuery`); the dashboard engine and sources are Reads (DEC-ORCH-12).

**Z2b Docs touch-up** · S · deps: Z1z, T1
- The "Post-Z1 touch-up" list in `planes/nodes/Z2.md`: context policy and ADR-025 section 4 (surface
  rule covers every feature; drop the 776 figure and sealed-list wording; add the Reads-is-not-a-sink
  sentence, DEC-ORCH-17.2, and the string-table rule), delete the "transitional pieces" paragraph and
  the ADR Follow-ups bullet for Z1, flip "public-surface rule covers every feature" and "each plane's
  tests run alone" in the target doc, a "Running a layer's tests" paragraph in the developer guide,
  CLAUDE.md code-quality commands. The stale historical names stay.

**MS2 milestone** · deps: Z1z, Z2b, T1. The full local gate, CI on the pushed integration branch, and
the browser e2e. Stage 1 is complete here; the user may choose to land it before stage 2 starts.

### Stage 2: apps and database

Every stage 2 node is a ■ barrier: each one rewrites `mix.exs` files, `config/`, CI and the
workspace tooling that every other node depends on.

**S0 ◆ Stage 2 design** · M · deps: MS2
- **Applications:** the app list and each app's `deps`, which must match ADR-025 §2 exactly, plus
  the `extra_applications` and start order.
  - Who owns `Cadence.Application` and the composition modules: a thin `cadence` root app, or
    `cadence_web`.
  - How the extension catalog and Mix tasks find their modules once they're split.
- **Repo:** one `Cadence.Platform.Repo` with a migration directory per app, or one Repo per app on
  the same database. Recommend one, with transactions in mind: no transaction may span layers
  (ADR-015 §6.10).
- **Postgres schemas:** one per layer (`platform`, `management`, `control`, `data`, `reads`).
  - `@schema_prefix` vs `search_path`.
  - What Reads' cross-schema queries look like.
  - Grants: whether Reads' DB role gets read-only access to the plane schemas. Recommend whether to
    do this now or record it as a follow-up.
- **Migrations:** squash the current history into per-layer baselines. Tables whose names
  mislead get renamed; list each with the reason.
- **Test databases and partitions:** per app or shared. Include `dev/stack` and seeds.
- **CI and the gate:** the project list, caching, `workspace.run` ordering, and per-app jobs.
- **What the checker still needs:** Mix enforces the direction, but the public-surface rule (§4)
  and Reads' read-only rule (§5) remain.

**CT ■ Contracts purity** · S · deps: S0 (runs with CP) · design: `nodes/S0-design.md` 8.3, DEC-ORCH-25.6
- Add the checker rule "a `Contracts` module references only Contracts, libraries and Platform top modules"
  and fix its 23 offenders (`KnownAtom` under `Contracts`, `PartitionKey`/`BindingSetIndex`, `PlacementEditor`,
  `References`, `ContactStore`, `ProviderError`, the storage row in `Telemetry.Contracts.OperationalEvents`,
  `OperationalEvents.Registry`, the membership references).
- `ActorRef`: the value stays in `Platform.Accounts.Contracts`; the queries (`names/2`, `resolve/2`) become
  functions on `Platform.Accounts`. `FlushTimer` moves to the SegmentArchive feature.
- Targeted tests: each changed module's tests, `mix test.platform`.

**CP ■ Layer compositions** · M · deps: S0 (runs with CT) · design: `nodes/S0-design.md` 3, DEC-ORCH-25.1
- One composition value per layer (`Platform/Data/Control/Reads.Composition`); each layer has one root
  supervisor; `Cadence.RootComposition` becomes the aggregate only `Cadence.Application` uses; no layer
  references it. Job handlers are collected in the root from per-layer keys; `config/job_handlers.exs` goes.
- The 3 wrong-way config reads become values composition passes down: `Platform.Retention` (replay horizon
  computed in Data and passed in) and `ScaleSampler` (settings from `cadence.scale.run`).
- The 9 inversion keys (higher-layer module values) move to composition config (`apps/cadence/config`);
  lower-layer test configs name test doubles.
- Targeted tests: files naming `RootComposition` (5), the boot suites, `mix test.platform` and `test.data`.

**TS ■ Test homes** · M · deps: CT, CP · design: `nodes/S0-design.md` 7.4
- Re-home about 244 test files and 90 support modules to `test/cadence/<home>/` by the lowest app that can
  compile them; split `DataCase`, `RuntimeCase`, `RuntimeTestSupport`, `ConfigCase`; rewrite
  `TelemetryDecomFixtures`, `RelayMissionFixture`, `UplinkSessionFixture`, `SessionTestSupport` against ports;
  delete `BootIsolation` and `runtime_layers:`.
- Targeted tests: every moved file, per layer, then `mix test.planes`.

**DB ■ Per-layer schemas and squashed migrations** · L · deps: TS (design: `nodes/S0-design.md` 4-6)
- Inside the still-single `:cadence` app:
  - move every table into its layer's Postgres schema;
  - squash `priv/repo/migrations` into one baseline per layer, in per-layer directories;
  - apply the approved renames.
- `dev/stack reset` and seeds must work from scratch. QuestDB and the archive are untouched.
- Also in scope: qualify the table names inside the nine trigger-function bodies that mention one; a test
  that each trigger family fires after the move (insert-only, append-only, immutable, org-id sync);
  rename `ops_dashboards` and `comms_ground_stations` with their indexes, constraints and sequences
  (`ops_dashboards_pkey`, `ops_dashboards_scope_idx` are named in changesets); drop the two orphan
  tables (S0 confirmed no trigger, view or function names them); `planes/scripts/DB/verify_baselines.sh`.
- Targeted tests: every schema module's tests plus each layer's suite (T1 aliases). Check Postgres
  headroom first.

**AP ■ Extract `cadence_platform`** · L · deps: DB
- `apps/cadence_platform` gets `Cadence.Platform.*`, its migrations, config and tests.
- Every other project depends on it. It depends only on libraries.

**AD ■ Extract `cadence_data`** · L · deps: AP

**AM ■ Extract `cadence_management`** · L · deps: AD

**AC ■ Extract `cadence_control`** · L · deps: AM
- Depends on management and data.

**AR ■ Extract `cadence_reads`** · M · deps: AC

Each extraction also rewrites its layer's config keys to `config :cadence_<layer>` with a scripted key table
(DEC-ORCH-25.2): AP the platform keys, AD data, AM management, AC control, AR reads; AZ the root keys. Tests
in any app that set a moved key (web, simulator) change in the node that owns the key. A grep for leftover
`(:cadence,` in the moved directories closes each step. Management's boot check asserts it starts nothing.

Each extraction:
- moves the layer's lib, tests, migrations and config into a new app with the deps S0 fixed;
- adds the app to the gate's project loop, `workspace.check` and CI;
- proves with compile `-W` that no wrong-way call remains. A compile failure here means stage 1
  missed something: fix it in the right layer, never by adding a dep.

**AZ Root app, checker trim, docs** · M · deps: AR (DONE)
- What remains of `apps/cadence` becomes the composition root S0 chose, or goes away.
- Trim `cadence.architecture.check` to the rules Mix doesn't enforce.
- Update `docs/` (architecture guide, ADR-021's project layout, CLAUDE.md) and mark ADR-025
  Accepted with stage 2 done.

**MS3 milestone** · deps: AZ. The full local gate, CI on the pushed integration branch, and the
browser e2e.

**X1 Remove `planes/`** · S · deps: MS3.
