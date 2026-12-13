# Z1 ◆ Strict checker and sealing plan: design

Status: DESIGN (waiting for the orchestrator). Nothing but this file and
`planes/scripts/Z1/unsealed.exs` is committed.

Inputs read: AGENT_GUIDE, ADR-025 (sections 3 to 5), DAG (Z1, T1, Z2), DECISIONS (ORCH-5.x, 9, 13, 14,
16; C1-5, C2-2/3/5, C3-4, C5-3/4/5; SP-4), the P1 design and node reports, and the checker under
`apps/cadence/lib/cadence/platform/architecture/`.

## 1. Summary of decisions

1. **Reads gets no exemption for internal function calls.** It keeps its schema exception only
   (ADR-025 section 4/5). A Reads call into a plane's internal function is a surface edge. Reads is
   also not a *sink* of the surface rule (its modules are the screen queries the console calls), so
   `Reads.Dashboards` stays "unsealed" by rule, not by list (section 4).
2. **Four shapes decide every edge**, in this order: value type to `Contracts`, a use case other
   layers drive to the top module, a screen query to Reads, a feature that straddles two authorities
   to a re-home or merge (section 3). A top module over about 30 forwards is a sign the feature is two
   features, not a reason to forward more.
3. **The unsealed list is inverted.** `planes/sealed_features.txt` (47 lines, grows) becomes
   `planes/unsealed_features.txt` (shrinks). Every feature is sealed unless listed; a node deletes its
   lines; a listed feature with no surface edge is a failure ("delete the line"). Seal nodes then never
   conflict on one file's tail, and the end state is an empty file that is deleted.
4. **Platform is sealed too** (716 edges that the current gate does not count). Most of it is five
   infrastructure helpers and `Scope`/`Policy`; it is a mechanical node.
5. **Tenancy:** `Scope` becomes `Platform.Auth.Contracts.Scope`; `Policy` becomes the one-module feature
   `Platform.Policy`; `ActorRef` goes to `Accounts.Contracts`. `User`, `Organization` and `Mission`
   have 3, 2 and 5 outside edges: top-module forwards, no Contracts.
6. **Attention sources are Reads.** The behaviour (`source/0`, `items/2`, `resolved_since/3`,
   `counts/2`) stays where it is, in `Reads.Attention`. The five sources still in control move to Reads
   (read half only) or are split; no shared behaviour in Platform (section 3.4).
7. **Strict checker (Z1a)** deletes the MAP fallback, `LegacyContext`, `LegacyRowLedger`, the baseline,
   `DashboardBoundary`, and the "disagrees" count; adds the raw-SQL table check, the config-inversion
   check, and (in Z1z, after the ports node) the composition-reference rule.
8. **Plan:** Z1a, nine seal nodes (S1 to S9), a composition-ports node (Z1c) and a closing node (Z1z).
   Sizes and order in section 6. S5 (ContactPlanning) starts with its own small ◆ design.

## 2. Measurement

