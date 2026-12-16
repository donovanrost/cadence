# Product areas: work DAG

Goal: the end state of [ADR-026](../docs/decisions/026-product-areas.md). Every module lives in a
product area's app as `Cadence.<Area>.<Feature>`, with Management, Control, Data and Reads as roles
inside areas. Each area has one Postgres schema and one migration baseline. Mix enforces the
direction between areas, and the checker (or Boundary) enforces sealing and roles.

Inputs:
- [AGENT_GUIDE.md](AGENT_GUIDE.md): how a node agent works.
- `research/`: the investigation behind ADR-026 (runtime, contacts, activation, reads), plus the
  provisional feature → area assignment.

Each node is run by one Sonnet agent. The orchestrator (an Opus session) schedules nodes, sets up
worktrees, merges, reviews the ◆ designs and runs the milestones.

## Status

| # | Node | Deps | State |
|---|---|---|---|
| 01 | AM1 area map + checker | — | merged |
| 02 | BS ◆ Boundary spike | AM1 | merged |
| 03 | S1 ◆ activation participants (S1a: framework + commanding) | AM1 | merged |
| 03b | S1b participants: contacts + ground network | S1 | merged |
| 03c | S1c participants: telemetry | S1 | merged |
| 04 | S2 ◆ contacts ↔ planning + commanding contract | AM1 | merged |
| 05 | S3 ◆ runtime plug-ins (S3a: manifest, gateway, contacts fold) | AM1 | merged |
| 05b | S3b runtime: Sample/Profiler moves, output sinks, composition | S3 | merged |
| 05c | S3c runtime: semantic-runtime re-home, seeds, generation hook | S3b | merged |
| 06 | S4 ◆ attention (S4a: contract, sources, actors) | AM1 | merged |
| 06b | S4b attention queue kinds + ActionQueue + console `actions` | S4 | merged |
| 07 | S5a observable kinds + OperationalState | AM1 | merged |
| 08 | S5b audit and event-log projections | S5a | merged |
| 09 | S6 fleet directory | AM1 | merged |
| 10 | S7a Platform flight features home | S1 | merged |
| 11 | S7b settings sections + Applications split | S1c, S7a | merged |
| 12 | MS1 milestone | BS, S1–S7b, S4b | merged |
| 13 | X0 ◆ extraction design (+ X0i: map targets, checker transition) | MS1 | merged |
| 14 | X1 tooling, test infrastructure, Platform homecoming | X0 | merged |
| 15 | W1 Control wiring split per area (in place) | X1 | merged |
| 16 | D1 ◆ `packages/cadence_contributions` | X1 | merged |
| 17 | T1 telemetry freshness, ProtocolAnomalies names | X1 | merged |
| 18 | F1a ◆ Models independent of Fleet | W1, D1, T1 | merged |
| 19 | G1a Data connections inbound fixes | W1, D1, T1 | merged |
| 20 | G1b Ground network → Contacts listeners | W1, D1, T1 | merged |
| 21 | F1b ◆ Fleet outbound fixes | F1a | merged |
| 22 | C1 ◆ Control.Contacts four-way split in place (C1a: Control) | G1b | merged |
| 22b | C1b pass contributions: Reads and web | C1 | merged |
| 23 | E1 ■ Mission runtime app | F1b, C1b, G1a | merged |
| 24 | E2 ■ Attention app | E1 | merged |
| 25 | E3 ■ Models app | E2 | merged |
| 26 | E4a ■ Fleet app (Management.*) | E3 | merged |
| 27 | E4b ■ Fleet app (Control.*, Reads.*) | E4a | merged |
| 28 | E5 ■ Data connections app | E4b | merged |
| 29 | E6a ■ Ground network app (Management.*) | E5 | merged |
| 30 | E6b ■ Ground network app (Control.*, Reads.*) | E6a | merged |
| 31 | E7 ■ Contacts app | E6b | merged |
| 32 | E8 ■ Contact planning app | E7 | merged |
| 33 | E9 ■ Telemetry & monitoring app | E8 | merged |
| 34 | E10 ■ Commanding app | E9 | merged |
| 35 | E11a ■ Workspace app (dashboards) | E10 | merged |
| 36 | E11b ■ Workspace app (rest) | E11a | merged |
| 37 | E12 ■ dissolve the plane apps | E11b | merged |
| 38 | DB ■ per-area schemas + baselines | E12 | merged |
| 39 | AZ enforcement final | DB | merged |
| 40 | WB web by area | E12 | merged |
| 41 | CI per-area suites + CI | DB | merged |
| 42 | DOC docs | AZ, WB, CI | merged |
| 43 | MS2 milestone | DOC | running |
| 44 | X2 remove areas/ + land | MS2 | todo |

