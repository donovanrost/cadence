# Plane split, stage 1: work DAG

Goal: the end state of [ADR-025](../docs/decisions/025-three-planes-platform-and-libraries.md)
stage 1. Every module in `apps/cadence/lib` sits under `Cadence.{Management,Control,Data,Platform,Reads}`
or in a pure package under `packages/`. The checker classifies by prefix alone, and there are zero
wrong-way dependencies.

Inputs:
- [MAP.tsv](MAP.tsv): every core file with today's class, its draft target layer and its owning
  node. The draft comes from a heuristic. A node may move a file to a different layer than its row
  says, but must log the change in `DECISIONS.md`.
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
- **Wrong-way baseline.** After P1, `cadence.architecture.check` fails on any wrong-way edge that
  isn't in the baseline file. Each baseline entry names its owning node.
  - A node must delete every entry it owns, and may not add one.
  - Stale entries (edges that no longer exist) also fail the check, so the baseline only shrinks.
  - Z1 deletes the baseline when it is empty.
- **◆ Review gate (P1, L1, EV, SP, B0).** The node writes its design as
  `planes/nodes/<ID>-design.md` and stops. The orchestrator approves it, or sends it back, before
  the node implements it or any dependent starts.
- **Milestones.**
  - **MS1** follows the foundations. The full local gate runs, then CI is dispatched on the pushed
    integration branch, with the user's OK before the first push.
  - **MS2** follows Z1, with the same steps plus the browser e2e.
  - Failures go to BUGS.md; a BF-n node is scheduled when a fix is worthwhile.
- **Done.** After MS2, X1 deletes `planes/`. The landing decision is the user's.

Size: **S** less than half a session · **M** about one session · **L** a long session.

## Graph

```mermaid
flowchart TD
  subgraph P0[Tooling]
    P1{{P1 prefix checker + baseline ◆}}; P2[P2 move tool]
  end
  subgraph P1x[Foundations]
    PF1[[PF1 platform infra ■]]; PF2[[PF2 tenancy + identity ■]]; RN[[RN Runtime → Data ■]]
    EV{{EV event store ◆}}; L1{{L1 library design ◆}}; L2[L2 library extraction]
    MS1([MS1 milestone])
  end
  subgraph P2x[Single-layer moves]
    D1[D1 data: telemetry family]; D2[D2 data: ingress family]
    M1[M1 mgmt: catalog family]; M2[M2 mgmt: setup family]; R1[R1 reads merge]
    SP{{SP exact runtime spec ◆}}
  end
  subgraph P3x[Feature splits]
    C1[C1 commanding]; C2[C2 contacts]; C3[C3 contact planning]; C4[C4 ground networks]
    C5[C5 activations + plane facades]; C7[C7 data sources]
  end
  subgraph P4x[Dashboards]
    B0{{B0 dashboards design ◆}}; B1[B1 definitions → mgmt]; B2[B2 engine → data]; B3[B3 frames → reads]
  end
  subgraph P5x[Finish]
    Z1[[Z1 strict checker ■]]; Z2[Z2 docs]; MS2([MS2 milestone]); X1[X1 remove planes/]
  end
  P1 --> PF1; P2 --> PF1; PF1 --> PF2; PF2 --> RN
  PF1 --> EV; P1 --> L1; L1 --> L2; PF1 --> L2
  RN --> MS1; EV --> MS1; L2 --> MS1
  MS1 --> D1 & D2 & M1 & M2 & R1
  D1 & D2 & M1 & M2 --> SP
  D1 & D2 & M1 & M2 & R1 --> C1 & C2 & C3 & C4 & C5 & C7
  SP --> C2
  R1 --> B0; L2 --> B0; B0 --> B1 & B2; B1 & B2 --> B3
  C1 & C2 & C3 & C4 & C5 & C7 & B3 & SP --> Z1
  Z1 --> Z2 --> MS2 --> X1
```

The gate nodes are deliberately not on the critical path for unrelated work. L1 runs in parallel
with the PF barriers. B0 can start as soon as R1 and L2 land, while the C nodes run.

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

**L1 ◆ Library design** · M · deps: P1
- Decide the packages for the 96 rows marked L2. The working proposal:
  - `cadence_semantics`: semantic runtime evaluation plus capability definitions;
  - `cadence_flight_types`: data-source, dispatch, ground-network and catalog value types.
- Decide each file's package; list every reference from those files into `apps/` (ids, JSON
  boundary, …) with its fix; and say how packages get their test suites. Package names are part
  of the review.

**L2 Library extraction** · L · deps: L1, PF1
- Create the packages, move the files, cut their `apps/` references, and add them to every
  dependent project's `deps`, `workspace.check`, CI's package list and the gate's package loop.
- May be split into L2a, L2b, … at the L1 review.

**MS1 milestone** · deps: RN, EV, L2. The full local gate, then CI on the pushed integration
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

**SP ◆ Exact runtime spec** · L · deps: D1, D2, M1, M2
- Design, then implement, how data stops reading management configuration (capabilities, comms,
  catalog, data sources): control builds a spec carrying exactly what data needs, with
  `Data.*.Contracts` types.
- This is ADR-015 target "Phase 3", and the design is reviewed before implementation.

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
- **C2 Contacts** · L · also deps: SP
  - Profiles, paths, templates and bindings → management.
  - Reservations, scheduling and provider clients → control.
  - Downlink records and diagnostics → data.
  - Delete `Management.Contacts` (16 delegates) and the delegates in `Control.Contacts`.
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
  - Definitions → management; health and watermarks → Reads; value types → library (if L2 didn't
    already).
  - Delete `Management.DataSources` (39 delegates). The two "host adapter" files
    (`writes.ex`, `platform_bindings.ex`) get an owning layer.

### Dashboards

**B0 ◆ Dashboards design** · M · deps: R1, L2
- Today `dashboards/` plus `reads/dashboards` is 218 files with about 360 cross-layer edges under
  the target mapping.
- Design the three-way split:
  - definitions, documents, library, playlists, presets, preferences, sharing and lifecycle →
    `Management.Dashboards`;
  - the telemetry query engine (`sources/`, source registry, engine, frame materializer) →
    `Data.Dashboards` or a better name;
  - frame assembly, the resolver and the runtime cache → `Reads.Dashboards`.
- Name the contracts between them. The MAP rows marked `dashboards:*` are only a filename guess.

**B1 Definitions → management** · M · deps: B0
**B2 Engine → data** · L · deps: B0
**B3 Frames → reads** · M · deps: B1, B2

### Finish

**Z1 ■ Strict checker** · M · deps: all C, B3, SP
- Delete the MAP fallback, the old context ledger and the empty baseline.
- Assert zero unclassified modules and zero wrong-way edges.
- Delete any `plane_boundary.ex` lists left over.

**Z2 Docs** · M · deps: Z1
- Developer architecture guide, context dependency policy, the plane target doc (rewrite it to
  ADR-025, or mark it superseded), the CLAUDE.md architecture reference, how-tos naming moved
  modules.
- ADR-025 → Accepted.

**MS2 milestone** · deps: Z2. The full local gate, CI on the pushed integration branch, and the
browser e2e.

**X1 Remove `planes/`** · S · deps: MS2.