`planes/scripts/Z1/unsealed.exs` prints this from the compiled graph with the checker's own
`Layer`/`PlaneMap`/`SealedFeatures` (it reproduces the gate's 776). Run it:

```
cd apps/cadence_web && MIX_ENV=test mise exec -- mix run --no-start --no-compile \
  ../../planes/scripts/Z1/unsealed.exs [--sinks all] [--detail F] [--functions F] [--kinds] [--overlap N]
```

### 2.1 The 776 plane edges, by sink feature (columns web..data are the source layer)

```
sink feature                  edges srcfiles sinkmods   web  reads control mgmt data
Management.Comms                104       65       18     5     60     39
Management.ContactPlanning      101       38       36    15     30     56
Management.Spacecraft            87       78        7     8     50     29
Control.Contacts                 75       41       30     8     67      0
Data.Telemetry                   61       35       22     1     51      9
Management.Applications          54       26       12     5     29     20
Management.Catalog               52       36       12     6     19     27
Control.Commanding               34       23       20    13     21      0
Management.MissionModels         32       20       14     0     11     21
Management.Configuration         30       15       10     3     11     16
Data.Runtime                     29       15       20     0      7     22
Data.Limits                      28       17        7     3     24      1
Management.SpacecraftTypes       26       17        4     0     20      6
Data.Semantics                   12        9        5     0     11      1
Management.Governance             9        8        3     0      2      7
Control.UplinkReadiness           8        8        2     0      8      0
Data.Alarms                       8        5        5     0      3      5
Data.Protocol                     8        5        6     4      3      1
Management.Extensions             4        2        3     0      0      4
Data.DerivedTelemetry             3        2        2     0      3      0
Data.Replay                       3        1        3     0      0      3
Management.SourceEndpoints        3        3        1     0      1      2
Data.Dispatch                     2        1        2     2      0      0
Control.ActivationExecution       1        1        1     0      1      0
Data.ActionRequests               1        1        1     0      0      1
Data.IngressJournal               1        1        1     0      0      1
total 776 by source layer: reads 432, control 271, web 73. By sink layer: management 502, data 156, control 118.
```

(Control and data are never sources here: the wrong-way baseline is empty and management/data never call
anything above them. The `control` and `reads` columns above are the only places a node edits calls.)

Sink kind (`--kinds`): stores 401 (Repo-using modules), functions 218, structs 143, behaviours 14.
Reads is the source of 432 edges: store 203, functions 122, structs 96, behaviours 11.

### 2.2 What the edges are really asking for (`--functions`, text scan, approximate)

Distinct functions called on a feature's internal modules, split by who calls them. "Reads only" are
the screen reads; "control/web" are the use cases a top module must offer.

| Feature | distinct fns | Reads only | control or web | Comment |
|---|---:|---:|---:|---|
| Management.ContactPlanning | 128 | 19 | 109 | control drives run, plan and policy stores; too big for a top module |
| Control.Contacts | 59 | 48 | 11 | almost all screen reads |
| Management.Comms | 48 | 19 | 29 | |
| Management.Applications | 44 | 19 | 25 | |
| Data.Telemetry | 43 | 32 | 11 | store reads Reads needs |
| Management.MissionModels | 40 | 14 | 26 | |
| Management.Catalog | 39 | 9 | 30 | |
| Control.Commanding | 33 | 17 | 16 | groups |
| Management.Configuration | 31 | 4 | 27 | |
| Management.Spacecraft | 28 | 12 | 16 | one store, 17 functions |
| Data.Runtime | 28 | 4 | 24 | spec types and run entry points |
| Data.Alarms | 17 | 3 | 14 | |
| Management.SpacecraftTypes | 15 | 8 | 7 | |
| Data.Semantics | 14 | 13 | 1 | |
| Data.Protocol | 13 | 11 | 2 | |
| Data.Limits | 10 | 7 | 3 | |
| Management.Governance | 10 | 0 | 10 | |

Everything else has four functions or fewer.

### 2.3 Not in the 776: Platform and Reads sinks

Planes edges only is what the gate counts, but ADR-025 section 4 binds every layer. With
`--sinks all`: **716 edges into Platform features** and **46 into Reads features** (all from web).

| Platform feature | edges | sink modules | Main sinks |
|---|---:|---:|---|
| Persistence | 343 | 6 | `JsonDocument` 215, `OrganizationScope` 93, `BulkInsert` 10, `BulkLookup` 10, `Retention`, `Retention.Rule` |
| Auth | 238 | 5 | `Scope` 139, `Policy` 92, `SettingsAccess` 5 |
| Accounts | 52 | 11 | `MemberNames` 21, `ActorRef` 19, nine singletons (mostly web sign-in flows) |
| Secrets | 21 | 6 | `ResolverConfiguration` 7, `EnvBackend` 5, `Resolver` 4 |
| SegmentArchive | 19 | 6 | all from data (`Segment` 7, `Metrics`, `Timestamp`, ...) |
| Administration | 17 | 8 | reads and web |
| Jobs / Listing / Missions / Observability / Organizations / Notifications | 10/5/5/3/2/1 | | |

Reads sinks: `Reads.Dashboards` 29 sinks-edges over 20 modules, `Administration` 4, `ActionQueue` 3,
`CommandGroups` 3, `Spacecraft` 2, five singletons. All callers are the console.

### 2.4 Where nodes would collide (`--overlap 6`, source files reaching two features)

The seal nodes cluster naturally. Overlaps above 10 files: Comms and Spacecraft 32, Spacecraft and
SpacecraftTypes 16, Applications and Catalog 13, Applications and Spacecraft 13, Catalog and
MissionModels 13, Control.Contacts and Comms 11, Catalog and Spacecraft 11. Conflicts would be alias
lines in shared Reads files; they are resolvable, so no pair is forbidden, only ordered where cheap.

## 3. How each feature is sealed

### 3.1 The four shapes and the decision rule

For every outside reference to an internal module (the node's first step is a triage table
`planes/nodes/<node>-triage.tsv` produced from `unsealed.exs --detail/--functions`, one row per sink
module with the chosen shape):

1. **(b) Value type or handoff: `Contracts.*`.** A plain struct, an enum module, a pure helper over
   it, or a spec/basis other layers hold. Moved with the move tool (DEC-C5-3 precedent). A Contracts
   module must not touch Repo, processes or PubSub. About 143 edges are structs.
2. **(a) Use case: top-module function.** Anything a *control* or *web* caller does to the feature:
   a real function or a one-line forward (the B1/EV precedent, no `defdelegate`). Keyed reads that
   control needs are use cases for this purpose.
3. **(c) Screen query: Reads.** A function only Reads calls, that is a read model of one screen or one
   attention source, becomes a Reads module over the schema (allowed). It is moved with its test;
   function bodies are not edited (C2 moved eleven attention queries this way).
4. **(d) Merge or re-home.** When the top module would pass about 30 functions, or two features that
   differ only in layer talk to each other through stores, the boundary is wrong: re-home the
   execution half to the layer that executes (tables and migrations do not change in stage 1).

A module that does both reading and writing and is used by Reads and by control is split: the keyed
read becomes a top-module function both call; the Reads-only rest moves to Reads.

### 3.2 Reads and internal function calls: no exemption

Question: may Reads call another feature's internal functions (not only its schemas)?

Decision: **no.** Reasons:
- ADR-025 section 4 grants Reads *storage* (schemas, read-only). It says nothing about code. Reading a
  plane's tables is a stated cost ("a table change in a plane can break reads"). Calling its
  functions adds a second coupling that the ADR did not price.
- It would remove the "Reads never writes plane state" guarantee. `ReadsWrites` only sees a Repo
  write in the same clause as a foreign schema. A Reads module calling `ProviderReservations.approve/2`
  or any store function that writes is invisible to it. Without an exemption the only things Reads can
  call are top-module functions (use cases the plane has chosen to offer) and Contracts.
- It is cheap enough: 432 Reads edges (56%), mostly stores (203) and structs (96). Structs go to
  Contracts, keyed reads become top-module functions that control and web need as well, and the
  remaining screen queries (`--functions`: about 230 Reads-only functions) become Reads modules, which
  is where ADR-025 says they belong.

Fallback if triage shows a feature cannot take the move: do not add an exemption. Ask the orchestrator
for a new sanctioned surface `<Feature>.Queries.*` (read-only functions, referenceable from Reads only,
checker-verified free of Repo writes). Rejected now because it changes ADR-025 section 4, and because it
splits mixed stores into a read half and a write half anyway, which is the same work as moving the
read half to Reads. Ask 1 below.

### 3.3 Reads as a sink

Reads is the read edge: its sinks are the console's screen queries, and nothing below it may call it.
`Reads.Dashboards` has 20 modules the console calls (`Authors`, `Editor`, `Versions`, ...); sealing it
would force a 20-function façade over code whose only caller is web. The surface rule exists to protect
what has authority; Reads has none. **Decision: Reads features are not sinks of the surface rule.**
`Layer.surface_sink?/1` is true for `:management | :control | :data | :platform`. Web is still bound
to plane tops. The rule stays enforceable where it matters because planes cannot reference Reads at all
(direction table). `Reads.Dashboards` therefore leaves the "unsealed" discussion; ADR-025 section 4 gets one
sentence in Z2/Z1z ("Reads modules are screen queries; section 4 applies to the planes and Platform").

### 3.4 Attention sources

`Reads.Attention` aliases 19 source modules; 14 are already Reads. The five still in control:
`Control.ActivationExecution.ApplyAttention`, `Control.Commanding.Groups.ExpiredGroupAttention`,
`Control.Contacts.BookingResolutions.Attention`, `Control.Contacts.ListenerRefusalAttention`,
`Control.UplinkReadiness.Attention`. Each is a read model (`items/2`, `resolved_since/3`, `counts/2`)
over control's own rows.

Decision: the behaviour stays in Reads (`Reads.Attention`, optionally extracted as
`Reads.Attention.Source`). No plane implements it, so nothing needs it in Platform (Platform is not a place
for flight screen logic, and the item map is a console contract). Each source moves to Reads as the C2
precedent, except where a control module calls it or it writes:
- `ListenerRefusalAttention` (control settles with `settlement_document/2`, runtime asks
  `second_connections_refused/3`) and `BookingResolutions.Attention` (acknowledges and resolves) are
  split: the `items/resolved_since/counts` half to Reads, the control half stays.
- `ApplyAttention`, `ExpiredGroupAttention`, `UplinkReadiness.Attention`: pure read halves; they move whole.
This is S6 (contacts and uplink readiness, activation) and S7 (commanding). Both edit `Reads.Attention`'s
alias block; the change is mechanical and replays.

### 3.5 Hard cases, one by one

**`Control.Contacts` (75 edges, 30 sink modules, 59 functions, 48 Reads-only).**
- Structs `RealizedContact`, `ScheduledContact`, `ProviderReservation`, `ContactAction`,
  `ContactStartFailure` (13+5+3+2+2 edges): `Control.Contacts.Contracts.*`.
- Stores `ContactStore` (7), `ProviderReservations` (7), `UplinkLegs`, `UplinkPasses`, `PassWindows`,
  `OpenContacts`, `OverlappingContacts`, `PassContacts`, `FindingWindows`, `PassResults`: screen reads
  from Reads (about 48 functions) move to Reads (`Reads.Contacts.*`, next to the existing `ContactStart`,
  `PassBooking`, `ContactStations`); the eleven functions web and Reads share as use cases
  (`BookingResolutions`, `ProviderChangeApprovals`, `ProviderReservations.fetch`) become top-module
  functions (about 11, the top module stays small).
- The two attention modules: section 3.4.
- Do not split the feature further: scheduled and realized contacts, reservations and booking join each
  other's rows, so a sub-feature split would create new cross-feature edges.

**`Control.Commanding` (34 edges, 33 functions).**
- Group workflows web calls (`GroupSubmission`, `GroupDecision`, `GroupNotes`, `GroupAbort`,
  `GroupRelease`, `CommandDrafts`, `Brief`, `EncodingPreview`, `Groups.Validation`): top-module
  functions, about 9 real or one-line functions (`submit_group`, `decide_group`, `add_group_note`,
  `abort_group`, `release_group`, `draft_*`, `brief`, `preview_encoding`, `validate_group`).
- Reads' group screens (`Groups.GroupStore` 7, `Groups.{Waiting, AuditRecords, MemberCheck,
  CommandGroup}`, `RequestBasis`, `ActiveBasis`, `ReleaseTargetGuard`, queue entry and attempt structs,
  17 Reads-only functions): to Reads (`Reads.CommandGroups` already exists and owns the screen); `GroupStore`'s
  keyed reads Reads needs are Reads queries over the `command_group*` schemas. Structs the screens show
  (`CommandGroup`, `CommandQueueEntry`, `CommandReleaseAttempt`) to `Contracts`.
- `RequestBasis`/`ActiveBasis` are policy basis computations, also used by release. Keep them internal
  and expose one `Control.Commanding.request_basis/…` function, not the modules.

**`Management.ContactPlanning` (101 edges, 36 sink modules, 128 functions, 109 for control/web).**
Too big for a top module (the 40-forward shape) and the reason is structural: DEC-C3-4 put run
*execution state* in management because Reads reads it, but `FleetPlanningRuns.advance_phase`,
`claim_operation`, `checkpoint_search_batch`, `FleetRunLock`, `FleetRunReviews`, `PlanOperations`,
`PlanningResults.start_run/complete_run/fail_run` and `FleetPlanningStarts` are what a *planner executes*.
Decision (shape d): re-home the execution halves to `Control.ContactPlanning`:
`FleetPlanningRuns` (the lifecycle functions; the row module and read-only history stay readable by
Reads as schemas), `FleetRunLock`, `FleetRunReviews`, `PlanOperations`, `PlanningResults` (run half),
`FleetPlanningStarts`, `PlanUpdates`, `PlanSupersession`. That removes about 70 of the 109 control
function uses. What control still needs (plans, requirements, policies, approvals, grants: `ContactPlans`
43 uses, `ContactRequirements`, `FleetPlanningPolicies`, `AutomationGrants.authorize`,
`ContactPlanApprovals`, `ApprovedPlans`) is the approved authoring state and is read the way control
reads a spec: through **one planning basis**: `Management.ContactPlanning.planning_basis(scope, query)`
returning a `Contracts.PlanningBasis` (requirements, versions, policy, grants, selected snapshots) plus
about 20 keyed functions for the console workflows. Estimate for the top module: about 30 functions
(already the DEC-C5 "Scheduling" precedent on the control side). The sub-design (`Z1-S5-design.md`) fixes
exactly which functions move and which become the basis; it is the first deliverable of S5, reviewed
before code. Risk: rows read by Reads and written by control in a table whose schema sits in management
(`fleet_planning_runs`): the schema moves to control with the module (`Reads` may read any schema); no
migration. Web (15) and Reads (30) edges become top-module and Reads-owned reads.

**Tenancy (Platform).** See S1. `Scope` is a struct plus 7 functions: `Platform.Auth.Contracts.Scope`
(139 edges, rewritten by the move tool in 158 files). `Policy` has 30 functions (92 edges): forwarding it
through `Platform.Auth` (23 functions) would make 53, so it is promoted to its own feature,
`Cadence.Platform.Policy`; `Platform.Auth` keeps service identities. `Accounts.ActorRef` (value type) to
`Accounts.Contracts.ActorRef`. `User`, `Organization` and `Mission` (3, 2, 5 edges): functions on the
`Platform.Accounts`, `Platform.Organizations`, `Platform.Missions` tops.

**Persistence helpers (343 edges).** `JsonDocument`, `OrganizationScope`, `BulkInsert`, `BulkLookup` have no
feature; each is a one-module feature promoted to `Cadence.Platform.<Name>` (the Repo/EventBus precedent:
modules directly under `Platform` are their own top modules). `Retention` plus `Retention.Rule`:
`Platform.Retention` and `Platform.Retention.Contracts.Rule`. That is five moves and no code edits.

**Attention sources:** section 3.4. **`Reads.Dashboards`:** section 3.3.

### 3.6 Remaining features (compact)

| Feature | Plan |
|---|---|
| Management.Comms (104) | Structs `GroundStation`, `Transport`, `RoutingRule`, `StationAvailability` values to `Contracts` (there is already a `contracts` dir). Stores (`TransportStore`, `GroundStationStore`, `RoutingRuleStore`) are used by control 6/4/5 and Reads 8/7/6: control's 29 uses become top-module functions; Reads-only (19) become Reads queries. `StationRefs` (30 edges, "for console reads") moves to `Reads.StationRefs`; control's 8 uses call a top function (`station_ref_index/2`). Also takes `Control.Ephemeris`' raw SQL (section 4.3). |
| Management.Spacecraft (87) | One store (`SpacecraftStore`, 75 edges, 17 functions) plus `Overrides`, `Directory`, `Bulk`, `ConfigurationInput`, `StagedScids`, `ConfigKinds.ScidHolds`. All 28 functions are keyed reads: a real top module (`fetch_spacecraft`, `fetch_spacecrafts_in_batches`, `list_spacecraft`, `display_names`, `fleet_summary`, ...), about 25 forwards. Within the 30 budget. `ConfigurationInput` to Contracts. |
| Management.SpacecraftTypes (26) | 15 functions, four modules; top module. |
| Management.Catalog (52) | `FleetSnapshot` (control 14: the activation reader API) to top (`fleet_snapshot_*`), `ModelRevisions`, `ConfigurationReviews`, `CompositionPins`: top functions (30 control/web uses in all). Structs `Revision`, `Artifact`, `ImportRun` to Contracts. Reads' `Facts` use: Contracts. |
| Management.MissionModels (32) | 36 functions, 26 for control/web: top module plus the revision/approval screen queries to Reads (`Reads.MissionModelApprovals` exists). If triage passes 30, split `MissionModels.Approvals` as its own feature. |
| Management.Governance (9) | 10 functions, all control/web: top. |
| Management.Applications (54) | `ConsoleContext` and `ApplicationDefinition`/`Registry` reads (Reads+web): console context is a screen query, to Reads; `SpacecraftConfiguration.Drafts` (12), `Assignments`, `CatalogAuthority`, `ApplicationInputs`: it is the management half of what `Control.SpacecraftConfiguration` runs; top-module functions. `TelemetryDecom` and `ConfigurationLock`: `Contracts` and top. |
| Management.Configuration (30) | 27 control/web uses: top module (about 25) and `Contracts` for the submission/preview structs. |
| Management.Extensions (4), SourceEndpoints (3) | one or two top functions each. |
| Data.Telemetry (61) | Reads reads data's stores (`CurrentValueStore` 7, `HistoryStore`, `Storage` 6, `Sample` 12, `LatestProjectionOrder` 4, `PhysicalSampleQuery`, `SampleRecords`...). DEC-B2-1 says data owns store reads: finish it: point reads join the existing `Data.TelemetryQuery` (sealed); `Sample`, `PointLatest`, `SelectionPolicy` and the fact payloads (`ObservationsCommitted`, `ObservationIdentity*Changed`, `Facts`) to `Data.Telemetry.Contracts`. Control's `Storage.QuestDB.*` (4 uses): top (`ensure_schema`, `rest_client`). |
| Data.Runtime (29), Alarms (8), Limits (28), Semantics (12), Protocol (8), Replay, Dispatch, ActionRequests, IngressJournal | Runtime: control uses 22 (spec types, session entry points): spec types to `Data.Runtime.Contracts` (they are already supposed to be "under Data.*.Contracts", ADR section 6); entry points top. Limits and Semantics are Reads screens (`Reads.Limits`, `Reads.MonitoredParameters` exist): Reads-only functions to Reads or `Data.Limits` top (10 functions). Protocol/Alarms: top. Singletons: one forward each. |

Counts for the nodes are the sink-edge counts in section 2.1; every node's acceptance is "its lines are
gone from `planes/unsealed_features.txt` and the gate is green".

## 4. Strict checker (Z1a)

### 4.1 Deletions

| Remove | Why it is safe now |
|---|---|
| `PlaneMap`, `planes/MAP.tsv` (1,678 rows) | Zero unclassified and zero disagreements on integration: every module is classified by prefix. `Layer.classify/1` and `namespaced?/1` lose the map argument. |
| `LegacyContext` (547 lines), `LegacyRowLedger` (208) | Path-keyed; they only ever see unmoved files, and there are none. `schema_internal` replaces the row ledger (DEC-ORCH-5.5). |
| `DashboardBoundary` (72) | Its paths are under `lib/cadence/reads/dashboards/` and it forbids those sources from reaching `lib/cadence/management/` and `control/`, so today it is a subset of the direction table (Reads may reach planes) but not of the intent. **Fold its intent as a layer-aware rule, not a path list**: a `Reads.Dashboards.Sources.*`/`SourceRegistry.*` adapter may not reference a plane feature's non-top module, except schemas. That is the surface rule once Reads' *sources* count as sources of the surface check, which the plane-sink rule already does; so the rule is simply dropped (it adds nothing to sections 3.1/3.2), and the node records that in a decision. If the orchestrator wants it kept, Ask 2. |
| `Baseline`, `planes/wrong_way_baseline.tsv`, `--generate-baseline`, `--prune-baseline`, the "stale baseline" count | Empty. Findings simply fail. |
| `SealedFeatures`, `planes/sealed_features.txt` | Replaced by `UnsealedFeatures` and `planes/unsealed_features.txt` (shrinks), deleted by Z1z. |
| "namespace disagrees" count and the third summary line | By construction zero once MAP is gone. |
| `plane_boundary` leftovers | None left in code: `PlaneBoundary` appears only in ADR-025 and the P1 notes (history). No code deletion. |

Estimated: about 1,150 lines of checker deleted, about 350 new, tests rewritten (`baseline_test`,
`dependency_boundary_test`, `layer_test` shrink).

### 4.2 Findings that fail (kinds, none baselinable)

`direction`, `surface` (every cross-layer edge into a non-top, non-Contracts module of a plane or Platform
feature that is not on `unsealed_features.txt`; Reads exempt as a sink and as a schema reader),
`reads_write`, `schema_internal`, `unclassified_module` (no layer and not composition), `sql_table`,
`config_inversion`, and (Z1z) `composition_reference`, and `unsealed_stale` (a listed feature with no
surface edge).

Summary line (shape kept: the gate greps `dependency boundaries:` and fails on any `[1-9][0-9]* ` after it):
```
Architecture dependency boundaries: 0 wrong-way edges, 0 surface edges, 0 reads write edges,
0 schema internal edges, 0 unclassified modules, 0 raw sql table edges, 0 config inversion edges,
0 stale unsealed entries.
Architecture not yet enforced: <n> surface edges into <m> features on planes/unsealed_features.txt.
```
The second line is informational and goes away with the list in Z1z.
The gate is unchanged (`planes/gate` line 85 to 91).

`reads_write` is hardened from clause level to module level in the same step, if measurement shows no
false positives: a Reads module that names a foreign schema and calls any of `Repo.insert*`, `update*`,
`delete*`, `Ecto.Multi`, `Repo.transaction` anywhere is a finding. Z1a measures first; the clause rule
stays if more than a handful of modules would be flagged.

### 4.3 Raw-SQL string-table check (DEC-ORCH-13.5)

Ownership: from the compiled modules in the graph, `module.__schema__(:source)` for every module that
exports it (this honours `schema "x"` and prefixes and needs no regex over source). Table to module to
layer and feature. A table with two owners is itself a finding.

Scan: for each production file of a non-composition module, extract SQL-bearing literals: any string,
heredoc or `~SQL` sigil passed to `Repo.query`/`query!`/`Ecto.Adapters.SQL.query`, any `fragment("...")`,
and Ecto string sources (`from(x in "tbl")`, `join: x in "tbl"`, `{"tbl", Schema}`). In them, match
`(?i)\b(FROM|JOIN|INTO|UPDATE|DELETE\s+FROM|TRUNCATE|LOCK\s+TABLE|REFERENCES)\s+("?)(?:public\.)?([a-z_][a-z0-9_]*)\2`
and the `in "tbl"` forms. Interpolated names (`#{table}`) are a documented gap.

Rule (a finding when violated): the table's owner feature differs from the file's feature and:
- source layer is not Reads: any mention of a table owned by another feature (the schema-internal rule,
  for strings);
- source layer is Reads: a *write* verb (`INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`) on a table of another
  layer (reads read any table).
Composition (Smoke, Mix tasks) is exempt. Prototype run on the integration tree: 31 crude hits, of which
Smoke is composition and Reads only reads; the real violations are `Control.Ephemeris` joining
`comms_routing_rules`, `comms_transports`, `mission_providers`, `mission_source_endpoints` (owned by
`Management.Comms`, `Management.Providers` and `Management.SourceEndpoints`; three queries) and
`Management.ProviderDeliveryCredentials` reading `mission_providers` (owned by `Management.Providers`:
management across features, the string version of `schema_internal`). `Management.Comms` reading its own
`comms_transports` is fine. Z1a fixes these two files with the smallest change: the ephemeris routing
query becomes a `Management.Comms` top function returning a `Contracts` row (it is the Comms node's
file; Z1a goes first, so no conflict), and the credentials query asks `Management.Providers`' top.
Cost: a few hours.

### 4.4 Inversion rules (DEC-SP-4, DEC-ORCH-13.4)

Scan `config/*.exs` (and `RootComposition` options) for `config :cadence, :key, Module` and keyword
values that are module aliases; scan production files for `Application.get_env/fetch_env(!)(:cadence, :key)`.
For each key holding a module whose layer is not allowed from the reading file's layer:
- (a) the key's behaviour must be a module with `@callback`s in the *reader's* layer (a key read by two
  layers fails);
- (b) the reader may name only the behaviour: the existing direction/surface edge check already fails
  if the reader file references the implementation, so no new code;
- (c) the behaviour's `@moduledoc` (via `Code.fetch_docs`) must contain the exact line
  `Inversion (DEC-SP-4): config :cadence, :<key>`.

Today's keys: `:uplink_session_policy` (data-owned `SessionQualification`, impl in control; documented by
SP1), `:approval_tightening` (management behaviour, management impl: same layer, no finding),
`:configuration_generation` (read by 6 management files; `Control.Configuration.Generation`): a management
to control call hidden in config. Decision: sanctioned, same pattern: management defines the behaviour
(`Management.Configuration.GenerationBuilder`, callbacks it calls: preview, compatibility check), control
implements it; Z1a adds the behaviour and the moduledoc line (about 40 lines). Not a data-owned
behaviour, so DEC-SP-4(a) is read as "owned by the *calling* layer".