States: `todo`, `running`, `design` (waiting for review), `merged`, `blocked`.

## Orchestration protocol

- **Branches.**
  - The integration branch `areas/integration` was cut from local `develop` 640fb087c and starts with
    the ADR-026 commit. It has no upstream and is never pushed.
  - Node branches are `areas/<ID>`, in `~/.herdr/worktrees/cadence/areas-<id>`
    (`areas/scripts/new-node.sh <ID> [--frontend]`). A node is cut from the integration branch once
    every dependency has merged.
- **Concurrency.** At most **3 nodes at once**, because the laptop is shared. A ■ node runs **alone**:
  in-flight nodes drain first.
- **Merge.** `areas/scripts/finish-node.sh <ID>` makes a `--no-ff` merge titled
  `Merge node <ID>: <summary>`, then removes the worktree and branch. After each code merge, the
  orchestrator runs `scripts/gate backend` (or `all` when the console changed) on the integration
  branch.
  - Rename conflicts get the node's manifest replayed (`areas/scripts/merge/merge_assist.sh`).
  - Conflicts are resolved by hunk, never by taking a whole file.
  - The area map merges line by line: keep both sides' changes.
- **◆ Review.** The node writes `areas/nodes/<ID>-design.md` and stops. The orchestrator approves it,
  or sends it back, before the node implements it.
- **Milestones.**
  - **MS1** follows the seams; **MS2** follows the docs.
  - At each, the orchestrator runs `scripts/gate all` with `GATE_ALL_TESTS=1`, plus every project's
    full suite (each app, each package, and the root), on the integration branch.
  - Failures go to `BUGS.md`, and a BF-n node is scheduled when a fix is worthwhile.
  - No CI and no push: the user lands the result into local `develop` after X2 (12-15: "merge into
    develop when the whole DAG is done").
- **Migration home (since X1).** New migrations go in
  `apps/cadence_platform/priv/repo/<layer>/migrations/` until the DB node.
- **Migration versions.** A node that adds a migration uses `2026121700NN` plus a two-digit counter,
  where NN is the node's number in the status table.

Size: **S** less than half a session · **M** about one session · **L** a long session.

```mermaid
flowchart TD
  AM1 --> BS & S1 & S2 & S3 & S4 & S5a & S6
  S1 --> S1b & S1c & S7a
  S3 --> S3b --> S3c
  S4 --> S4b
  S5a --> S5b
  S7a & S1c --> S7b
  BS & S1b & S1c & S2 & S3c & S4b & S5b & S6 & S7b --> MS1([MS1])
  MS1 --> X0 --> X1 --> W1 & D1 & T1
  W1 & D1 & T1 --> F1a & G1a & G1b
  F1a --> F1b
  G1b --> C1 --> C1b
  F1b & C1b & G1a --> E1 --> E2 --> E3 --> E4a --> E4b --> E5 --> E6a --> E6b --> E7 --> E8 --> E9 --> E10 --> E11a --> E11b --> E12
  E12 --> DB --> AZ & CI
  E12 --> WB
  AZ & WB & CI --> DOC --> MS2([MS2]) --> X2
```

## Phase 0

### 01 AM1 Area map and checker · L · deps: none

The burn-down instrument for the whole DAG. Read ADR-026 §1–3 and §8, `research/assignment.tsv` and
`research/analysis/`.

**1. The area map.**
- A checked-in Elixir data file, read by the checker. Suggested home:
  `apps/cadence_platform/priv/architecture/area_map.exs`; choose and log.
- It lists every feature `Cadence.<Layer>.<Feature>` in the five layer apps and gives each
  `{area, role}`.
- **Areas** are exactly ADR-026 §1: `platform`, `mission_runtime`, `models`, `fleet`,
  `data_connections`, `ground_network`, `contacts`, `contact_planning`, `commanding`, `telemetry`,
  `attention`, `workspace`.
- **Roles** are `authoring` (Management today), `orchestration` (Control), `runtime` (Data), `read`
  (Reads screen queries and projections) and `platform`.
- Seed it from `research/assignment.tsv`, which is **provisional**: Louvain clusters with three
  corrections. Correct it by reading each feature against ADR-026 §1:
  - the substrate (`Data.Runtime`, `Protocol`, `ProviderAdapters`, `Ingress*`, `ProcessNamespace`,
    `MissionGenerations`, `Capabilities`, `Dispatch`…) is `mission_runtime`, not telemetry;
  - `Catalog`, `MissionModels`, `ModelPromotion` and the `catalog_*` reads are `models`;
  - `Control.Contacts` is `contacts`, not ground network;
  - the attention sources are `attention` until S4 re-homes them;
  - the Reads dashboard engine and `Management.Dashboards` are `workspace`;
  - every Platform feature is `platform`. The flight ones get a `# planned:` comment naming their
    target area (S7a moves them).
  - A Reads screen query takes the area whose tables or features it reads.
- **List every judgement call** in the report.

**2. The checker** (`Cadence.Platform.Architecture`, `mix cadence.architecture.check`) gains an
**areas** section:
- **Unmapped features. Blocking:** every feature must be in the map, and every map entry must still
  exist.
- **Cross-area edges** against this allowed matrix, from ADR-026 §2. Informational, as a count plus a
  sorted list.

  | Area | May depend on |
  |---|---|
  | `platform` | — |
  | `mission_runtime`, `attention`, `models`, `data_connections` | `platform` |
  | `fleet` | `platform`, `models`, `mission_runtime` |
  | `ground_network` | `platform`, `models`, `fleet`, `mission_runtime` |
  | `contacts` | `platform`, `fleet`, `ground_network`, `mission_runtime` |
  | `contact_planning` | `platform`, `fleet`, `ground_network`, `contacts` |
  | `commanding` | `platform`, `models`, `fleet`, `ground_network`, `contacts`, `mission_runtime` |
  | `telemetry` | `platform`, `models`, `fleet`, `data_connections`, `mission_runtime` |
  | `workspace` | every area |

  Every area except `platform` may also depend on `attention`'s top module and `Contracts` (to
  implement its source behaviour), and on `mission_runtime`'s, for runtime plug-ins.
- **Role edges inside an area.** Informational:
  - `authoring` must not reference `runtime`;
  - `runtime` may reference only `mission_runtime`, `platform`, packages and other features'
    `Contracts`;
  - `read` must not be referenced by a non-`read` feature.
- **Area cycles:** strongly connected components of the area graph. Informational.
- Use the same compiled graph the surface rule uses (compiler manifest references, which include
  struct and compile-time references), not a new extraction.
- **Messages:** stable, sorted, one line per edge, naming the rule, both features and a fix hint.
- `--areas-strict` makes the informational counts blocking (AZ turns it on). The summary line gains
  `areas: N cross-area, N role, N cycles` after the existing counts.
- Unit tests for each rule.

**3. The report** records the initial counts, including the top 20 cross-area edges by weight. These
counts are the burn-down every seam is measured against.

### 02 BS ◆ Boundary spike · M · deps: AM1

ADR-026 §8, "The Boundary spike". A design node whose deliverable is the evaluation itself. Approval
means the decision, not an implementation.
1. On the node branch, add `{:boundary, ...}` (a current version) to the projects that need it.
   Declare boundaries for the Fleet and Contacts features in today's layout, with their `deps` and
   `exports` (top module plus `Contracts`) from the area map.