### 4.5 Composition references from planes (DEC-ORCH-9; Z1c and Z1z)

23 references from layers to `Cadence.ExtensionCatalog` (data 9, reads 8, management 4, control 3): data
calling `registered_algorithms` and `adapter_policy` reaches Management's extension packages through the
composition module, which launders a data-to-management dependency (the direction table says they never
depend on each other). Decision (Z1c): a layer may not reference a composition module; the extension
registries are reached through a port owned by Platform: `Cadence.Platform.ExtensionPorts` (a behaviour
with the seven functions the layers call: `registered_algorithms/0`, `adapter_policy/0`, `source_adapters/0`,
`transport_family_keys/0`, `provider_adapter_keys/0`, `fetch_transport_kind/2`,
`available_applications_for_scope/1`, typed with library or Platform types, or Contracts), config key
`:extension_ports` set to `Cadence.ExtensionCatalog` in composition config, with the documented-inversion
moduledoc line of 4.4. `RootComposition` structs stay referenced by the layers' supervisors (a
data carrier); the rule allows exactly `Cadence.RootComposition` and nothing else in composition.
Z1z turns the rule on (`composition_reference`), so Z1c deletes the allowance for `ExtensionCatalog`
first. Rejected: leaving `ExtensionCatalog` callable (laundering stays), and splitting it into four
catalogs (it exists to validate packages across layers).