2. Compare Boundary's warnings with the checker's surface and area findings for those features on the
   same tree, and explain every difference.
3. Measure `mix compile --force` and an incremental compile with and without the tracer, in the apps
   involved. Report the numbers.
4. Check:
   - references **across umbrella apps** (Boundary's handling of deps between apps);
   - whether sub-boundaries can express ADR-026 roles;
   - how it treats `Contracts` structs, protocols and behaviours.
5. Write `areas/nodes/BS-design.md` with a recommendation (adopt for direction and sealing, or keep
   the checker) and the evidence.

The branch that merges carries only the design or report, plus a DECISIONS entry. Keep the spike code
on a branch `areas/BS-spike`, which is not merged.

## Phase 1: seams (ADR-026 §6)

Every seam preserves behaviour, keeps today's layout (ADR-025's plane rules stay blocking), updates
the area map for anything it moves, and reports its area-finding burn-down.

### 03 S1 ◆ Activation participants · L · deps: AM1

`research/activation.md` §2–3, and ADR-026 S1.
- Fleet defines an `ActivationParticipant` behaviour. Under today's layout it belongs where Control's
  `Configuration` can call it and the participating features can implement it; the design says where.
  Areas register implementations through a composition list, wired in `Cadence.RootComposition` or
  `config/`.
- Callbacks: `config_kinds/0` (with phases), `assess/3`, `on_apply/4`, `after_activation/3`,
  `uses/3`.
- Move the about 1,370 foreign lines out of `Control.Configuration` into each area's participant:
  - **commanding:** request activity, cancellation, the timeline settle;
  - **contacts and ground network:** the scheduler kick, `ConfigUsers` station, transport and
    reservation checks, `SpacecraftTraffic`, `ScidSharing`;
  - **telemetry:** the limit-definition kind, the monitoring policy kind and generation, the decom
    hook, the packet-input resync;
  - **mission runtime:** the generation apply.
- The `runtime_impact` vocabulary becomes open (it can no longer be `:contacts`-only), and phases
  replace ordering by list position.
- **Identical behaviour:** the same holds and refusals, the same work in the same transaction, and
  the same facts in the same order.
- The design may propose splitting the node (for example S1a framework plus commanding, S1b contacts
  and ground network, S1c telemetry); the orchestrator then adds nodes.
- AM1 filed `Management.AuthoredHead` and `AuthoredLayer` (the authored monitoring layer of limits
  and alarm rules) under `models`. Decide whether they are Telemetry's authoring role, since the
  monitoring kinds move to Telemetry. Update the map either way.
- Tests: every `Control.Configuration`, `Management.Configuration`, activation, model promotion,
  commanding cancellation, limit-kind and monitoring test file (list them in the design).

### 04 S2 ◆ Contacts ↔ contact planning, and the commanding contract · L · deps: AM1

`research/contacts.md` §3–5, and ADR-026 S2.
1. Move the five plan-execution functions from `Control.Contacts` into `Control.ContactPlanning`, and
   repoint `reads/plan_coverage_attention.ex`, `booking_resolution_controller` and the tests.
2. Add the booking-outcome callback: Contacts defines it, Contact planning implements it, and it is
   registered at composition. It runs in the same transaction as today (ADR-026 decision 4).
3. Split booking resolution: the item resolve goes to Planning, and conflict detection stays in
   Contacts.
4. Move `OpportunityCapability` to the booking side.
5. Move `ProviderScheduling` and `ProviderClients` (with its registry) out of `Control.Contacts` into
   Ground network's `Control.Providers`.
6. Add `Contacts.command_window/4` and the batched `Contacts.release_candidates/3`. Move
   `Commanding.CommandWindow` into Contacts. Commanding stops reading `ProviderReservations` and
   `UplinkLegs` internals.
7. Make release target selection use the batch, removing the per-contact lookups. That is the one
   behaviour change: fewer queries, the same results. Prove it with a test that pins the query count
   or the result set.

The `Control.Contacts` four-way split is **not** in this node; E7 does it while extracting.

### 05 S3 ◆ Runtime plug-ins · L · deps: AM1

`research/runtime.md` §1–4, and ADR-026 S3.
- The capability registry (`Data.Capabilities.Registry`, today a hard-coded map) is supplied by the
  composition, like `ExtensionPorts`, so the engine names no family.
- An output-sink behaviour: partition results reach telemetry storage, semantic observations and
  alarm episodes through registered sinks. The engine stops calling `Data.Telemetry`, `Semantics`
  observations and `Alarms` directly.
  - **Transaction semantics stay identical:** alarm episodes open in the same transaction as the
    observation. The design must show how.
- `UplinkGateway` (COP-1) moves out of the capability tree to Commanding's runtime role
  (`Data.Commanding`, in today's layout), registered as a family.
- `Data.Contacts` folds into `Data.Runtime` as its contact API, and the Contacts ↔ Runtime mutual
  dependency goes.
- The design may split the node (S3a registry, gateway and contacts; S3b output sink).
- Tests: every runtime, persistence, semantics observation, alarm episode, uplink gateway, transport
  and contact-coordinator test file.

### 06 S4 ◆ Attention · L · frontend · deps: AM1

ADR-026 §5, `research/reads.md` §2. Attention becomes the generic issue contract.
- **The contract:**
  - `Source` behaviour: `source/0`, `issues/2` (grouped by cause), `counts/2`, `resolved_since/3`;
  - action handling: acknowledge, resolve, retry;
  - an `Issue` struct with `priority` (P1–P3), `cause_key`, `due_at`, `since`, `supersedes` and
    `actions`.
- **The generic merge:** drop superseded items, then sort by priority, `due_at`, `since`.
- **One mechanism replaces three:**
  - the `Reads.Attention` sources and `@sources` list;
  - the `ActionQueue.*Items` modules (alarms, contacts, change sets, failed commands, stale
    spacecraft, setup gaps). The U11 ranking becomes per-source priority assignment;
  - `CadenceWeb.Console.AttentionActions`, the dispatch table.
- **The layout tension the design must settle:** Reads has no authority, so in today's layout an
  action must execute in the owning plane feature. The contract therefore lives where both Reads
  (read side) and planes (act side) can implement it. Platform is a candidate, because the merge is
  generic and has no flight logic; E2 later extracts it to the Attention app.
- Sources register at composition; Attention names no source.
- The console's Now screen and attention API may change shape. Update the console decoders and screens
  in this node, then run `scripts/gate all`. Every item keeps Name + SCID, words, accessibility and
  live updates.
- Measure the attention load's query count before and after, and report it.
- Tests: every attention, action queue and attention-action test, the web API tests, and the console
  tests for `features/now`.

### 07 S5a Observable kinds and OperationalState · M · deps: AM1

`research/reads.md` §1 and §3.
- Delete `Reads.OperationalState`, the delegate facade over 8 features, and point its callers at the
  real modules.
- Add an observable-kind registry below the `operational_observables` logical source. Each kind
  (contact phase, antenna pointing, link RF, connection, transport bitrate, ingress latency, runtime
  activity, command queue depth…) is registered by its area's module, and the source names none.
- Dashboard output stays identical. Run every dashboards engine and observable test.

### 08 S5b Audit and event-log projections · M · deps: S5a

`research/reads.md` §4.
- Rebuild `Reads.OrganizationAudit` on a projection: areas publish audit facts, and the Workspace
  projection (`FactConsumers.Domain` style) writes its own table. The screen is then one statement
  instead of a merge of 8 sources per request.
- Check `EventLog` and `MissionTimeline` for reads of other areas' tables, and convert what is
  needed, so that Workspace reads only its own tables, Fleet directory views and Platform.
- Projections backfill on first start, or through a migration (range 08).
- Results stay identical. Run every audit, event-log, timeline and fact-consumer test.

### 09 S6 Fleet directory · M · deps: AM1

ADR-026 §4, `research/activation.md` §4.
- `Contracts.SpacecraftRef` and `Contracts.SourceEndpointRef`, plus top-module functions on the
  owning Management features: list and fetch by mission, by ids and by SCID, batched.
- Postgres views `fleet_spacecraft_directory` and `fleet_source_endpoint_directory` in today's
  `management` schema, with a migration in range 09. DB moves them to the fleet schema.
- Switch plane callers that read Management.Spacecraft or SourceEndpoints only for identity to the
  directory (Comms, Control.Contacts, PassPrediction, Commanding…). Leave Reads screen queries as they
  are, because each extraction node switches its own.
- The checker gains the knowledge that these views are the sanctioned cross-area read; full
  enforcement comes in DB.

### 10 S7a Platform flight features home · M · deps: S1

`research/activation.md` §5.
- Move `PassPredictionJobs` and `EphemerisUploadJobs` to Ground network, `PassReviewSettings` to
  Contacts, `ConfigurationSettings` to Fleet, and `PointCatalog` to Telemetry, all in today's layout.
- Where a move would create an upstream → downstream area edge (for example Fleet staging
  pass-prediction jobs when a spacecraft changes), use the S1 participant `after_activation` or a
  published fact. Never a direct call.

### 11 S7b Settings sections and the Applications split · M · deps: S1, S7a

- Each area registers its settings sections through `SettingsSectionDefinition`.
  `Management.Settings` stops hardwiring `PassReviewSection`, `ConsoleSettings` and `ActivationPolicy`.
- Split `Management.Applications`:
  - the framework (`Registry`, `ApplicationInstallations`, the definition contracts,
    `MissionBindingContribution`) stays as Fleet's;
  - `packet_bindings`, `telemetry_decom` and `apid_selection` become a Telemetry authoring feature.

### 12 MS1 milestone · orchestrator

- `GATE_ALL_TESTS=1 scripts/gate all`, plus every project's full suite on the integration branch.
- The checker's area findings are recorded. The target is 0 cross-area and 0 cycles, except edges
  that exist only because of the plane layout (Reads screen queries, which the extraction nodes move).
  List what remains.

## Phases 2 and 3: extraction (ADR-026 §7)

**X0's design (`nodes/X0-design.md`, approved, DEC-X0-1..10) supersedes the E-node text below where
they differ.** The changes:
- the pre-extraction nodes X1, W1, D1, T1, F1a, G1a, G1b, F1b and C1 (section 9 of the design);
- E4, E6 and E11 split into halves; Telemetry (E9) before Commanding (E10);
- the per-node checklist in §10.2 and the specifics in §10.3;
- the names in §3 and `X0-targets.tsv`.

Every pre-node and E node reads the design sections for its row.

**Audit sources (since E5, DEC-ORCH-25).** Each E node also moves its area's organization-audit
sources (`Reads.OrganizationAudit.*` modules registered in `:organization_audit_sources`) into the
area, as `<Area>.AuditSources.*`, keeping the registration. E5 did this; E1–E4 did not. E11 moves
any still left in Reads (Fleet's, Models', Mission runtime's) to their areas, because Workspace
may not read other areas' tables.


Each extraction moves an area's modules **and** files in one step: from `Cadence.<Layer>.<Feature>`
in the plane apps to `Cadence.<Area>.<Feature>` in a new app `apps/cadence_<area>`. Every file moves
once.

### 13 X0 ◆ Extraction design and checker transition · L · deps: MS1

Like ADR-025's S0. The design settles everything an E node would otherwise improvise:
- **The final name of every feature**, `Cadence.<Area>.<Feature>`. This includes the areas where two
  layers share a feature name (Commanding, Contacts, Telemetry, Configuration…), the Contacts
  four-way split (Bookings, Schedule, Execution, Settlement), and the Reads screen queries (`Queries.*`
  or per-feature, one convention). It is written into the area map as a `target:` per feature.
- **Homes for the mission-runtime plumbing in Control:** `Missions`, `ScidRoutes`,
  `DeliveryListeners`, `Supervisor`, `Composition`, `ProcessNamespace`, `RuntimeFactConsumer`,
  `PassResultsCloseOut`.
- **The app layout:**
  - app names, and the `mix.exs` deps per app from the direction matrix;
  - each app's config namespace (`config :cadence_<area>`, `layer.exs`) and supervision tree;
  - `Cadence.RootComposition` registrations: capability families, sinks, activation participants,
    attention sources, observable kinds, settings sections, booking-outcome callbacks;
  - test DB names (`cadence_test_<app>_<p>`) and test support.
- **The per-layer wiring modules** (`Control/Data/Reads.Application`, `.Supervisor`, `.Composition`;
  AM1 filed them under mission_runtime and workspace). They start every area's processes, so their
  lists split per area app, with the root composing the apps.
- **The Ground network → Contacts edges S2 left** (`Providers` → `Contacts.ProviderGrants`,
  `ProviderEvents` and `MissionProviders` → Contacts; see `nodes/S2.md`): re-home or invert them before
  E6.
- **`Control.SpacecraftConfiguration` → `TelemetryDecom`** (S7b): make the decom binding-set
  contribution at review a telemetry participant step before E4.
- **Dashboard contribution contracts** (S5a): the observable `Kind` behaviour and the frame, request,
  result and warning types (and the `Management.Dashboards.Contracts` the kinds use) move to a library
  package or Platform, so area-owned kinds don't depend on Workspace (13 edges).
  `RuntimeActivity`'s verifier-outcome column becomes a commanding contribution.
- **Workspace reads of other areas left after S5b** (see `nodes/S5b.md`): the timeline and event log
  merging `ConfigRevisionEvents` (Fleet) and `OffPlanBookingEvents` (Contacts) at request time; the
  plane filter reading `Management.Spacecraft` metadata (the directory view needs `plane`); the
  `contact_scid_mismatch` titles reading `GroundStations.station_ref_index`. The audit sources are
  registered per area and move with their areas.
- **Extraction order:** confirm or reorder E1–E12, with each E node's exact module list.
- **The checker transition:** classification moves from module prefix to the area map, while the
  plane apps still hold some modules. Covered: schema-prefix rules while tables stay in layer schemas
  until DB, and when area rules become blocking.
- **Boundary:** not adopted (DEC-BS-1).

After approval, implement the checker transition and the `target:` names in the map. No module
moves yet.

### 14–25 E1–E12 ■ extraction nodes · L each (E2, E3, E5, E8 · M)

Each node, for its area (module lists from X0):
- Create `apps/cadence_<area>`, with its mix project, config, `layer.exs`, test helper, test DB and
  supervision. Remove its modules from the plane apps.
- Move lib modules **and** their tests with the move tool, from the X0 manifest. That includes the
  area's Reads screen queries, which switch identity joins to the Fleet directory views.
- Update every caller (other apps, web, root, config, dev, scripts, `.github`).
- Update the area map. The checker stays at zero blocking, and the area's own area findings reach 0.
- Run the gate, plus the full suite of the new app and of every app that shrank, plus web's API tests
  for the area's controllers.

| Node | Area | Notes |
|---|---|---|
| E1 | Mission runtime | The substrate out of `cadence_data`, as `cadence_runtime` (`Cadence.Runtime.*` or `Cadence.MissionRuntime.*`, per X0). |
| E2 | Attention | The contract and merge only; sources move with their areas. |
| E3 | Models | |
| E4 | Fleet | Includes the change-set engine, activation and the directory views. |
| E5 | Data connections | |
| E6 | Ground network | |
| E7 | Contacts | Includes the four-way split of `Control.Contacts` into Bookings, Schedule, Execution and Settlement, each with a sealed top module. |
| E8 | Contact planning | |
| E9 | Commanding | |
| E10 | Telemetry & monitoring | |
| E11 | Workspace | Remaining Reads (the dashboards engine, event log, timeline, audit, search) plus `Management.Dashboards`. |
| E12 | — | Tests that need several areas' test support (the `planes:home`-pinned runtime-case tests, DEC-E9-5) move to the root app's integration tests (`apps/cadence/test/cadence/root/integration/`), not Workspace. `Mix.Tasks.Cadence.Profile` goes to Mission runtime (or root, if it needs telemetry). Then it dissolves the plane apps: `cadence_management`, `cadence_control`, `cadence_data` and `cadence_reads` must be empty; remove them and their config. |

### 26 DB ■ Per-area schemas and baselines · L · deps: E12

As ADR-025's DB node, using `scripts/db/`:
- tables move to their area's schema, and `@schema_prefix` follows;
- the Fleet directory views move to `fleet`;
- one baseline per area, with `schema_map.tsv`, `generate_baselines.sh` and `verify_baselines.sh`
  updated;
- the checker's schema-prefix rule becomes per-area, and the cross-schema read rule (only the
  directory views) is enforced;
- drop and recreate the local test databases.

### 27 AZ Enforcement final · M · deps: DB, BS

- BS decided to keep the checker (DEC-BS-1, accepted). Turn `--areas-strict` on in the gate, so
  cross-area edges, role edges and area cycles are blocking at 0.
- Extend the surface rule across areas: another area may reference only a feature's top module and
  `Contracts`.
- Report same-area sibling-internal references as an informational count; not blocking.
- Tighten DEC-E1-3's transition exemptions:
  - the runtime-role exemption to the plug-in pattern only (`Cadence.<Area>.<Feature>.Runtime.*`);
  - read-role "any table" to the area's own tables plus the directory views.
- Update the runtime plug-in exemption to `Cadence.<Area>.Runtime.*` (DEC-ORCH-3).
- Remove the checker's plane vocabulary (`Layer` planes, `:wiring`/`:dissolve` in `AreaMap`), which no
  module matches since E12.
- Inside one area, a statement may join several of the area's features' tables in any role
  (ADR-026 §7). Relax the raw-SQL and `read_referenced` rules accordingly, then delete the in-area
  ports that exist only because of them (DEC-E6b-2: `ephemeris_pairs`,
  `provider_delivery_generations`; check other areas for the same pattern).

### 40 WB Web by area · M · deps: E12

Group `cadence_web` controllers and channel handlers by area (`CadenceWeb.Console.<Area>.*`). The
routes are unchanged.

### 29 CI Per-area suites and CI · M · deps: DB

- `mix test.<area>` aliases.
- The CI workflow's suite matrix per area app.
- `scripts/ci/run_scale_tests.py` selection over the new apps.
- `scripts/architecture/check_test_homes.exs` updated for the apps.
- Every area app in the dev reloadable-apps list and in `dev/chaos`'s Dockerfile (E1–E3 apps were
  missed there; see `nodes/E4a.md`).

### 42 DOC Docs · M · deps: AZ, WB, CI

- `CLAUDE.md` architecture quick reference.
- `docs/developer-architecture-guide.md` and `docs/architecture/context-dependency-policy.md`.
- ADR-026 status "Accepted", with an "As built" section; ADR-025 status "amended by ADR-026".
- One `README.md` per area app: what it owns, its contracts, what it registers.
- Fix the roughly 100 stale lib doc and comment lines citing `Control.*`/`Management.*`/`Reads.*`
  names, and the architecture guide's §1.2 and "where to look" (E12 report). Keep the two
  deliberate identities (the `Activations.ExecutionLock` lock key, the `Control.Contacts`
  fact-producer label).
- Leave a `docs/TEAM.md` area-owner table empty for the user to fill.

### 31 MS2 milestone · orchestrator

As MS1, plus `dev/stack reset` and the REST seeds if Docker is up.

### 32 X2 Remove areas/ and land · S · deps: MS2

- Move `DECISIONS.md` to `docs/architecture/area-split-decisions.md`. Keep only the tools worth
  keeping, under `scripts/`.
- Delete `areas/`.
- The orchestrator merges `areas/integration` into local `develop`, without pushing.