## 5. Final state

After Z1z: no `planes/` ledger of any kind (no MAP, baseline, sealed or unsealed lists); `Layer.classify/1` by prefix;
the surface rule applies to every plane and Platform feature, Reads exempt as a sink; the gate summary
line has the same shape with eight counts, all zero.

## 6. Node plan

Sizes follow DAG (S/M/L). "Edges" is the section 2.1/2.3 sink count. Every seal node: triage table first, no
function-body edits except where the shape says so, moves through the move tool with a manifest
`planes/scripts/Z1-S*/moves.txt`, tests move with their modules, DECISIONS entry per non-obvious choice,
its lines removed from `planes/unsealed_features.txt`, gate green.

| Node | Scope | Edges | Size | Depends on | Runs in parallel with |
|---|---|---:|---|---|---|
| **Z1a** | Strict checker: section 4.1 to 4.4, inverted list, `GenerationBuilder` behaviour, the 2 or 3 raw SQL fixes. Seeds `planes/unsealed_features.txt` with every feature that has a surface edge (26 plane features plus the Platform ones). Rewrites AGENT_GUIDE rule 3 and the DAG text. | n/a | M | none | S1, S5 design |
| **Z1-S1** Platform | Persistence helpers to one-module features, `Scope` and `Policy`, `ActorRef`, Accounts, Secrets, SegmentArchive, Administration, Jobs, Listing, Missions, Observability, Organizations, Notifications | 716 | M, mechanical (about 6 moves, 20 top forwards, most edits by the move tool across about 400 files) | Z1a (needs the list) | Z1a only if the list is read from the file at merge; otherwise after |
| **Z1-S2** Fleet configuration | Comms (with `StationRefs` to Reads and the Ephemeris routing read), Spacecraft, SpacecraftTypes | 217 | L | Z1a, S1 | S3, S6 |
| **Z1-S3** Catalog and models | Catalog, MissionModels, Governance | 93 | M | Z1a, S1 | S2, S6 |
| **Z1-S4** Applications and configuration | Applications (`ConsoleContext` to Reads), Configuration, Extensions, SourceEndpoints | 91 | M | Z1a, S1, S3 (Applications x Catalog overlap 13) | S7, S8 |
| **Z1-S5** ContactPlanning | ◆ `Z1-S5-design.md` first (the re-home list, `PlanningBasis` fields, top module), then the move | 101 | L (design M) | Z1a, S2 (it needs Comms' top for stations) | S7, S8 |
| **Z1-S6** Contacts and attention | `Control.Contacts` (Contracts, Reads queries, top), `UplinkReadiness`, `ActivationExecution` attention, the two split attention modules | 84 | L | Z1a, S1 | S2, S3 |
| **Z1-S7** Commanding | Group workflows to the top, group screen reads to Reads, `ExpiredGroupAttention` | 34 | M | Z1a, S6 (`Reads.Attention` alias block) | S4, S8 |
| **Z1-S8** Telemetry | Data.Telemetry (reads into `TelemetryQuery`, Contracts for samples and facts), DerivedTelemetry | 64 | M | Z1a, S1 | S4, S5, S7 |
| **Z1-S9** Data rest | Runtime (spec types to Contracts), Limits, Semantics, Alarms, Protocol, Replay, Dispatch, ActionRequests, IngressJournal | 92 | M | Z1a, S8 | S5, S4 |
| **Z1c** Composition ports | `Platform.ExtensionPorts`, config key, replace the 23 `ExtensionCatalog` references; documented inversion line | 23 | S | Z1a, S1 | any seal node |
| **Z1z** Close | Delete `unsealed_features.txt` and its loader, turn on `composition_reference`, ADR-025 section 4 sentence on Reads (hand to Z2), final full local gate | n/a | S | all of the above | none |

Schedule under the 3-at-once rule:
- Wave 1: Z1a, then S1 (S1 reads the list Z1a creates; if the orchestrator prefers, S1 may start from the
  design and rebase onto Z1a, since its only checker edit is deleting lines), with the S5 design.
- Wave 2: S2, S3, S6.
- Wave 3: S4, S7, S8.
- Wave 4: S5, S9, Z1c.
- Wave 5: Z1z (alone, a barrier because it flips the rule for every feature).

Conflict notes:
- S1 rewrites aliases of `Persistence.JsonDocument`/`Auth.Scope` in about 400 files; it goes first and
  every later node starts from a base that has it. If a later node's base is behind, replay S1's manifest
  (the move tool is replayable).
- S2/S3/S6 share Reads files by alias lines only (overlap 11 and 10 files). The rebase is mechanical.
- `Reads.Attention` is edited by S6 and S7; S7 depends on S6 for that reason only.

### Test strategy

- Z1a: unit tests for each new finding on small hand-built graphs (the existing `dependency_boundary_test`
  style), a fixture for the SQL scanner with positive and negative strings (`from(x in "t")`, `JOIN`, a
  Reads `SELECT` allowed, a Reads `UPDATE` refused, interpolated name noted), `Code.fetch_docs` fixture
  for the inversion line, and `mix cadence.architecture.check` on the integration tree: all counts zero
  and the informational surface line equal to 776 plus the Platform count. `mix test
  test/cadence/platform/architecture/`, then `planes/gate backend`.
- Seal nodes: targeted tests only (DAG protocol): the moved modules' own tests (they move with them),
  `test/cadence/reads/` for each query moved into Reads, the web controller and channel tests for each
  controller whose call changed (`cd apps/cadence_web && mix test <dirs>`), and the gate. The guard that
  behaviour did not change is the shape rule: no body edits except forwards and moves, and the move tool
  rewrites names only. A node that has to change a function body says so in "Out-of-scope edits".
- Full suites run only at the end of waves 2, 4 and at Z1z (feedback: DAG orchestration), before MS2.
- Each seal node also runs `unsealed.exs` before and after and pastes both totals into its report.

## 7. Risks

- **Reads query duplication.** Moving a Reads-only function means the store's scoping rules are copied or
  carried with the moved code. The move tool carries the code unchanged; the cost shows up only where a
  store mixes reads and writes and is used by both. Mitigation: those become top-module reads (shape a),
  not copies.
- **ContactPlanning re-home (S5)** touches rows Reads queries and control writes; the schema ownership
  moves to control (`Reads` reads any schema, `schema_internal` is unaffected). Worst case: it needs a
  second pass; the sub-design is the control.
- **Platform promotion (S1)** changes about 400 files by rewriting; compile errors on stale alias groups
  (`alias Cadence.Platform.Persistence.{JsonDocument, ...}`) are possible; the move tool already handles
  grouped aliases (P2 notes).
- **A top module past 30 functions** (Comms 29, ContactPlanning about 30, MissionModels 26, Configuration
  27, Catalog 30, Applications 25). Each is a trigger for the (d) review, not for a bigger façade.
- **The SQL scan is text, not data flow**: dynamic table names are missed. Documented in the checker.
- **`unsealed_features.txt` is a temporary ledger**, the thing P1 retired. It only shrinks, has no
  per-edge entries and is deleted by Z1z. Without it, every node would have to be green alone with a
  full rule, which is not possible across 26 features.

## 8. Questions for the orchestrator

1. Reads exemption (section 3.2): confirm "no exemption". If triage later forces one, may a feature publish
   `<Feature>.Queries.*` (Reads only, ADR-025 section 4 amended) instead of a blanket exemption?
2. Reads as a sink (3.3): confirm that Reads features are outside the surface rule, so `Reads.Dashboards`
   is never sealed, and that `DashboardBoundary` is dropped rather than folded.
3. Platform sealing (S1): confirm that Platform is in scope of "every feature". It is 716 edges, mostly
   five promoted helpers; the alternative is to exempt Platform as an infrastructure layer.
4. `Platform.Policy` as a promoted feature (not a `Contracts` module and not forwarded through `Platform.Auth`).
5. ContactPlanning shape (re-home the run lifecycle to control, one `PlanningBasis`): approve the direction
   now, or require the S5 sub-design first (the plan assumes the latter).
6. Z1c: a Platform port with a config key (`:extension_ports`) for `ExtensionCatalog`, or leave composition
   references and accept the laundering (DEC-ORCH-9 "accepted for now").
7. Waves assume Z1a lands before the seal nodes start. If you want seal nodes to start earlier, the
   alternative is to keep `sealed_features.txt` for them and invert at Z1z; that costs a conflict on one file's
   tail per node.
