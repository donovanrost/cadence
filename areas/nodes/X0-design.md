# X0 Extraction design and checker transition
Status: DESIGN

Worktree `areas/X0`, cut from `areas/integration` at the merge of S5b. Nothing is implemented: this is the
design every extraction node (E1 to E12) will follow literally, and the list of the work that has to land
before them. Companion file: `areas/nodes/X0-targets.tsv` (one line per feature: current key, area, role,
target feature, target app, node, sizes) and draft move manifests `areas/scripts/X0/E*.moves.txt` (section 10.1).
The tables in section 3 are generated from the first.

Measured on this tree (`mix cadence.architecture.check`, MIX_ENV=test): **112 cross-area edges, 1 role edge,
1 cycle, 0 unmapped**. 351 features (52 Platform: 47 stay and 5 come in from the plane apps; 299 elsewhere), 1,814 lib files and 324k lines, 1,092
test files, of which 755 follow the `<Feature>Test` naming; the rest are web (185), simulator (46), root (25)
and about 100 in the layer apps (section 12).

## 0. Summary for the orchestrator

**What I recommend, in one page**

1. **Names.** Area namespace `Cadence.<Area>` and app `cadence_<area atom>`, config `:cadence_<area atom>`:
   `MissionRuntime`, `Models`, `Fleet`, `DataConnections`, `GroundNetwork`, `Contacts`, `ContactPlanning`,
   `Commanding`, `Telemetry`, `Attention`, `Workspace` (Platform stays `Cadence.Platform`). The ADR text says
   `cadence_runtime`; I use `cadence_mission_runtime` so that the app, the config key, the area atom and
   `mix test.mission_runtime` are one word. A feature keeps its name unless it collides inside its area or
   stutters with it; section 2 has the rules and section 3 has all 351 names.
2. **Twenty-six features change area** (section 2.4), mostly Reads screens that compose several areas and
   the model promotion and approval gate, which the code shows is Fleet's (model promotion applies a model
   to the fleet). Plus four wiring modules that are dissolved. This alone removes 59 of the 112 edges (48 by the
   re-homes, 11 by the dissolved wiring modules).
3. **Two matrix amendments** the code forces (ADR section 2): `commanding` may depend on `telemetry`
   (command verifiers read telemetry points; 7 file edges) and `contacts` may depend on `data_connections`
   (settlement reads the source watermark; 1 file edge). Both are acyclic. Consequence: **E9 is Telemetry
   and E10 is Commanding** (DAG had them the other way).
4. **Ten pre-extraction nodes** (section 9) must land first, because an extracted area app cannot depend on
   a plane app that depends on it: `X0i` (map and checker), `X1` (tooling and test infrastructure),
   `W1` (Control wiring split per area, in place), `D1` (dashboard and workspace contribution contracts into
   a library package), `T1`, `F1a`, `F1b`, `G1a`, `G1b`, `C1` (the Contacts four-way split in place, plus pass
   contributions). With them the 112 edges are all assigned (section 8) and every E node is a mechanical move.
5. **Order:** E1 Mission runtime, E2 Attention, E3 Models, E4 Fleet, E5 Data connections, E6 Ground network,
   E7 Contacts, E8 Contact planning, E9 Telemetry, E10 Commanding, E11 Workspace, E12 dissolve. Recommended
   splits: E4, E6, E11 (two sessions each). E1, E7 and E9 are long single sessions.
6. **Database.** Until the DB node every table stays in its layer schema. An extracted area app cannot see the
   plane apps' baselines, so `X1` moves the four plane baseline directories into `cadence_platform/priv/repo/` beside Platform's and
   every app's test database becomes the full one (`cadence_test_<app>_<partition>`); DB restores the stacked
   per-area databases. The per-app isolation that the current test databases give is lost for the duration,
   and the checker's SQL rules take its place (section 5.8).
7. **Checker.** Namespaces classify by prefix as today; area and role come from the map; the map gets a
   `target:` per feature and the move tool rekeys it. A per-area **strict ratchet** makes an area's own
   findings blocking from the E node that extracts it, so nothing regresses before AZ (section 11).
8. **Found while reading:** `booking_outcome_listeners` is registered only in Control's `test.exs`. In dev and
   prod nothing listens, so a settled or lost booking never reaches its plan (BUG-X0-1, logged; the fix
   is in X1). S2's report says it was registered in the root config; it is not.

**Decisions I need from you** (everything else follows from them)

| # | Decision | Section |
|---|---|---|
| D-1 | Names: `cadence_mission_runtime`/`Cadence.MissionRuntime`, `Models`, `Fleet`, ... as above | 2.1 |
| D-2 | Matrix amendments `commanding -> telemetry` and `contacts -> data_connections`; swap E9 and E10 | 2.3 |
| D-3 | The 26 re-homes (model promotion, approvals and apply refusals to Fleet; composed fleet and pass screens to Workspace; ...) and the ADR section 1 wording they imply | 2.4 |
| D-4 | Plug-in namespace `Cadence.<Area>.<Feature>.Runtime.*` (not `Cadence.<Area>.Runtime.*`) | 2.5 |
| D-5 | Full test database for every app until DB, baselines move into `cadence_platform/priv` (X1) | 5.8 |
| D-6 | Fleet owns the per-mission process tree; Contacts and Ground network register `MissionProcess` plug-ins; `Recovery` is started by the root | 4, W1 |
| D-7 | Contribution contracts become a library package `packages/cadence_contributions` (`Cadence.Contribution.*`) | 9 (D1) |
| D-8 | `Control.Contacts` is split in place first (C1), not inside E7 | 9 (C1) |
| D-9 | The strict ratchet and the `:wiring` pseudo-area in the map | 11 |
| D-10 | New nodes and the order in section 10 (replaces DAG nodes 14 to 25's order for E9/E10) | 10 |



## 1. What the design rests on (read this before the rest)

- **An extracted app cannot depend on a plane app.** Every E node creates `apps/cadence_<area>` and the
  remaining plane apps (`cadence_data`, `cadence_management`, `cadence_control`, `cadence_reads`) then depend
  on it. So an area may be extracted only when every module it references is in an app below it. That is
  exactly "no upstream-to-downstream area edge", which is why the 112 edges must reach 0 for an area's
  features before its node, and why the order is a topological order of the matrix.
- **The matrix is acyclic, the code is not yet.** The map classifies features by area; the cycle is the
  residue of 112 edges. Section 8 assigns each one.
- **A move is `old -> new` plus an app change.** `scripts/refactor/move.exs` keeps the app of a file (it
  rewrites paths inside `f.proj`); S7a's note says the files were `git mv`ed by hand afterwards. X1 gives the
  tool a target app (section 12).
- **Tests follow the lowest app that can compile them.** Many runtime engine tests drive the telemetry sinks;
  they stay in `cadence_data` until E9 moves them. E nodes run `check_test_homes` rather than guessing.

## 2. Conventions

### 2.1 Areas, namespaces, apps

| Area (map atom) | Namespace | App | Config namespace | Test database |
|---|---|---|---|---|
| Platform (`platform`) | `Cadence.Platform` | `cadence_platform` (exists) | `:cadence_platform` | `cadence_test_platform_<p>` |
| Mission runtime (`mission_runtime`) | `Cadence.MissionRuntime` | `cadence_mission_runtime` | `:cadence_mission_runtime` | `cadence_test_mission_runtime_<p>` |
| Attention (`attention`) | `Cadence.Attention` | `cadence_attention` | `:cadence_attention` | `cadence_test_attention_<p>` |
| Models (`models`) | `Cadence.Models` | `cadence_models` | `:cadence_models` | `cadence_test_models_<p>` |
| Fleet (`fleet`) | `Cadence.Fleet` | `cadence_fleet` | `:cadence_fleet` | `cadence_test_fleet_<p>` |
| Data connections (`data_connections`) | `Cadence.DataConnections` | `cadence_data_connections` | `:cadence_data_connections` | `cadence_test_data_connections_<p>` |
| Ground network (`ground_network`) | `Cadence.GroundNetwork` | `cadence_ground_network` | `:cadence_ground_network` | `cadence_test_ground_network_<p>` |
| Contacts (`contacts`) | `Cadence.Contacts` | `cadence_contacts` | `:cadence_contacts` | `cadence_test_contacts_<p>` |
| Contact planning (`contact_planning`) | `Cadence.ContactPlanning` | `cadence_contact_planning` | `:cadence_contact_planning` | `cadence_test_contact_planning_<p>` |
| Telemetry & monitoring (`telemetry`) | `Cadence.Telemetry` | `cadence_telemetry` | `:cadence_telemetry` | `cadence_test_telemetry_<p>` |
| Commanding (`commanding`) | `Cadence.Commanding` | `cadence_commanding` | `:cadence_commanding` | `cadence_test_commanding_<p>` |
| Workspace (`workspace`) | `Cadence.Workspace` | `cadence_workspace` | `:cadence_workspace` | `cadence_test_workspace_<p>` |
| root, web, simulator | `Cadence.*` composition, `CadenceWeb`, `CadenceSimulator` | unchanged | `:cadence`, `:cadence_web`, `:cadence_simulator` | `cadence_test_full_<p>` |

`Cadence.Platform` keeps its name, and the five features that sit in plane apps today but belong to Platform
(`Management.Accountability`, `Management.Extensions`, `Reads.PendingInvitations`, `Reads.PlatformDirectory`,
`Reads.UserMemberships`) move into `cadence_platform` as `Cadence.Platform.*` in X1: they reference only Platform
(checked), so nothing needs to wait for them.

The plane apps keep working during the transition; each E node shrinks them, and E12 deletes them. The
packages stay as they are (`ccsds`, `xtce`, `sgp4`, `cadence_catalog`, `cadence_boundary`,
`cadence_semantics`, `cadence_capabilities`, `cadence_flight_types`) plus the new
`packages/cadence_contributions` (D1).

### 2.2 Feature names

A feature is the segment after the namespace (`Cadence.<Area>.<Feature>`); its top module and its
`Contracts.*` are public, everything under it is internal; a feature's role is declared in the map.

- **N1** A feature keeps its name.
- **N2** Two features of one area that would share a name get names that say what each does. Authoring
  features take the noun of what they author (`Requests`, `Plans`, `ChangeSets`, `ProviderSetup`,
  `LinkProfiles`, `DashboardDefinitions`), orchestration features the part they play (`Queue`, `Planner`,
  `MissionControl`, `Providers`, `DataSourceOperations`, `AlarmActions`, `ReplayRuns`), and a Reads feature
  that collides takes the suffix `Views` (`SpacecraftViews`, `CommandGroupViews`, `ContactViews`, ...).
- **N3** No feature repeats its area and none is named after a layer: `MissionRuntime.Engine` (was
  `Data.Runtime`), `Telemetry.Storage` (was `Data.Telemetry`), `Attention.Issues` (was `Platform.Attention`),
  `Fleet.Directory`, `Fleet.Snapshot`.
- **N4** The four wiring features of an area keep the names `Application`, `Supervisor`, `Composition`,
  `ProcessNamespace` (only those it needs).
- **N5** Runtime plug-ins stay `Cadence.<Area>.<Feature>.Runtime.*` (section 2.5).
- **N6** A test module is `<target>Test`; support modules keep their flat names and move by file (appendix C).
- **N7** The Contacts split names are `Bookings`, `Schedule`, `Execution`, `Settlement` (the ADR's), with
  `UplinkQualification`, `UplinkReadiness`, `PassResultsCloseOut` kept as their own sealed features beside them
  (they are used by Mission runtime config and by the root, which would otherwise reach into `Execution`).

All 351 names are in section 3; none collides inside its area (checked by the generator).

### 2.3 The direction matrix after the code was read

ADR-026 section 2 stands, with two amendments the code forces (D-2):

- **`commanding` may depend on `telemetry`.** `Control.Commanding` evaluates telemetry verifiers through
  `Data.Telemetry` and `Data.TelemetryQuery` (3 files), and three Reads screens (`CommandCatalog`,
  `CommandRequestHistory`, `VerifierSeries`; 4 file edges) read point catalog and values. The alternative is a registered
  telemetry-reader behaviour that Telemetry implements and Commanding defines, which cannot be done between
  these two areas without the same dependency, so it only hides it. Telemetry never references Commanding.
- **`contacts` may depend on `data_connections`.** Settlement reads the source watermark ("telemetry stored
  through LOS", `Control.Contacts -> Data.SourceWatermarks`, and the sentence `Reads.WatermarkEvents`).
  `data_connections` depends only on Platform, so no cycle.

| Area | May depend on (direct Mix deps, besides packages) |
|---|---|
| `platform` | none |
| `mission_runtime` | `platform` |
| `attention` | `platform` |
| `models` | `platform` |
| `data_connections` | `platform` (its plug-ins implement Mission runtime behaviours, so also `mission_runtime`) |
| `fleet` | `platform`, `models`, `mission_runtime`, `attention` |
| `ground_network` | `platform`, `models`, `fleet`, `mission_runtime`, `attention` |
| `contacts` | `platform`, `fleet`, `ground_network`, `data_connections`, `mission_runtime`, `attention` |
| `contact_planning` | `platform`, `fleet`, `ground_network`, `contacts`, `attention` |
| `telemetry` | `platform`, `models`, `fleet`, `data_connections`, `mission_runtime`, `attention` |
| `commanding` | `platform`, `models`, `fleet`, `ground_network`, `contacts`, `telemetry`, `mission_runtime`, `attention` |
| `workspace` | every area |

Direct deps are the whole allowed set (not the minimum that compiles), so a reference to an allowed area
always resolves and a reference to any other is an undefined module or a checker finding. Order in
`mix.exs` is the OTP start order tie-break: `platform`, `mission_runtime`, `attention`, `models`, `fleet`,
`data_connections`, `ground_network`, `contacts`, `contact_planning`, `telemetry`, `commanding`, `workspace`.

### 2.4 Re-homes (D-3)

Reading each remaining cross-area edge showed 26 features whose area was a first guess. These move in the
map (X0i), nothing else changes at that point. Reasons are from the code, not from the ADR text:

| Feature | From -> to | Why |
|---|---|---|
| `Control.Missions` (target `Fleet.MissionControl`) | mission_runtime -> fleet | It reconciles the desired generation (`ActivationExecution`, `ActivationGenerations`, `ScidRoutes`, `Governance`) into pushes to the runtime; Mission runtime names no other area. |
| `Control.RuntimeFactConsumer` | mission_runtime -> commanding | Its only job is to evaluate command verifiers from runtime facts. |
| `Control.Replay` (`Telemetry.ReplayRuns`) | mission_runtime -> telemetry | Resolves governed binding sets and SCID routes for a telemetry replay. `Data.Replay` stays runtime (`MissionRuntime.Replay`). |
| `Control.PlatformBindings` | data_connections -> workspace | The blast radius of a platform-wide binding switch counts missions, live passes and stations. |
| `Reads.WatermarkEvents` | data_connections -> contacts | Its sentences name a pass (`WindowMoveEvents.label`). |
| `Reads.MissionRuntimeAttention` | mission_runtime -> contacts | Names the affected pass and spacecraft, as the other runtime attention sources do (DEC-S4-4). |
| `Reads.MissionRuntimeStatus` | mission_runtime -> fleet | Whether the fleet's active generation was applied (`Control.Missions.RuntimeStatus`). |
| `Control.ModelPromotion`, `Reads.MissionModelApprovals`, `RevisionsInUse`, `TelemetryApplyRefusals`, `ModelApplyRefusals`, `MissionModels` (`Fleet.ActiveModelBasis`), `CatalogOverview`, `CatalogDeclarations`, `WithdrawnApprovalAttention` | models -> fleet | They read activation generations, fleet snapshots, spacecraft drafts and locks: promotion applies a model revision to the fleet. This removes 11 of the 15 models -> fleet edges; ADR decision 1 holds (Models keeps authoring, catalog, declarations, plans); only ADR section 1's "model promotion" moves to Fleet. |
| `Reads.SpacecraftDirectory`, `SpacecraftDetail`, `SpacecraftConfig`, `ChangeSetOutcome`, `ProfileDetail`, `ProfileRouting` | fleet -> workspace | Screens that compose spacecraft with routing, stations and telemetry freshness. |
| `Reads.FleetStatus` | telemetry -> workspace | Composes spacecraft, types, freshness and the next contact. |
| `Reads.SpacecraftPasses` | contacts -> workspace | Composes passes, command groups and requirements. |
| `Reads.SpacecraftLive` | fleet -> telemetry | Live values of a spacecraft. |
| `Reads.PassUplink` | contacts -> commanding | The uplink view of a pass (`UplinkContacts`, `CommandGroups`). |

These are the same rule applied twice: **a screen that composes several areas lives in the lowest area that
may depend on all of them, which is Workspace for most.** ADR-026 section 1 describes Workspace as the
operator's composed views, so this extends it rather than contradicting it. ADR section 1 needs one sentence
changed (Fleet owns "model promotion and its approval gate's apply side"; Models owns the revision
authoring); X0i updates it.

### 2.5 Roles and plug-ins

Roles stay `authoring`, `orchestration`, `runtime`, `read`, `platform` (map values). They are no longer
derivable from a module name, so the map is the only source; `Cadence.<Area>.<Feature>.Runtime.*` is a runtime
plug-in and may reference `mission_runtime` (the checker's existing exemption, `["Cadence", area, feature,
"Runtime" | _]`, works unchanged). ADR section 3 writes `Cadence.<Area>.Runtime.*`; that would make `Runtime` a
feature of every area with plug-ins. The plug-ins today are `Telemetry.Storage.Runtime.Plugin`,
`Telemetry.Semantics.Runtime.Plugin`, `DataConnections.SourceWatermarks.Runtime.Plugin` and
`Commanding.Uplink.Runtime.{Plugin, UplinkGateway}`, each next to the code it wraps, so I keep the feature
level (D-4). A role rule applies as today: `authoring` never references `runtime`; `runtime` references only
`mission_runtime`, `platform`, `Contracts` and runtime features of its own area; a `read` feature is never
referenced by a non-`read` feature, and (new, section 11) is never a sealed sink.

### 2.6 The area map after X0i

`apps/cadence_platform/priv/architecture/area_map.exs` keeps one line per feature, now with the target:

```elixir
"Management.Spacecraft" => {:fleet, :authoring, "Fleet.Spacecraft"},
"Control.Contacts"      => {:contacts, :orchestration, :split},       # until C1
"Control.Supervisor"    => {:wiring, :orchestration, :dissolve},      # until W1
"Fleet.Spacecraft"      => {:fleet, :authoring},                      # after its E node (key and target reached)
```

The move tool rewrites a moved feature's key to its target and drops the third element (section 12), so the
map merges line by line as before and "pending" is simply "has a third element". `:split` and `:dissolve` are
the only non-string targets and disappear in C1 and W1. `:wiring` is a pseudo-area valid until W1 (section 11).


## 3. Every feature: today, target, role, node

Generated from `X0-targets.tsv`. "Today" is the map key (`<Layer>.<Feature>`, the module prefix `Cadence.<Layer>.<Feature>`); "Target" is `<Area namespace>.<Feature>` (prefix `Cadence.<Target>`); the move manifest is one prefix rule per row, with `@ cadence_<area>` for the app. Lib and test counts are files / lines (tests counted by first module name). The area of a row is its section; `re-homed from` marks the 26 re-homes of section 2.4. Platform rows whose layer is not `Platform` are X1.

| Area | Features |
|---|---|
| Mission runtime | 22 |
| Attention | 1 |
| Models | 15 |
| Fleet | 57 |
| Data connections | 11 |
| Ground network | 34 |
| Contacts | 45 |
| Contact planning | 23 |
| Telemetry & monitoring | 37 |
| Commanding | 19 |
| Workspace | 31 |
| Platform | 52 |
| Dissolved wiring | 4 |
| **Total** | **351** |


### Mission runtime (`Cadence.MissionRuntime`, 22 features, 235 lib files, 44,359 lines)

| Today | Target | Role | Lib files / lines | Test files | Node | Note |
|---|---|---|---|---|---|---|
| `Data.ActionRequests` | `MissionRuntime.ActionRequests` | runtime | 4 / 214 | 0 | E1 |  |
| `Data.Application` | `MissionRuntime.Application` | runtime | 1 / 20 | 0 | E1 |  |
| `Data.Capabilities` | `MissionRuntime.Capabilities` | runtime | 10 / 716 | 2 | E1 |  |
| `Data.Cfdp` | `MissionRuntime.Cfdp` | runtime | 1 / 41 | 0 | E1 |  |
| `Data.Composition` | `MissionRuntime.Composition` | runtime | 1 / 170 | 0 | E1 |  |
| `Data.Dispatch` | `MissionRuntime.Dispatch` | runtime | 4 / 245 | 0 | E1 |  |
| `Data.Runtime` | `MissionRuntime.Engine` | runtime | 115 / 24465 | 65 | E1 |  |
| `Data.Ingress` | `MissionRuntime.Ingress` | runtime | 3 / 1126 | 2 | E1 |  |
| `Data.IngressArchive` | `MissionRuntime.IngressArchive` | runtime | 10 / 1902 | 4 | E1 |  |
| `Data.IngressJournal` | `MissionRuntime.IngressJournal` | runtime | 7 / 2558 | 6 | E1 |  |
| `Data.MissionGenerations` | `MissionRuntime.MissionGenerations` | runtime | 1 / 152 | 0 | E1 |  |
| `Data.MissionRecords` | `MissionRuntime.MissionRecords` | runtime | 1 / 25 | 0 | E1 |  |
| `Data.ProcessNamespace` | `MissionRuntime.ProcessNamespace` | runtime | 1 / 37 | 1 | E1 |  |
| `Data.Protocol` | `MissionRuntime.Protocol` | runtime | 30 / 5100 | 17 | E1 |  |
| `Reads.ProtocolAnomalies` | `MissionRuntime.ProtocolAnomalies` | read | 2 / 327 | 0 | E1 |  |
| `Data.ProviderAdapters` | `MissionRuntime.ProviderAdapters` | runtime | 21 / 3882 | 5 | E1 |  |
| `Data.Replay` | `MissionRuntime.Replay` | runtime | 12 / 1571 | 1 | E1 |  |
| `Data.Retention` | `MissionRuntime.Retention` | runtime | 1 / 94 | 1 | E1 |  |
| `Reads.RuntimeObservables` | `MissionRuntime.RuntimeObservables` | read | 1 / 859 | 0 | E1 |  |
| `Data.SemanticRuntime` | `MissionRuntime.SemanticRuntime` | runtime | 7 / 727 | 5 | E1 |  |
| `Data.Supervisor` | `MissionRuntime.Supervisor` | runtime | 1 / 66 | 0 | E1 |  |
| `Data.UplinkSessions` | `MissionRuntime.UplinkSessions` | runtime | 1 / 62 | 0 | E1 |  |

### Attention (`Cadence.Attention`, 1 features, 10 lib files, 618 lines)

| Today | Target | Role | Lib files / lines | Test files | Node | Note |
|---|---|---|---|---|---|---|
| `Platform.Attention` | `Attention.Issues` | platform | 10 / 618 | 2 | E2 | contract moves from Platform (E2) |

### Models (`Cadence.Models`, 15 features, 62 lib files, 8,117 lines)

| Today | Target | Role | Lib files / lines | Test files | Node | Note |
|---|---|---|---|---|---|---|
| `Management.AuthoredHead` | `Models.AuthoredHead` | authoring | 2 / 197 | 1 | E3 |  |
| `Management.AuthoredLayer` | `Models.AuthoredLayer` | authoring | 1 / 285 | 1 | E3 |  |
| `Management.Catalog` | `Models.Catalog` | authoring | 19 / 2628 | 8 | E3 |  |
| `Reads.CatalogApids` | `Models.CatalogApidViews` | read | 1 / 20 | 0 | E3 |  |
| `Management.CatalogApids` | `Models.CatalogApids` | authoring | 1 / 49 | 0 | E3 |  |
| `Reads.CatalogCompositions` | `Models.CatalogCompositions` | read | 1 / 108 | 1 | E3 |  |
| `Reads.CatalogDiff` | `Models.CatalogDiff` | read | 1 / 311 | 1 | E3 |  |
| `Management.CatalogReimport` | `Models.CatalogReimport` | authoring | 1 / 49 | 0 | E3 |  |
| `Reads.CatalogSystems` | `Models.CatalogSystems` | read | 1 / 85 | 0 | E3 |  |
| `Management.CatalogUpload` | `Models.CatalogUpload` | authoring | 1 / 128 | 0 | E3 |  |
| `Reads.Catalog` | `Models.CatalogViews` | read | 2 / 140 | 0 | E3 |  |
| `Reads.CompositionActors` | `Models.CompositionActors` | read | 1 / 73 | 0 | E3 |  |
| `Management.MissionModels` | `Models.MissionModels` | authoring | 28 / 3814 | 16 | E3 |  |
| `Reads.RevisionPlans` | `Models.RevisionPlans` | read | 1 / 143 | 1 | E3 |  |
| `Management.TelemetryProjection` | `Models.TelemetryProjection` | authoring | 1 / 87 | 0 | E3 |  |

### Fleet (`Cadence.Fleet`, 57 features, 221 lib files, 32,650 lines)

| Today | Target | Role | Lib files / lines | Test files | Node | Note |
|---|---|---|---|---|---|---|
| `Management.ActivationLocks` | `Fleet.ActivationLocks` | authoring | 1 / 70 | 0 | E4a |  |
| `Management.ActivationParticipants` | `Fleet.ActivationParticipants` | authoring | 3 / 281 | 1 | E4a |  |
| `Management.ActivationPolicy` | `Fleet.ActivationPolicy` | authoring | 3 / 420 | 1 | E4a |  |
| `Management.Activations` | `Fleet.Activations` | authoring | 8 / 1171 | 0 | E4a |  |
| `Management.ApplicationInputs` | `Fleet.ApplicationInputs` | authoring | 1 / 51 | 0 | E4a |  |
| `Management.Applications` | `Fleet.Applications` | authoring | 18 / 1621 | 8 | E4a |  |
| `Management.CatalogAuthority` | `Fleet.CatalogAuthority` | authoring | 1 / 142 | 0 | E4a |  |
| `Management.ChangeSetSpacecraft` | `Fleet.ChangeSetSpacecraft` | authoring | 2 / 133 | 0 | E4a |  |
| `Management.Configuration` | `Fleet.ChangeSets` | authoring | 24 / 3827 | 18 | E4a |  |
| `Management.ConfigurationAccess` | `Fleet.ConfigurationAccess` | authoring | 1 / 100 | 0 | E4a |  |
| `Management.ConfigurationLock` | `Fleet.ConfigurationLock` | authoring | 1 / 31 | 0 | E4a |  |
| `Management.ConfigurationReviews` | `Fleet.ConfigurationReviews` | authoring | 3 / 296 | 1 | E4a |  |
| `Management.ConfigurationSettings` | `Fleet.ConfigurationSettings` | authoring | 3 / 143 | 0 | E4a |  |
| `Management.FleetDirectory` | `Fleet.Directory` | authoring | 5 / 370 | 1 | E4a |  |
| `Management.Governance` | `Fleet.Governance` | authoring | 17 / 3374 | 13 | E4a |  |
| `Management.RequestSpacecraft` | `Fleet.RequestSpacecraft` | authoring | 1 / 75 | 1 | E4a |  |
| `Management.FleetSnapshot` | `Fleet.Snapshot` | authoring | 4 / 503 | 1 | E4a |  |
| `Management.SourceEndpoints` | `Fleet.SourceEndpoints` | authoring | 4 / 1154 | 1 | E4a |  |
| `Management.Spacecraft` | `Fleet.Spacecraft` | authoring | 20 / 3881 | 4 | E4a |  |
| `Management.SpacecraftAssignments` | `Fleet.SpacecraftAssignments` | authoring | 4 / 381 | 0 | E4a |  |
| `Management.SpacecraftDrafts` | `Fleet.SpacecraftDrafts` | authoring | 1 / 258 | 1 | E4a |  |
| `Management.SpacecraftTypes` | `Fleet.SpacecraftTypes` | authoring | 7 / 1053 | 2 | E4a |  |
| `Reads.ActivationApplyAttention` | `Fleet.ActivationApplyAttention` | read | 1 / 184 | 0 | E4b |  |
| `Control.ActivationExecution` | `Fleet.ActivationExecution` | orchestration | 9 / 1235 | 0 | E4b |  |
| `Control.ActivationGenerations` | `Fleet.ActivationGenerations` | orchestration | 10 / 1450 | 2 | E4b |  |
| `Control.ActivationRequests` | `Fleet.ActivationRequests` | orchestration | 4 / 792 | 1 | E4b |  |
| `Reads.MissionModels` | `Fleet.ActiveModelBasis` | read | 1 / 32 | 0 | E4b | re-homed from models |
| `Reads.AppStatus` | `Fleet.AppStatus` | read | 2 / 162 | 0 | E4b |  |
| `Reads.Applications` | `Fleet.ApplicationViews` | read | 4 / 359 | 1 | E4b |  |
| `Reads.CatalogDeclarations` | `Fleet.CatalogDeclarations` | read | 1 / 149 | 1 | E4b | re-homed from models |
| `Reads.CatalogOverview` | `Fleet.CatalogOverview` | read | 1 / 382 | 0 | E4b | re-homed from models |
| `Reads.CatalogRevisionSpacecraft` | `Fleet.CatalogRevisionSpacecraft` | read | 1 / 96 | 1 | E4b |  |
| `Reads.CatalogRollout` | `Fleet.CatalogRollout` | read | 1 / 121 | 1 | E4b |  |
| `Reads.ChangeSetViewer` | `Fleet.ChangeSetViewer` | read | 2 / 105 | 1 | E4b |  |
| `Reads.ConfigKindSchema` | `Fleet.ConfigKindSchema` | read | 1 / 405 | 0 | E4b |  |
| `Reads.ConfigLabels` | `Fleet.ConfigLabels` | read | 1 / 320 | 1 | E4b |  |
| `Reads.ConfigRevisionEvents` | `Fleet.ConfigRevisionEvents` | read | 1 / 115 | 1 | E4b |  |
| `Control.Configuration` | `Fleet.Configuration` | orchestration | 11 / 2352 | 4 | E4b |  |
| `Reads.EntityNames` | `Fleet.EntityNames` | read | 1 / 46 | 0 | E4b |  |
| `Control.Ingress` | `Fleet.Ingress` | orchestration | 1 / 20 | 0 | E4b |  |
| `Reads.MissionApps` | `Fleet.MissionApps` | read | 1 / 120 | 1 | E4b |  |
| `Control.Missions` | `Fleet.MissionControl` | orchestration | 9 / 1116 | 2 | E4b | re-homed from mission_runtime |
| `Reads.MissionModelApprovals` | `Fleet.MissionModelApprovals` | read | 3 / 710 | 0 | E4b | re-homed from models |
| `Reads.MissionRuntimeStatus` | `Fleet.MissionRuntimeStatus` | read | 1 / 25 | 0 | E4b | re-homed from mission_runtime |
| `Reads.ModelApplyRefusals` | `Fleet.ModelApplyRefusals` | read | 1 / 62 | 0 | E4b | re-homed from models |
| `Control.ModelPromotion` | `Fleet.ModelPromotion` | orchestration | 5 / 1012 | 1 | E4b | re-homed from models |
| `Reads.ProfileDirectory` | `Fleet.ProfileDirectory` | read | 1 / 139 | 1 | E4b |  |
| `Reads.RevisionsInUse` | `Fleet.RevisionsInUse` | read | 1 / 42 | 0 | E4b | re-homed from models |
| `Control.ScidRoutes` | `Fleet.ScidRoutes` | orchestration | 2 / 374 | 2 | E4b |  |
| `Control.SpacecraftConfiguration` | `Fleet.SpacecraftConfiguration` | orchestration | 4 / 674 | 0 | E4b |  |
| `Reads.SpacecraftCursor` | `Fleet.SpacecraftCursor` | read | 1 / 25 | 0 | E4b |  |
| `Reads.SpacecraftMetadata` | `Fleet.SpacecraftMetadata` | read | 1 / 36 | 0 | E4b |  |
| `Reads.SpacecraftNames` | `Fleet.SpacecraftNames` | read | 1 / 62 | 0 | E4b |  |
| `Reads.SpacecraftSwitches` | `Fleet.SpacecraftSwitches` | read | 1 / 35 | 0 | E4b |  |
| `Reads.Spacecraft` | `Fleet.SpacecraftViews` | read | 2 / 400 | 0 | E4b |  |
| `Reads.TelemetryApplyRefusals` | `Fleet.TelemetryApplyRefusals` | read | 1 / 68 | 0 | E4b | re-homed from models |
| `Reads.WithdrawnApprovalAttention` | `Fleet.WithdrawnApprovalAttention` | read | 1 / 90 | 0 | E4b | re-homed from models |

### Data connections (`Cadence.DataConnections`, 11 features, 54 lib files, 10,921 lines)

| Today | Target | Role | Lib files / lines | Test files | Node | Note |
|---|---|---|---|---|---|---|
| `Management.DataSourceCredentials` | `DataConnections.DataSourceCredentials` | authoring | 7 / 1119 | 0 | E5 |  |
| `Reads.DataSourceDirectory` | `DataConnections.DataSourceDirectory` | read | 1 / 173 | 0 | E5 |  |
| `Control.DataSources` | `DataConnections.DataSourceOperations` | orchestration | 10 / 2574 | 3 | E5 |  |
| `Reads.DataSources` | `DataConnections.DataSourceViews` | read | 2 / 190 | 0 | E5 |  |
| `Control.DataSourceWrites` | `DataConnections.DataSourceWrites` | orchestration | 1 / 889 | 1 | E5 |  |
| `Management.DataSources` | `DataConnections.DataSources` | authoring | 12 / 2625 | 1 | E5 |  |
| `Control.ManagedResources` | `DataConnections.ManagedResourceOperations` | orchestration | 1 / 73 | 0 | E5 |  |
| `Management.ManagedResources` | `DataConnections.ManagedResources` | authoring | 2 / 123 | 0 | E5 |  |
| `Data.SourceHealth` | `DataConnections.SourceHealth` | runtime | 5 / 1101 | 2 | E5 |  |
| `Data.SourceState` | `DataConnections.SourceState` | runtime | 3 / 486 | 1 | E5 |  |
| `Data.SourceWatermarks` | `DataConnections.SourceWatermarks` | runtime | 10 / 1568 | 2 | E5 |  |

### Ground network (`Cadence.GroundNetwork`, 34 features, 191 lib files, 33,581 lines)

| Today | Target | Role | Lib files / lines | Test files | Node | Note |
|---|---|---|---|---|---|---|
| `Management.Comms` | `GroundNetwork.Comms` | authoring | 33 / 6766 | 7 | E6a |  |
| `Management.GroundStations` | `GroundNetwork.GroundStations` | authoring | 12 / 1792 | 4 | E6a |  |
| `Management.Contacts` | `GroundNetwork.LinkProfiles` | authoring | 20 / 3216 | 3 | E6a |  |
| `Management.PassPredictionJobs` | `GroundNetwork.PassPredictionJobs` | authoring | 2 / 67 | 0 | E6a |  |
| `Management.ProviderAccountDetail` | `GroundNetwork.ProviderAccountDetail` | authoring | 1 / 116 | 1 | E6a |  |
| `Management.ProviderAccountDirectory` | `GroundNetwork.ProviderAccountDirectory` | authoring | 1 / 157 | 0 | E6a |  |
| `Management.ProviderAccountGrants` | `GroundNetwork.ProviderAccountGrants` | authoring | 3 / 561 | 1 | E6a |  |
| `Management.ProviderAccountHistory` | `GroundNetwork.ProviderAccountHistory` | authoring | 1 / 81 | 0 | E6a |  |
| `Management.ProviderAccountWrites` | `GroundNetwork.ProviderAccountWrites` | authoring | 1 / 253 | 0 | E6a |  |
| `Management.ProviderAccounts` | `GroundNetwork.ProviderAccounts` | authoring | 5 / 946 | 1 | E6a |  |
| `Management.ProviderAudit` | `GroundNetwork.ProviderAudit` | authoring | 5 / 708 | 1 | E6a |  |
| `Management.ProviderCredentials` | `GroundNetwork.ProviderCredentials` | authoring | 3 / 632 | 1 | E6a |  |
| `Management.ProviderDeliveryCredentials` | `GroundNetwork.ProviderDeliveryCredentials` | authoring | 7 / 885 | 0 | E6a |  |
| `Management.Providers` | `GroundNetwork.ProviderSetup` | authoring | 5 / 1171 | 3 | E6a |  |
| `Reads.CommsDirectory` | `GroundNetwork.CommsDirectory` | read | 1 / 361 | 0 | E6b |  |
| `Reads.Comms` | `GroundNetwork.CommsViews` | read | 1 / 48 | 0 | E6b |  |
| `Control.DeliveryListeners` | `GroundNetwork.DeliveryListeners` | orchestration | 3 / 462 | 2 | E6b |  |
| `Control.ElementSets` | `GroundNetwork.ElementSets` | orchestration | 8 / 1118 | 2 | E6b |  |
| `Control.Ephemeris` | `GroundNetwork.Ephemeris` | orchestration | 4 / 342 | 0 | E6b |  |
| `Control.EphemerisUploadJobs` | `GroundNetwork.EphemerisUploadJobs` | orchestration | 1 / 52 | 0 | E6b |  |
| `Reads.Ephemeris` | `GroundNetwork.EphemerisViews` | read | 2 / 357 | 1 | E6b |  |
| `Reads.GroundNetworkObservables` | `GroundNetwork.GroundNetworkObservables` | read | 13 / 3642 | 0 | E6b |  |
| `Control.MissionProviders` | `GroundNetwork.MissionProviders` | orchestration | 3 / 574 | 0 | E6b |  |
| `Reads.PassGeometry` | `GroundNetwork.PassGeometry` | read | 1 / 120 | 1 | E6b |  |
| `Control.PassPrediction` | `GroundNetwork.PassPrediction` | orchestration | 12 / 1380 | 3 | E6b |  |
| `Control.ProviderCursors` | `GroundNetwork.ProviderCursors` | orchestration | 3 / 439 | 1 | E6b |  |
| `Reads.ProviderDeliveryGenerations` | `GroundNetwork.ProviderDeliveryGenerations` | read | 1 / 83 | 0 | E6b |  |
| `Reads.ProviderEphemerisAttention` | `GroundNetwork.ProviderEphemerisAttention` | read | 1 / 80 | 0 | E6b |  |
| `Control.ProviderEvents` | `GroundNetwork.ProviderEvents` | orchestration | 10 / 1970 | 4 | E6b |  |
| `Control.ProviderGrants` | `GroundNetwork.ProviderGrants` | orchestration | 2 / 409 | 0 | E6b |  |
| `Control.Providers` | `GroundNetwork.Providers` | orchestration | 23 / 4521 | 11 | E6b |  |
| `Reads.SpacecraftRouteDocument` | `GroundNetwork.SpacecraftRouteDocument` | read | 1 / 23 | 0 | E6b |  |
| `Reads.StationWindowActors` | `GroundNetwork.StationWindowActors` | read | 1 / 53 | 0 | E6b |  |
| `Reads.TransportProviderOptions` | `GroundNetwork.TransportProviderOptions` | read | 1 / 196 | 0 | E6b |  |

### Contacts (`Cadence.Contacts`, 45 features, 136 lib files, 26,332 lines)

| Today | Target | Role | Lib files / lines | Test files | Node | Note |
|---|---|---|---|---|---|---|
| `Reads.ArchiveQuarantineAttention` | `Contacts.ArchiveQuarantineAttention` | read | 1 / 257 | 1 | E7 |  |
| `Reads.AttentionIssue` | `Contacts.AttentionIssue` | read | 1 / 99 | 1 | E7 |  |
| `Reads.AttentionObject` | `Contacts.AttentionObject` | read | 2 / 393 | 0 | E7 |  |
| `Reads.ContactEndingEvents` | `Contacts.ContactEndingEvents` | read | 1 / 68 | 0 | E7 |  |
| `Reads.ContactFindings` | `Contacts.ContactFindings` | read | 1 / 192 | 0 | E7 |  |
| `Reads.ContactObservables` | `Contacts.ContactObservables` | read | 1 / 552 | 0 | E7 |  |
| `Reads.ContactSettlementAttention` | `Contacts.ContactSettlementAttention` | read | 1 / 320 | 1 | E7 |  |
| `Reads.ContactStart` | `Contacts.ContactStart` | read | 1 / 80 | 0 | E7 |  |
| `Reads.ContactStartAttention` | `Contacts.ContactStartAttention` | read | 4 / 561 | 1 | E7 |  |
| `Reads.ContactStations` | `Contacts.ContactStations` | read | 2 / 274 | 0 | E7 |  |
| `Reads.Contacts` | `Contacts.ContactViews` | read | 11 / 1535 | 3 | E7 |  |
| `Reads.EventContacts` | `Contacts.EventContacts` | read | 1 / 107 | 0 | E7 |  |
| `Reads.HandStartedPasses` | `Contacts.HandStartedPasses` | read | 1 / 189 | 0 | E7 |  |
| `Reads.IngressBackpressureAttention` | `Contacts.IngressBackpressureAttention` | read | 1 / 344 | 1 | E7 |  |
| `Reads.JobOutcomeUnknownAttention` | `Contacts.JobOutcomeUnknownAttention` | read | 1 / 230 | 1 | E7 |  |
| `Reads.JobOutcomeWords` | `Contacts.JobOutcomeWords` | read | 1 / 149 | 0 | E7 |  |
| `Reads.ListenerRefusalAttention` | `Contacts.ListenerRefusalAttention` | read | 1 / 278 | 0 | E7 |  |
| `Reads.MissionRuntimeAttention` | `Contacts.MissionRuntimeAttention` | read | 2 / 198 | 1 | E7 | re-homed from mission_runtime |
| `Reads.OffPlanBookingEvents` | `Contacts.OffPlanBookingEvents` | read | 1 / 138 | 1 | E7 |  |
| `Reads.PassContactFields` | `Contacts.PassContactFields` | read | 1 / 246 | 1 | E7 |  |
| `Reads.PassContactRecord` | `Contacts.PassContactRecord` | read | 1 / 225 | 1 | E7 |  |
| `Reads.PassEnders` | `Contacts.PassEnders` | read | 1 / 102 | 0 | E7 |  |
| `Reads.PassIncompleteAtEnd` | `Contacts.PassIncompleteAtEnd` | read | 1 / 48 | 1 | E7 |  |
| `Reads.PassListenerOverlap` | `Contacts.PassListenerOverlap` | read | 1 / 311 | 1 | E7 |  |
| `Reads.PassReleaseAttention` | `Contacts.PassReleaseAttention` | read | 1 / 145 | 0 | E7 |  |
| `Reads.PassReservation` | `Contacts.PassReservation` | read | 1 / 110 | 1 | E7 |  |
| `Reads.PassResolutionAttention` | `Contacts.PassResolutionAttention` | read | 1 / 120 | 0 | E7 |  |
| `Control.PassResultsCloseOut` | `Contacts.PassResultsCloseOut` | orchestration | 1 / 86 | 0 | E7 |  |
| `Reads.PassReview` | `Contacts.PassReview` | read | 1 / 346 | 0 | E7 |  |
| `Management.PassReviewSettings` | `Contacts.PassReviewSettings` | authoring | 3 / 123 | 0 | E7 |  |
| `Reads.PassRow` | `Contacts.PassRow` | read | 1 / 182 | 0 | E7 |  |
| `Reads.PassScidMismatch` | `Contacts.PassScidMismatch` | read | 1 / 91 | 1 | E7 |  |
| `Reads.PassTelemetryStored` | `Contacts.PassTelemetryStored` | read | 1 / 55 | 1 | E7 |  |
| `Reads.Passes` | `Contacts.Passes` | read | 1 / 359 | 1 | E7 |  |
| `Reads.ProviderArchiveAttention` | `Contacts.ProviderArchiveAttention` | read | 1 / 76 | 0 | E7 |  |
| `Reads.ProviderChangeAttention` | `Contacts.ProviderChangeAttention` | read | 1 / 328 | 1 | E7 |  |
| `Reads.ScidMismatchAttention` | `Contacts.ScidMismatchAttention` | read | 2 / 265 | 0 | E7 |  |
| `Reads.ScidMismatchEvents` | `Contacts.ScidMismatchEvents` | read | 1 / 74 | 1 | E7 |  |
| `Reads.StationImpact` | `Contacts.StationImpact` | read | 1 / 77 | 1 | E7 |  |
| `Control.UplinkQualification` | `Contacts.UplinkQualification` | orchestration | 3 / 516 | 1 | E7 |  |
| `Control.UplinkReadiness` | `Contacts.UplinkReadiness` | orchestration | 1 / 245 | 1 | E7 |  |
| `Reads.WatermarkEvents` | `Contacts.WatermarkEvents` | read | 1 / 97 | 0 | E7 | re-homed from data_connections |
| `Reads.WindowCursor` | `Contacts.WindowCursor` | read | 1 / 36 | 0 | E7 |  |
| `Reads.WindowMoveEvents` | `Contacts.WindowMoveEvents` | read | 1 / 110 | 0 | E7 |  |
| `Control.Contacts` | `Contacts.{Bookings,Schedule,Execution,Settlement}` | orchestration | 71 / 15995 | 41 | E7 | split (C1) |

### Contact planning (`Cadence.ContactPlanning`, 23 features, 146 lib files, 31,708 lines)

| Today | Target | Role | Lib files / lines | Test files | Node | Note |
|---|---|---|---|---|---|---|
| `Management.ApprovedPlans` | `ContactPlanning.ApprovedPlans` | authoring | 2 / 223 | 0 | E8 |  |
| `Reads.ContactPlanDays` | `ContactPlanning.ContactPlanDays` | read | 1 / 74 | 0 | E8 |  |
| `Reads.ContactPlanOverview` | `ContactPlanning.ContactPlanOverview` | read | 3 / 554 | 0 | E8 |  |
| `Management.ContactRequirements` | `ContactPlanning.ContactRequirements` | authoring | 30 / 6770 | 5 | E8 |  |
| `Reads.PassBooking` | `ContactPlanning.PassBooking` | read | 1 / 45 | 0 | E8 |  |
| `Reads.PlanAlternatives` | `ContactPlanning.PlanAlternatives` | read | 1 / 135 | 0 | E8 |  |
| `Reads.PlanApproval` | `ContactPlanning.PlanApproval` | read | 1 / 107 | 0 | E8 |  |
| `Reads.PlanCoverageAttention` | `ContactPlanning.PlanCoverageAttention` | read | 1 / 347 | 0 | E8 |  |
| `Reads.PlanHistory` | `ContactPlanning.PlanHistory` | read | 1 / 201 | 0 | E8 |  |
| `Reads.PlanMeasures` | `ContactPlanning.PlanMeasures` | read | 1 / 125 | 1 | E8 |  |
| `Reads.PlanRepairHeader` | `ContactPlanning.PlanRepairHeader` | read | 1 / 40 | 0 | E8 |  |
| `Reads.PlanRounds` | `ContactPlanning.PlanRounds` | read | 1 / 67 | 0 | E8 |  |
| `Management.PlanSupersession` | `ContactPlanning.PlanSupersession` | authoring | 1 / 294 | 0 | E8 |  |
| `Management.PlanUpdates` | `ContactPlanning.PlanUpdates` | authoring | 1 / 66 | 1 | E8 |  |
| `Control.ContactPlanning` | `ContactPlanning.Planner` | orchestration | 40 / 11129 | 13 | E8 |  |
| `Management.PlanningPolicies` | `ContactPlanning.PlanningPolicies` | authoring | 25 / 5357 | 6 | E8 |  |
| `Reads.PlanningSetup` | `ContactPlanning.PlanningSetup` | read | 1 / 162 | 0 | E8 |  |
| `Management.ContactPlanning` | `ContactPlanning.Plans` | authoring | 29 / 5561 | 9 | E8 |  |
| `Reads.RepairDiff` | `ContactPlanning.RepairDiff` | read | 1 / 123 | 1 | E8 |  |
| `Reads.RequirementLabels` | `ContactPlanning.RequirementLabels` | read | 1 / 113 | 1 | E8 |  |
| `Reads.RequirementList` | `ContactPlanning.RequirementList` | read | 1 / 23 | 0 | E8 |  |
| `Management.SkippedPasses` | `ContactPlanning.SkippedPasses` | authoring | 1 / 119 | 0 | E8 |  |
| `Management.StationConflicts` | `ContactPlanning.StationConflicts` | authoring | 1 / 73 | 1 | E8 |  |

### Telemetry & monitoring (`Cadence.Telemetry`, 37 features, 182 lib files, 28,958 lines)

| Today | Target | Role | Lib files / lines | Test files | Node | Note |
|---|---|---|---|---|---|---|
| `Control.Alarms` | `Telemetry.AlarmActions` | orchestration | 2 / 315 | 0 | E9 |  |
| `Reads.AlarmEpisodes` | `Telemetry.AlarmEpisodes` | read | 4 / 527 | 2 | E9 |  |
| `Reads.AlarmEvents` | `Telemetry.AlarmEvents` | read | 1 / 227 | 1 | E9 |  |
| `Reads.AlarmHistory` | `Telemetry.AlarmHistory` | read | 1 / 52 | 0 | E9 |  |
| `Reads.AlarmList` | `Telemetry.AlarmList` | read | 2 / 357 | 0 | E9 |  |
| `Data.Alarms` | `Telemetry.Alarms` | runtime | 11 / 1563 | 6 | E9 |  |
| `Management.PointCatalog` | `Telemetry.DerivedPointIds` | authoring | 1 / 28 | 0 | E9 |  |
| `Reads.DerivedPoints` | `Telemetry.DerivedPoints` | read | 1 / 134 | 1 | E9 |  |
| `Data.DerivedTelemetry` | `Telemetry.DerivedTelemetry` | runtime | 10 / 1631 | 2 | E9 |  |
| `Control.DerivedTelemetry` | `Telemetry.DerivedTelemetryHandoff` | orchestration | 1 / 30 | 0 | E9 |  |
| `Reads.DurableReceiptCache` | `Telemetry.DurableReceiptCache` | read | 1 / 220 | 1 | E9 |  |
| `Reads.LimitBands` | `Telemetry.LimitBands` | read | 2 / 327 | 2 | E9 |  |
| `Reads.Limits` | `Telemetry.LimitViews` | read | 1 / 280 | 0 | E9 |  |
| `Data.Limits` | `Telemetry.Limits` | runtime | 25 / 3878 | 9 | E9 |  |
| `Reads.MonitoredParameters` | `Telemetry.MonitoredParameters` | read | 2 / 204 | 1 | E9 |  |
| `Control.Monitoring` | `Telemetry.Monitoring` | orchestration | 3 / 718 | 1 | E9 |  |
| `Management.PacketBindingInputs` | `Telemetry.PacketBindingInputs` | authoring | 1 / 324 | 0 | E9 |  |
| `Management.PacketBindings` | `Telemetry.PacketBindings` | authoring | 7 / 1661 | 1 | E9 |  |
| `Reads.PointCatalog` | `Telemetry.PointCatalog` | read | 1 / 151 | 1 | E9 |  |
| `Reads.PointConditions` | `Telemetry.PointConditions` | read | 1 / 313 | 1 | E9 |  |
| `Reads.PointHistory` | `Telemetry.PointHistory` | read | 2 / 303 | 2 | E9 |  |
| `Reads.PointInfo` | `Telemetry.PointInfo` | read | 1 / 79 | 0 | E9 |  |
| `Reads.PointLimitState` | `Telemetry.PointLimitState` | read | 1 / 43 | 1 | E9 |  |
| `Reads.PointParameters` | `Telemetry.PointParameters` | read | 1 / 82 | 0 | E9 |  |
| `Reads.PointSearch` | `Telemetry.PointSearch` | read | 1 / 134 | 0 | E9 |  |
| `Data.TelemetryQuery` | `Telemetry.Query` | runtime | 7 / 756 | 1 | E9 |  |
| `Reads.RawObservations` | `Telemetry.RawObservations` | read | 1 / 180 | 0 | E9 |  |
| `Reads.RelayRefusalAttention` | `Telemetry.RelayRefusalAttention` | read | 1 / 110 | 1 | E9 |  |
| `Control.Replay` | `Telemetry.ReplayRuns` | orchestration | 1 / 88 | 0 | E9 | re-homed from mission_runtime |
| `Reads.SampleOrigin` | `Telemetry.SampleOrigin` | read | 1 / 90 | 1 | E9 |  |
| `Data.Semantics` | `Telemetry.Semantics` | runtime | 15 / 1503 | 9 | E9 |  |
| `Reads.SpacecraftLive` | `Telemetry.SpacecraftLive` | read | 1 / 110 | 0 | E9 | re-homed from fleet |
| `Data.Telemetry` | `Telemetry.Storage` | runtime | 63 / 10762 | 45 | E9 |  |
| `Management.TelemetryDecom` | `Telemetry.TelemetryDecom` | authoring | 3 / 570 | 1 | E9 |  |
| `Reads.TelemetryLatest` | `Telemetry.TelemetryLatest` | read | 1 / 134 | 0 | E9 |  |
| `Reads.TelemetryObservables` | `Telemetry.TelemetryObservables` | read | 3 / 813 | 0 | E9 |  |
| `Reads.Telemetry` | `Telemetry.TelemetryViews` | read | 1 / 261 | 2 | E9 |  |

### Commanding (`Cadence.Commanding`, 19 features, 109 lib files, 20,221 lines)

| Today | Target | Role | Lib files / lines | Test files | Node | Note |
|---|---|---|---|---|---|---|
| `Reads.CommandCatalog` | `Commanding.CommandCatalog` | read | 1 / 295 | 1 | E10 |  |
| `Reads.CommandCounts` | `Commanding.CommandCounts` | read | 1 / 38 | 1 | E10 |  |
| `Reads.CommandEndpoints` | `Commanding.CommandEndpoints` | read | 1 / 48 | 0 | E10 |  |
| `Reads.CommandGroups` | `Commanding.CommandGroupViews` | read | 12 / 1698 | 7 | E10 |  |
| `Control.CommandGroups` | `Commanding.CommandGroups` | orchestration | 10 / 1857 | 7 | E10 |  |
| `Reads.CommandObservables` | `Commanding.CommandObservables` | read | 1 / 335 | 0 | E10 |  |
| `Reads.CommandPreflight` | `Commanding.CommandPreflight` | read | 3 / 736 | 3 | E10 |  |
| `Reads.CommandRequestHistory` | `Commanding.CommandRequestHistory` | read | 3 / 541 | 1 | E10 |  |
| `Reads.Commands` | `Commanding.Commands` | read | 2 / 515 | 2 | E10 |  |
| `Reads.ExpiredGroupAttention` | `Commanding.ExpiredGroupAttention` | read | 1 / 150 | 1 | E10 |  |
| `Reads.PassUplink` | `Commanding.PassUplink` | read | 1 / 285 | 0 | E10 | re-homed from contacts |
| `Control.Commanding` | `Commanding.Queue` | orchestration | 53 / 10032 | 34 | E10 |  |
| `Management.Commanding` | `Commanding.Requests` | authoring | 8 / 965 | 6 | E10 |  |
| `Control.RuntimeFactConsumer` | `Commanding.RuntimeFactConsumer` | orchestration | 1 / 80 | 0 | E10 | re-homed from mission_runtime |
| `Reads.SpacecraftUplink` | `Commanding.SpacecraftUplink` | read | 1 / 282 | 0 | E10 |  |
| `Data.Commanding` | `Commanding.Uplink` | runtime | 6 / 1676 | 3 | E10 |  |
| `Reads.UplinkBlockedAttention` | `Commanding.UplinkBlockedAttention` | read | 1 / 109 | 0 | E10 |  |
| `Reads.UplinkContacts` | `Commanding.UplinkContacts` | read | 1 / 134 | 0 | E10 |  |
| `Reads.VerifierSeries` | `Commanding.VerifierSeries` | read | 2 / 445 | 1 | E10 |  |

### Workspace (`Cadence.Workspace`, 31 features, 290 lib files, 64,059 lines)

| Today | Target | Role | Lib files / lines | Test files | Node | Note |
|---|---|---|---|---|---|---|
| `Management.Dashboards` | `Workspace.DashboardDefinitions` | authoring | 72 / 13499 | 21 | E11a |  |
| `Reads.Dashboards` | `Workspace.Dashboards` | read | 132 / 38209 | 112 | E11a |  |
| `Reads.OperationalEvidence` | `Workspace.OperationalEvidence` | read | 1 / 346 | 0 | E11a |  |
| `Reads.OperationalIntervals` | `Workspace.OperationalIntervals` | read | 10 / 1665 | 7 | E11a |  |
| `Reads.SourceTelemetry` | `Workspace.SourceTelemetry` | read | 5 / 500 | 2 | E11a |  |
| `Reads.Administration` | `Workspace.Administration` | read | 5 / 420 | 1 | E11b |  |
| `Reads.Application` | `Workspace.Application` | read | 1 / 37 | 0 | E11b |  |
| `Reads.ChangeSetOutcome` | `Workspace.ChangeSetOutcome` | read | 1 / 107 | 0 | E11b | re-homed from fleet |
| `Reads.Composition` | `Workspace.Composition` | read | 1 / 258 | 0 | E11b |  |
| `Reads.ConsoleSample` | `Workspace.ConsoleSample` | read | 1 / 182 | 0 | E11b |  |
| `Reads.EventDensity` | `Workspace.EventDensity` | read | 1 / 96 | 1 | E11b |  |
| `Reads.EventLog` | `Workspace.EventLog` | read | 6 / 689 | 0 | E11b |  |
| `Reads.EventSentences` | `Workspace.EventSentences` | read | 1 / 358 | 1 | E11b |  |
| `Reads.FactConsumers` | `Workspace.FactConsumers` | read | 2 / 115 | 0 | E11b |  |
| `Reads.FleetStatus` | `Workspace.FleetStatus` | read | 3 / 627 | 2 | E11b | re-homed from telemetry |
| `Reads.MissionEvents` | `Workspace.MissionEvents` | read | 6 / 1390 | 1 | E11b |  |
| `Reads.MissionHealthSampler` | `Workspace.MissionHealthSampler` | read | 1 / 303 | 1 | E11b |  |
| `Reads.MissionTimeline` | `Workspace.MissionTimeline` | read | 1 / 304 | 1 | E11b |  |
| `Reads.OpsCounts` | `Workspace.OpsCounts` | read | 1 / 102 | 0 | E11b |  |
| `Reads.OrganizationAudit` | `Workspace.OrganizationAudit` | read | 24 / 2020 | 3 | E11b |  |
| `Reads.OrganizationMissions` | `Workspace.OrganizationMissions` | read | 1 / 35 | 0 | E11b |  |
| `Control.PlatformBindings` | `Workspace.PlatformBindings` | orchestration | 1 / 316 | 0 | E11b | re-homed from data_connections |
| `Reads.ProfileDetail` | `Workspace.ProfileDetail` | read | 1 / 180 | 0 | E11b | re-homed from fleet |
| `Reads.ProfileRouting` | `Workspace.ProfileRouting` | read | 1 / 188 | 0 | E11b | re-homed from fleet |
| `Reads.Readiness` | `Workspace.Readiness` | read | 3 / 711 | 2 | E11b |  |
| `Management.Settings` | `Workspace.Settings` | authoring | 3 / 423 | 0 | E11b |  |
| `Reads.SpacecraftConfig` | `Workspace.SpacecraftConfig` | read | 1 / 251 | 1 | E11b | re-homed from fleet |
| `Reads.SpacecraftDetail` | `Workspace.SpacecraftDetail` | read | 1 / 224 | 1 | E11b | re-homed from fleet |
| `Reads.SpacecraftDirectory` | `Workspace.SpacecraftDirectory` | read | 1 / 206 | 1 | E11b | re-homed from fleet |
| `Reads.SpacecraftPasses` | `Workspace.SpacecraftPasses` | read | 1 / 202 | 1 | E11b | re-homed from contacts |
| `Reads.Supervisor` | `Workspace.Supervisor` | read | 1 / 96 | 0 | E11b |  |

### Platform (52)

47 features stay `Cadence.Platform.*` in `cadence_platform` unchanged (not repeated here; `Platform.Attention` leaves in E2). 5 come in from the plane apps in X1:

| Today | Target | Role | Lib files / lines | Test files | Node | Note |
|---|---|---|---|---|---|---|
| `Management.Accountability` | `Platform.Accountability` | authoring | 1 / 192 | 0 | X1 |  |
| `Management.Extensions` | `Platform.Extensions` | authoring | 13 / 827 | 3 | X1 |  |
| `Reads.PendingInvitations` | `Platform.PendingInvitations` | read | 1 / 58 | 0 | X1 |  |
| `Reads.PlatformDirectory` | `Platform.PlatformDirectory` | read | 1 / 207 | 0 | X1 |  |
| `Reads.UserMemberships` | `Platform.UserMemberships` | read | 1 / 42 | 0 | X1 |  |

### Dissolved wiring (4)

These four are split by W1 into the per-area `Supervisor`, `Composition` and `ProcessNamespace` of section 4 and the module disappears; their map entries are `{:wiring, :orchestration, :dissolve}` meanwhile.

| Today | Target | Role | Lib files / lines | Test files | Node | Note |
|---|---|---|---|---|---|---|
| `Control.Application` | `(dissolved by W1)` | orchestration | 1 / 59 | 0 | W1 |  |
| `Control.Composition` | `(dissolved by W1)` | orchestration | 1 / 183 | 0 | W1 |  |
| `Control.ProcessNamespace` | `(dissolved by W1)` | orchestration | 1 / 60 | 0 | W1 |  |
| `Control.Supervisor` | `(dissolved by W1)` | orchestration | 1 / 265 | 0 | W1 |  |

### Features that do not exist today (created before or during extraction)

| Feature or module | Area | Created by |
|---|---|---|
| `Contribution.*` (package `cadence_contributions`): dashboard `Kind` and value types, event and audit contracts, settings section contracts, `RuntimeActivityOutcomes` | library | D1 |
| `Platform.OperationalEvents.Intervals.*` (the interval core of `Reads.OperationalIntervals`) | platform | D1 |
| `Fleet.Application`, `Fleet.Supervisor`, `Fleet.Composition`, `Fleet.ProcessNamespace`; `Fleet.MissionControl.Contracts.MissionProcess` | fleet | W1 |
| `GroundNetwork.Application`, `.Supervisor`, `.Composition`; `GroundNetwork.DeliveryListeners.MissionProcess` | ground_network | W1 |
| `Contacts.Application`, `.Supervisor`, `.Composition`, `.ProcessNamespace`; `Contacts.Schedule.MissionProcess` | contacts | W1 |
| `Commanding.Application`, `.Supervisor`, `.Composition` (`Commanding.ProcessNamespace` extends the existing one) | commanding | W1 |
| `DataConnections.Application`, `.Supervisor`; `DataConnections.Contracts.SwitchGuard` | data_connections | W1, G1a |
| `Telemetry.Application`; `Models.Application` | telemetry, models | E9, E3 (from `Reads.Application`) |
| `Contacts.Bookings`, `Contacts.Schedule`, `Contacts.Execution`, `Contacts.Settlement` | contacts | C1 (in place as `Control.Bookings` ...) |
| `Contacts.Contracts.PassContribution` (and `Commanding`, `ContactPlanning` implementations) | contacts | C1 |
| `Fleet.ModelBindings`, `Fleet.ModelRevisionDecisions`, `Models.PacketDefinitions` | fleet, models | F1a |
| `Telemetry.Probes`, `Telemetry.DerivedTelemetryKind` (moved modules) | telemetry | G1a, F1b |
| `GroundNetwork.Providers.Contracts.GrantRevocationListener`, `...ProviderEvents.Contracts.ReservationListener`, `...MissionProviders.Contracts.ArchiveListener` | ground_network | G1b |
| `Attention.Issues.Builder` | attention | E2 |
| `<Area>.AuditSources` (Fleet, Models, Contacts, ContactPlanning, Commanding, Telemetry, DataConnections, GroundNetwork) | each | the area's E node |


## 4. The wiring modules (`Application`, `Supervisor`, `Composition`, `ProcessNamespace`)

Homes of the mission-runtime plumbing that lives in Control today (the brief's list):

| Today | Home | Why |
|---|---|---|
| `Control.Missions` (reconciler, per-mission tree, recovery, gauges, status) | `Fleet.MissionControl` | it reconciles Fleet's desired generation (re-home, section 2.4) |
| `Control.ScidRoutes` | `Fleet.ScidRoutes` | resolves Fleet's source endpoints into routes it pushes down (AM1) |
| `Control.DeliveryListeners` | `GroundNetwork.DeliveryListeners` (+ `MissionProcess`) | ADR "delivery listeners" are Ground network |
| `Control.PassResultsCloseOut` | `Contacts.PassResultsCloseOut` | settlement's minute sweep; started by `Contacts.Supervisor` |
| `Control.RuntimeFactConsumer` | `Commanding.RuntimeFactConsumer` | it only evaluates command verifiers |
| `Control.Replay` | `Telemetry.ReplayRuns` | resolves governed binding sets and routes for a replay; the engine is `MissionRuntime.Replay` |
| `Control.Ingress` | `Fleet.Ingress` | hands source-endpoint evidence to the runtime (AM1) |
| `Control.Supervisor`, `Composition`, `ProcessNamespace`, `Application` | split per area (below) | they start every area's processes |

AM1 filed them under mission_runtime or workspace, and they produce 13 of the 112 edges because each starts
processes of several areas. They do not move as they are. Each process goes to the app of the area that owns
it; the layer wiring modules shrink as the carve-out (W1) lands and disappear at E12.

**Control** (`Control.Application`, `Control.Supervisor`, `Control.Composition`, `Control.ProcessNamespace`;
total 567 lines) becomes, in W1, one supervisor feature per area **inside `cadence_control`** (so the E nodes
that follow only move files), then each moves with its area:

| Process today (in `Control.Supervisor` unless noted) | Owner | Starts under |
|---|---|---|
| `Registry` of the mission control tree, the `mission_supervisor` DynamicSupervisor (with the mission runtime options as `extra_arguments`) | Fleet | `Fleet.Supervisor` (`Fleet.ProcessNamespace`: registry, mission supervisor, recovery name) |
| `Missions.Recovery` | Fleet | child spec given by `Fleet.MissionControl`, started by the **root** after every area app (D-6) |
| per mission: `ScidRoutes.Reconciler`, `Missions.Reconciler` | Fleet | `Fleet.MissionControl.MissionRuntime` (the per-mission supervisor) |
| per mission: `DeliveryListeners` | Ground network | `GroundNetwork.DeliveryListeners.MissionProcess`, registered in `:mission_processes` |
| per mission: `Contacts.Scheduler` | Contacts | `Contacts.Schedule.MissionProcess`, registered in `:mission_processes` |
| `ContactSettler` DynamicSupervisor | Contacts | `Contacts.Supervisor` |
| `Contacts.Scheduler` (global safety), `ProviderReservationReconciler`, `UplinkQualification`, `PassResultsCloseOut` | Contacts | `Contacts.Supervisor` |
| `Commanding.DispatchSupervisor`, `Commanding.VerifierScheduler`, `Commanding.ContactFactConsumer`, `RuntimeFactConsumer` | Commanding | `Commanding.Supervisor` (`Commanding.ProcessNamespace` gains the two consumer names) |
| `ProviderEvents.IngestionSupervisor` | Ground network | `GroundNetwork.Supervisor` |
| `Control.Application`: `OutboundGuard.validate_config!`, `PassPrediction.Maintenance`, `Providers.EphemerisUploads.Retrier` | Ground network | `GroundNetwork.Application` (boot check, then `GroundNetwork.Supervisor`) |
| `DataSources.ProbeScheduler` | Data connections | `DataConnections.Supervisor` |
| `Control.Composition` (14 fields) | per area | one `Composition` per area, only the fields it owns; `new!/1` and `from_application/1` keep their shape |

**Data** (`Data.Application`, `Supervisor`, `Composition`, `ProcessNamespace`) moves whole to
`MissionRuntime.*`: after S3 it names no other area (the plug-ins' children come through
`Plugins.children/2`). **Reads** (`Reads.Application`, `Supervisor`, `Composition`) become `Workspace.*`
and give up the three caches they start: `DurableReceiptCache` and `PointParameters` go to
`Telemetry.Application`, `RevisionPlans` to `Models.Application` (E9 and E3 carve them). Their
`Composition` field for the Data telemetry policies becomes a Workspace read of
`Telemetry.Storage.composed_policies/1`.

The **root** keeps `Cadence.Application` and `Cadence.RootComposition` (and `ExtensionCatalog`, `Smoke.*`,
Mix tasks):

- `RootComposition` is a struct with one field per area that owns processes, built in dependency order, each
  with `new!/1` and `from_application/1` (the test entry points do not change): `platform`, `mission_runtime`,
  `fleet`, `data_connections`, `ground_network`, `contacts`, `commanding`, `workspace`. It passes down the three
  values it passes today: the event bus (Platform to all), the runtime process namespace and the uplink session
  policy (Mission runtime to Fleet, Contacts, Commanding), and the telemetry policies (to Workspace).
- `RootComposition.job_handlers/0` merges `config :cadence_<area>, :job_handlers` over the app list of section
  2.3 (the four `@layer_job_handler_keys` become one per area that declares handlers: Models, Data connections, Ground network, Contacts, Telemetry, Workspace).
- `Cadence.Application` starts the job supervisor, Platform's retention children, the drain hook and
  `Fleet`'s recovery, then runs `initialize_after_start` (default managed sources through
  `DataConnections`, environment admin). The `ManagedQuestDBProvisioningJobs` / `TSDBBackendLifecycleJobs`
  policy capture moves into `DataConnections` (`job_handlers/1`); the root no longer names them.
- **Drain.** Today the drain callback terminates the Control root, then `Runtime.drain`. It becomes: terminate
  the area supervisors in reverse start order (`Commanding`, `Contacts`, `GroundNetwork`, `DataConnections`,
  `Fleet`'s mission supervisor; Workspace and Models are not drained, as Reads is not today), each
  `Supervisor.terminate_child` waiting, then `MissionRuntime.Runtime.drain`. Every area app exposes
  `Cadence.<Area>.Supervisor.name/0`; the list is `RootComposition.drain_order/1`.
- **Start order** is OTP's: section 2.3. It differs from today in exactly these ways, each harmless:
  `Missions.Recovery` starts after every area (it started before the fact consumers and the dispatcher);
  Commanding's consumers and dispatcher start after Ground network and Contacts' processes; Telemetry's caches
  start before Commanding. None depends on anything above its area.

### The `MissionProcess` contract (W1, D-6)

Fleet's per-mission supervisor starts, in order, `ScidRoutes.Reconciler`, `Missions.Reconciler`, then the
registered mission processes in registration order (today's order: delivery listeners, then the contact
scheduler). Behaviour `Cadence.Fleet.MissionControl.Contracts.MissionProcess`:

```text
key() :: atom                                   # :delivery_listeners | :contact_scheduler
child_spec(mission_id, ctx) :: Supervisor.child_spec() | nil     # ctx: process namespaces, the area's options
await_settled(ctx, mission_id) :: {:ok, term} | {:error, term}   # MissionControl.await_settled/2 keeps its result map:
                                                                 # %{status: :settled, reconciler: ..., contact_scheduler: ...}
```

`config :cadence_fleet, :mission_processes, [GroundNetwork.DeliveryListeners.MissionProcess,
Contacts.Schedule.MissionProcess]` is set in the root composition block. The existing options (`:start_contact_scheduler?`,
`:contact_scheduler_opts`, `:delivery_listener_opts`) are the plug-ins' `ctx`; tests that start a mission runtime
pass them the same way. This removes the three `Control.Missions -> Contacts/DeliveryListeners` edges.

## 5. App layout

### 5.1 `mix.exs` per area app

Each area app is a copy of `cadence_control`'s shape: `app: :cadence_<area>`, `workspace: [tags: [{:layer, :area}, {:area, :<area>}], affected_by: ["../../mix.exs", "../../.workspace.exs"]]`,
`elixirc_paths(:test) = ["lib", "test/support"]`, `deps` = the packages it needs, `{:cadence_<dep>, path: "../cadence_<dep>", env: Mix.env()}` for each area of its row in section 2.3, and
`ecto_sql`, `jason`, `phoenix_pubsub`, `postgrex`, `req`, `libcluster`, `gproc` (override) as the plane apps have them
(an E node trims the third-party list to what compiles). Aliases: `db.setup.test` and `test: [&run_tests/1]` as in
the plane apps. `application/0`: `mod: {Cadence.<Area>.Application, []}` for areas with processes (Mission
runtime, Models, Fleet, Data connections, Ground network, Contacts, Telemetry, Commanding, Workspace);
Attention and Contact planning declare no `mod`.

Packages per app, from what the area's modules reference today (indicative; the E node trims by compile):
`mission_runtime` boundary, capabilities, catalog, flight_types, semantics, ccsds; `models` catalog, xtce,
flight_types; `fleet` catalog, capabilities, flight_types; `data_connections` flight_types; `ground_network`
sgp4, flight_types, ccsds; `contacts` flight_types; `contact_planning` flight_types;
`telemetry` semantics, capabilities, flight_types, ccsds, catalog; `commanding` ccsds, catalog, capabilities,
flight_types; `workspace` flight_types, catalog, semantics.

`.workspace.exs`: one new tag family. `{:layer, :area}` joins the allowed layers; one `EnforceBoundaries`
check per area (generated from section 2.3, allowed tags `{:area, dep}`, `{:layer, :platform}`, `{:layer, :foundation}`);
the existing plane checks gain `{:layer, :area}` among their allowed tags and no area check allows a plane app.
`:composition` and `:application` allow every area. Deleted with E12: the plane checks.

### 5.2 Config namespaces

`config :cadence_<area>` in `apps/cadence_<area>/config/layer.exs`, imported once, in dependency order, by
`apps/<app>/config/config.exs` (Platform's, then upstream areas' `layer.exs`, then its own) and by the root's,
web's and simulator's chains (every `layer.exs` in the order of section 2.3, then the composition block). An
area's `layer.exs` may name only modules of its own area or of an area it may depend on; **a registration
that names a downstream module lives in the root's composition block** (today's DEC-SP-4 rule, unchanged). Each
area's `test.exs` registers the doubles for the registrations its app cannot see (the pattern of Control's
`test.exs`, `Data.TestPorts`, `Management.TestPorts`). Section 7 lists every key.

### 5.3 Supervision per app

| App | Application callback and supervisor | Starts |
|---|---|---|
| `cadence_platform` | `Platform.Application`, `Platform.Supervisor` (unchanged) | the shared processes |
| `cadence_mission_runtime` | `MissionRuntime.Application` -> `MissionRuntime.Supervisor` (today's `Data.Supervisor`) | plug-in node children, `SemanticSnapshotNotifier`, TCP connection-state supervisor, runtime root, retention sweepers, plug-in maintenance |
| `cadence_models` | `Models.Application` | `RevisionPlans` cache |
| `cadence_fleet` | `Fleet.Application` -> `Fleet.Supervisor` | `Registry`, mission supervisor (recovery is the root's) |
| `cadence_data_connections` | `DataConnections.Application` -> `DataConnections.Supervisor` | probe scheduler (if enabled) |
| `cadence_ground_network` | `GroundNetwork.Application` -> `GroundNetwork.Supervisor` | outbound allowlist check, event-ingestion supervisor, pass-prediction maintenance, ephemeris retrier |
| `cadence_contacts` | `Contacts.Application` -> `Contacts.Supervisor` | settler supervisor, global scheduler, reservation reconciler, uplink qualification, pass-results close-out |
| `cadence_telemetry` | `Telemetry.Application` | `DurableReceiptCache`, `PointParameters` (its runtime plug-ins start under Mission runtime) |
| `cadence_commanding` | `Commanding.Application` -> `Commanding.Supervisor` | dispatch supervisor, verifier scheduler, the two fact consumers |
| `cadence_workspace` | `Workspace.Application` -> `Workspace.Supervisor`, `Workspace.Dashboards.Supervisor` | fact consumers, mission-health sampler children, dashboards cache, breaker |
| `cadence_attention`, `cadence_contact_planning` | none | |
| `cadence` (root) | `Cadence.Application` | job supervisor, Platform retention, drain hook, `Fleet` recovery, post-start steps |

### 5.4 Boot tests

Each area app has `test/cadence/<area>/boot_test.exs` (as `Cadence.Control.BootTest`): the app starts with the
apps it depends on and none above it, and its own processes are up while no higher area's supervisor is.
`plane_test/<area>/` holds the no-start tests that move with their features (today `plane_test/data` (10 files),
`plane_test/control` (1), plus the runtime tests run with `--no-start`; the file lists are in
`plane_test_paths/1` in the root `mix.exs`, and they move with the move tool because the paths are text).
`mix test.planes` runs every area's boot test and its `plane_test`.

### 5.5 Mix tasks and aliases

The root `mix.exs`: `@app_layers` and `@no_start_layers` become one list `@area_apps` (name, app, no-start
paths); `test.<area>` is generated for each; `child_path/1` and `@child_apps` are generated from it;
`format.all` and `precommit.checks` use it. `scripts/gate` loops over `apps/*` instead of the five names;
`.github/workflows/ci.yml` lines 120 to 127 and 343 to 358 get the apps (the CI node, DAG 29, finishes the
matrix). `Mix.Tasks.Cadence.Db.Migrate` and `Repo.migration_paths/0` change in X1 (section 5.8).

### 5.6 Test support

`test/support` belongs to the app that owns what it fixtures; downstream apps get it because
`{:cadence_<dep>, env: Mix.env()}` compiles the dep's `test/support` in the test environment (as today). A
support module that references two incomparable areas lives in the lowest app that compiles it
(`check_test_homes`). Appendix C proposes the home of all 75 support modules of the five layer apps. The
shared `test/support/content_basis_canary.exs` is required by every `test_helper.exs` as today.

### 5.7 The test homes check

`scripts/architecture/check_test_homes.exs` computes "the lowest app that can compile it" from a fixed order
`platform < management, data < control < reads < root`. It becomes a partial order generated from section 2.3:
`join(homes)` is the lowest area that depends (transitively) on every home in the set, `workspace` for
incomparable pairs (for example telemetry with ground network), `root` for composition. The plane apps keep their
old positions below `workspace`. Each E node runs it in the new app and in every app it shrank; `unplaced`,
`too_low` and `too_high` stay blocking. This is X1 work.

### 5.8 Database during the transition (D-5)

Tables stay in `platform`, `management`, `data`, `control`, `reads` until the DB node; the five baselines are in
the plane apps' `priv/repo/<layer>/`. `Repo.migration_paths/0` finds them by app, and a test run of an extracted
app has no plane app. Options:

- *A. DB before E.* One schema and one baseline per area first (the table owners are known from the map), then
  every E node moves code only. Rejected: DB is an L node that rewrites 219 tables' prefixes and every raw SQL
  string; running it before the code moves doubles the surface of every later E node and loses the cheap
  rollback of "code moved, schema did not".
- *B. Baselines in Platform (recommended).* X1 `git mv`s the four baseline directories (`management`, `data`,
  `control`, `reads`, with the two post-baseline migrations `20261217000801` and `20261217000901`) into
  `apps/cadence_platform/priv/repo/` beside Platform's own, `migration_paths/0` reads only Platform's priv, and
  `scripts/db/*` paths follow. Every app's test database is then the full one. `config/test_partition.exs`
  names it `cadence_test_<app>_<p>` for area apps (`full` for root, web and simulator; plane apps keep their
  names, with the full content). Cost: an area test can no longer fail for touching a table of a layer
  above; `SqlTables` (SQL strings) and the schema-module rule (section 11) cover it. The DB node regenerates
  per-area baselines in each area app, restores the per-app stacks (an area's DB holds its own schema and its
  upstream areas'), and deletes the Platform copies.
- *C. Source-tree paths.* `migration_paths/0` reading other apps' source directories from the repository root.
  Rejected: a release would not find them and it hides the dependency.

Migration versions: X1 and later nodes use their own range (`2026121700NN`, NN the node number); the moved files
keep their versions.


## 6. Registrations and ports (everything `RootComposition` and the root config wire today)

**Every registered list that exists today**, who defines it, who implements it, where the line lives afterwards.
"Root block" is `apps/cadence/config/config.exs` (and the web and simulator chains that import it): a list that
names a downstream module is set there only.

| Key today | Reads (defines) | Implementations today | After (key, owner namespace) | Order matters |
|---|---|---|---|---|
| `:cadence_{management,data,control,reads}, :job_handlers` (maps, 4 keys) | `RootComposition.job_handlers/0` -> `Platform.Jobs.Runner` | catalog import (Models); six telemetry and limit jobs (Telemetry); schedule operation (Contacts); replay (Telemetry); provisioning and TSDB lifecycle (Data connections); pass prediction, ephemeris upload (Ground network); mission-event rebuild (Workspace) | one key per area app, `config :cadence_<area>, :job_handlers`, merged in section 2.3 order | no (a type is declared once) |
| `:cadence_data, :runtime_plugins` | `MissionRuntime.Runtime.Plugins` | `Capabilities.BuiltIns`, `Telemetry.Storage.Runtime.Plugin`, `DataConnections.SourceWatermarks.Runtime.Plugin`, `Telemetry.Semantics.Runtime.Plugin`, `Commanding.Uplink.Runtime.Plugin` | `:cadence_mission_runtime, :runtime_plugins`, root block (default: the built-ins) | **yes**: sink order (storage, watermarks, semantics; DEC-S3-4) |
| `:cadence_management, :activation_participants` | `Fleet.ActivationParticipants` | `GroundNetwork.Comms.ActivationParticipant`, `Fleet.ChangeSets.FleetParticipant`, `Contacts.Schedule.ActivationParticipant`, `Commanding.Queue.ActivationParticipant`, `Telemetry.Monitoring.ActivationParticipant` | `:cadence_fleet`, root block | **yes** (HOLD order, DEC-S1-2) |
| `:cadence_management, :spacecraft_archive_listeners` | `Fleet.Spacecraft.ArchiveListeners` | `GroundNetwork.PassPredictionJobs.SpacecraftArchiveListener` | `:cadence_fleet`, root block (today it sits in Management's `layer.exs`, naming a downstream module) | no |
| `:cadence_management, :application_definitions` | `Fleet.Applications.Registry` | `Telemetry.TelemetryDecom` | `:cadence_fleet`, root block | yes (decom before CFDP) |
| `:cadence_management, :application_input_sources` | `Fleet.ApplicationInputs` | `Telemetry.PacketBindingInputs` | `:cadence_fleet`, root block | yes (basis digest) |
| `:cadence_management, :settings_sections` | `Workspace.Settings` (the contract `SettingsSectionSource` and `SettingsSectionDefinition` move to the contributions package, D1) | `Fleet.ActivationPolicy.SettingsSections`, `Contacts.PassReviewSettings.SettingsSections`, `Fleet.ConfigurationSettings.SettingsSections` | `:cadence_workspace`, root block | yes (listing order) |
| `:cadence_control, :booking_outcome_listeners` | `Contacts.Bookings` (`BookingOutcomes`) | `ContactPlanning.Planner.BookingOutcomeListener` | `:cadence_contacts`, root block. **Not set in dev or prod today** (BUG-X0-1) | no |
| `:cadence_control, :generation_observers` | `Fleet.MissionControl.GenerationObservers` | `Telemetry.AlarmActions.GenerationObserver` | `:cadence_fleet`, root block | no |
| (new) `:cadence_fleet, :mission_processes` | `Fleet.MissionControl` | `GroundNetwork.DeliveryListeners.MissionProcess`, `Contacts.Schedule.MissionProcess` | `:cadence_fleet`, root block | yes (delivery listeners, then scheduler) |
| `:cadence_platform, :attention_sources` (26), `:attention_actors` (3), `:attention_directory` | `Attention.Issues` | the area `*Attention` and `QueueSource` modules; the `AttentionActions` of Contacts and Commanding; `Workspace.FleetStatus.Members` | `:cadence_attention`, root block; each source module moves with its area | no (merge sorts) |
| `:cadence_platform, :operational_event_vocabularies` (12) | `Platform.OperationalEvents` | the `Contracts.OperationalEvents` of Mission runtime (3), Data connections (2), Fleet, Models, Contacts, Ground network, Telemetry, Workspace | unchanged key; names renamed by the tool | yes (retention walk order) |
| `:cadence_platform, :extension_ports` | `Platform.ExtensionPorts` | `Cadence.ExtensionCatalog` (root) | unchanged | |
| `:cadence_reads, :operational_observable_kinds` (10) | `Workspace.Dashboards.Sources.OperationalObservables.Kinds` (the `Kind` contract moves to the package, D1) | kinds of Telemetry (2), Contacts (1), Ground network (5), Commanding (1), Mission runtime (1) | `:cadence_workspace`, root block | yes (aggregate frame order) |
| `:cadence_reads, :organization_audit_sources` (15) | `Workspace.OrganizationAudit` (the `Source` contract moves to the package, D1) | seven in Workspace, the others move into `<Area>.AuditSources.*` in their E node | `:cadence_workspace`, root block | yes (merge order) |
| `:cadence_reads, :data_source_adapters` | `Workspace.Dashboards` | dashboard sources (Workspace) and `probe_module: Telemetry...Probe` | `:cadence_workspace`, root block | no |
| `:cadence_data, :uplink_session_policy` | `MissionRuntime.Runtime` | `Contacts.UplinkQualification.Session` | `:cadence_mission_runtime`, root block | |

Capability families, output sinks, plug-in children, retention rules and `compose/2` are callbacks of the
plug-in behaviour (S3), not separate lists: the `:runtime_plugins` row covers them.

**Inversion ports (DEC-SP-4 `Inversion:` doc lines)**: the existing list, and what happens to each.

| Port | Reader | Implementation | Disposition |
|---|---|---|---|
| `:cadence_management, :catalog_revisions`, `:catalog_apids`, `:composition_pins` | Fleet (`SpacecraftProfile`, `SpacecraftOverride`) | Models (`Catalog`, `CatalogApids`, `MissionModels.CompositionPin`) | **deleted at E4**: Fleet may call Models directly. They exist only because both were Management features and `Catalog` referenced `Spacecraft` (that back reference goes in F1a). |
| `:cadence_management, :configuration_generation` | Fleet and Ground network participants | `Fleet.Configuration.Generation` | **deleted at E4** (Fleet reads its own; Ground network may call Fleet) |
| `:cadence_management, :withdrawn_decisions` | `Models.MissionModels.CompositionPin` | `Fleet.ModelPromotion.WithdrawnPins` | **stays**, `:cadence_models`, root block (Models defines, downstream Fleet implements) |
| `:cadence_management, :approval_tightening` | `Fleet.Governance.ApprovalTightening` | `ContactPlanning.PlanningPolicies.GrantSuspension` | **stays**, `:cadence_fleet`, root block |
| `:cadence_management, :derived_point_catalog` | `Management.PointCatalog` (Telemetry) and `Governance.DerivedTelemetryKind` (Fleet) | `Reads.PointCatalog` | `DerivedTelemetryKind` moves to Telemetry in F1b; then the port is Telemetry-internal and is **deleted at E9** |
| `:cadence_management, :provider_delivery_generations` | `ProviderDeliveryCredentials` | `Reads.ProviderDeliveryGenerations` | both Ground network: **deleted at E6** |
| `:cadence_control, :ephemeris_pairs` | `Control.Ephemeris` | `Reads.Ephemeris.Pairs` | both Ground network: **deleted at E6** |
| `:cadence_management, :binding_set_storage_*`, `:provider_delivery_issuer`, `:template_fan_out_limit`, `:activation_governance` | own area | | stay in their area's namespace |


## 7. Config keys: new namespaces

The move tool does not see `Application.get_env(:cadence_management, :key)` atoms; each E node greps for the
old namespace (`rg ':cadence_(management|data|control|reads)'` in `apps`, `config`, `dev`, `scripts`, `docs`,
`.github`) and rewrites by this table. `layer.exs` and `test.exs` of the area carry its keys.

| Namespace (node) | Keys (from) |
|---|---|
| `:cadence_platform` (unchanged) | `event_bus`, `retention`, `secrets`, `otel_*`, `start_background_jobs`, `background_jobs`, `environment_admin`, `extension_ports`, `operational_event_vocabularies`, `data_source_credentials`, `ground_network_credentials`, `provider_local_credentials`, `env_credentials`, `provider_delivery_listener`, `organization_invitation_delivery` |
| `:cadence_mission_runtime` (E1) | from `:cadence_data`: `runtime_plugins`, `runtime_cluster`, `uplink_session_policy`, `ingress_journal`, `ingress_archive`, `ingress_archive_consumer`, `protocol_record_archive`, `relay_handoff`; from `:cadence_reads`: `relay_refusal_open_window_s` |
| `:cadence_attention` (E2) | from `:cadence_platform`: `attention_sources`, `attention_actors`, `attention_directory`; from `:cadence_reads`: `action_queue_failure_lookback_s` (read by two queue sources, so it lives with the contract that has `Source.meta/1`) |
| `:cadence_models` (E3) | from `:cadence_management`: `job_handlers` (`catalog_import_run`), `withdrawn_decisions` |
| `:cadence_fleet` (E4) | from `:cadence_management`: `activation_governance`, `activation_participants`, `spacecraft_archive_listeners`, `application_definitions`, `application_input_sources`, `approval_tightening`, `binding_set_storage_*`; from `:cadence_control`: `generation_observers`, `control_supervisor` (as `mission_control`), `job_handlers` none; new `mission_processes`; deleted: `catalog_revisions`, `catalog_apids`, `composition_pins`, `configuration_generation` |
| `:cadence_data_connections` (E5) | from `:cadence_data`: `data_source_health_events`, `data_source_watermark_events`; from `:cadence_control`: `data_source_probe_scheduler`, `managed_questdb_provisioning`, `tsdb_backend_lifecycle`, `job_handlers`; from `:cadence_reads`: `data_sources` |
| `:cadence_ground_network` (E6) | from `:cadence_control`: `provider_event_ingestion`, `pass_prediction_maintenance`, `ephemeris_upload_retries`, `provider_outbound`, `job_handlers`; from `:cadence_management`: `provider_delivery_issuer`; deleted: `provider_delivery_generations`, `ephemeris_pairs` |
| `:cadence_contacts` (E7) | from `:cadence_control`: `contact_scheduler`, `contact_scheduler_global_safety`, `provider_reservation_reconciler`, `single_booking_max_reach_days`, `opportunity_capability_secret`, `booking_outcome_listeners`, `job_handlers` |
| `:cadence_contact_planning` (E8) | from `:cadence_management`: `template_fan_out_limit` |
| `:cadence_telemetry` (E9) | from `:cadence_data`: `telemetry_current_value_store`, `telemetry_history_store`, `telemetry_observation_retention`, `telemetry_storage`, `job_handlers`; from `:cadence_reads`: `fleet_stale_after_s` (T1 moves `stale_after_s/0`); deleted: `derived_point_catalog` |
| `:cadence_commanding` (E10) | from `:cadence_control`: `command_dispatcher`, `command_verifier_scheduler`, `command_group_bounds`; from `:cadence_reads`: `command_preflight_contact_pages` |
| `:cadence_workspace` (E11) | from `:cadence_reads`: `job_handlers`, `data_source_adapters`, `operational_observable_kinds`, `organization_audit_sources`, `organization_audit_ttl_ms`, `organization_audit_overlap_ms`, `dashboard_runtime_cache`, `dashboard_runtime_invalidation`, `dashboard_source_circuit_breaker`, `dashboard_source_execution`, `dashboard_source_readiness_policy`; from `:cadence_management`: `settings_sections` |

`opportunity_capability_secret` has four writers (control `dev.exs`/`test.exs`, web `runtime.exs`, simulator tests,
`dev/chaos/lab.py` through the env var): E7 re-checks every path S2's report lists.


## 8. The 112 edges: who removes each

Counts are `Architecture areas: 112 cross-area edges, 1 role edge, 1 cycle` on this tree (an edge is one
(source feature, sink feature) pair; the number after it is the referencing file pairs). The codes:

| Code | What removes the edge | Node | Pairs | File pairs |
|---|---|---|---|---|
| RH | The re-homes of section 2.4 (map only) | X0i | 48 | 64 |
| W | Wiring modules (11 pairs: hidden by the `:wiring` pseudo-area until W1 deletes the modules); `Control.Missions -> Contacts/DeliveryListeners` (2) through `MissionProcess` | X0i, W1 | 13 | 19 |
| M1 | Matrix amendment `commanding -> telemetry` | X0i | 6 | 7 |
| M2 | Matrix amendment `contacts -> data_connections` | X0i | 1 | 1 |
| D1 | Dashboard and workspace contribution contracts leave Workspace | D1 | 16 | 89 |
| A1 | Non-contacts attention sources use a generic issue builder (the contacts-flavoured `AttentionIssue` and `AttentionObject` stay in Contacts) | E2 | 4 | 4 |
| F1 | Fleet and Models fix-ups (decom review step, kind schema and labels, source-endpoint references, revision decisions, packet definitions, model bindings, app status providers, revision uses) | F1a (4), F1b (10) | 14 | 17 |
| T1 | Telemetry freshness split; fleet directory for names | T1 | 2 | 3 |
| G | Probe and retention (2): G1a; ground network to Contacts listeners (3): G1b | G1a, G1b | 5 | 6 |
| C1 | Pass contributions (Commanding and Contact planning implement Contacts' `PassContribution`) | C1 | 3 | 3 |

(48 + 13 + 6 + 1 + 16 + 4 + 14 + 2 + 5 + 3 = 112.) The re-homes also bring 7 new pairs (F1 1, T1 3, C1 1, G 1,
M1 1), listed after the table, each with a code. After X0i the checker reports **52 cross-area edges, 1 role edge
and 1 cycle, with 4 wiring features pending** (112 - 66 hidden or allowed + 6 new); each node in the table lowers
it, and when the pre-extraction nodes have landed the only edges left are A1's 4 (E2's own, before any other
area is extracted). The role edge (`Data.Telemetry -> Data.SourceWatermarks`, DEC-S3-6) is E9's: the history
store's write path goes through the sinks.

**Edge ledger** (source -> sink, file pairs, code):

| Source (area) -> sink (area) | Files | Code | How | Node |
|---|---|---|---|---|
| `Reads.ActivationApplyAttention` (fleet) -> `Reads.AttentionIssue` (contacts) | 1 | A1 |  | E2 |
| `Reads.ProviderEphemerisAttention` (ground_network) -> `Reads.AttentionIssue` (contacts) | 1 | A1 |  | E2 |
| `Reads.WithdrawnApprovalAttention` (models) -> `Reads.AttentionIssue` (contacts) | 1 | A1 |  | E2 |
| `Reads.RelayRefusalAttention` (telemetry) -> `Reads.AttentionIssue` (contacts) | 1 | A1 |  | E2 |
| `Reads.Contacts` (contacts) -> `Reads.CommandGroups` (commanding) | 1 | C1 |  | C1 |
| `Reads.PassContactFields` (contacts) -> `Control.Commanding` (commanding) | 1 | C1 |  | C1 |
| `Reads.PassContactFields` (contacts) -> `Reads.PassBooking` (contact_planning) | 1 | C1 |  | C1 |
| `Reads.CommandObservables` (commanding) -> `Management.Dashboards` (workspace) | 1 | D1 |  | D1 |
| `Reads.CommandObservables` (commanding) -> `Reads.Dashboards` (workspace) | 7 | D1 |  | D1 |
| `Reads.ContactObservables` (contacts) -> `Management.Dashboards` (workspace) | 1 | D1 |  | D1 |
| `Reads.ContactObservables` (contacts) -> `Reads.Dashboards` (workspace) | 7 | D1 |  | D1 |
| `Reads.OffPlanBookingEvents` (contacts) -> `Reads.MissionEvents` (workspace) | 1 | D1 |  | D1 |
| `Reads.ConfigRevisionEvents` (fleet) -> `Reads.MissionEvents` (workspace) | 1 | D1 |  | D1 |
| `Reads.GroundNetworkObservables` (ground_network) -> `Management.Dashboards` (workspace) | 6 | D1 |  | D1 |
| `Reads.GroundNetworkObservables` (ground_network) -> `Reads.Dashboards` (workspace) | 39 | D1 |  | D1 |
| `Reads.GroundNetworkObservables` (ground_network) -> `Reads.OperationalIntervals` (workspace) | 5 | D1 |  | D1 |
| `Reads.RuntimeObservables` (mission_runtime) -> `Control.Commanding` (commanding) | 1 | D1 |  | D1 |
| `Reads.RuntimeObservables` (mission_runtime) -> `Management.Dashboards` (workspace) | 1 | D1 |  | D1 |
| `Reads.RuntimeObservables` (mission_runtime) -> `Reads.Dashboards` (workspace) | 6 | D1 |  | D1 |
| `Reads.RawObservations` (telemetry) -> `Reads.Dashboards` (workspace) | 1 | D1 |  | D1 |
| `Reads.TelemetryObservables` (telemetry) -> `Management.Dashboards` (workspace) | 2 | D1 |  | D1 |
| `Reads.TelemetryObservables` (telemetry) -> `Reads.Dashboards` (workspace) | 9 | D1 |  | D1 |
| `Reads.TelemetryObservables` (telemetry) -> `Reads.OperationalIntervals` (workspace) | 1 | D1 |  | D1 |
| `Management.Governance` (fleet) -> `Management.Comms` (ground_network) | 1 | F1 | `Comms.SourceEndpointReferences` moves to Fleet `SourceEndpoints` (endpoints are Fleet's) | F1 |
| `Reads.ConfigKindSchema` (fleet) -> `Management.Comms` (ground_network) | 2 | F1 | kind schema and labels come from the participant contract (`ConfigKind` gains `schema/0`, `label/2`); the console list is assembled in Fleet | F1 |
| `Reads.ConfigKindSchema` (fleet) -> `Management.GroundStations` (ground_network) | 1 | F1 | kind schema and labels come from the participant contract (`ConfigKind` gains `schema/0`, `label/2`); the console list is assembled in Fleet | F1 |
| `Reads.ConfigKindSchema` (fleet) -> `Management.Providers` (ground_network) | 1 | F1 | kind schema and labels come from the participant contract (`ConfigKind` gains `schema/0`, `label/2`); the console list is assembled in Fleet | F1 |
| `Reads.ConfigLabels` (fleet) -> `Management.Comms` (ground_network) | 1 | F1 | kind schema and labels come from the participant contract (`ConfigKind` gains `schema/0`, `label/2`); the console list is assembled in Fleet | F1 |
| `Control.SpacecraftConfiguration` (fleet) -> `Management.TelemetryDecom` (telemetry) | 2 | F1 | the decom binding-set contribution is a telemetry participant step; app status and config come from registered providers | F1 |
| `Reads.AppStatus` (fleet) -> `Management.TelemetryDecom` (telemetry) | 1 | F1 | the decom binding-set contribution is a telemetry participant step; app status and config come from registered providers | F1 |
| `Reads.Applications` (fleet) -> `Management.TelemetryDecom` (telemetry) | 2 | F1 | the decom binding-set contribution is a telemetry participant step; app status and config come from registered providers | F1 |
| `Reads.Spacecraft` (fleet) -> `Management.TelemetryDecom` (telemetry) | 1 | F1 | the decom binding-set contribution is a telemetry participant step; app status and config come from registered providers | F1 |
| `Reads.MissionModelApprovals` (models) -> `Reads.CommandGroups` (commanding) | 1 | F1 | "is this revision still used": Commanding answers through the participant `uses/4` | F1 |
| `Management.Catalog` (models) -> `Management.Spacecraft` (fleet) | 1 | F1 | `Catalog.SpacecraftModelBindings` moves to Fleet (it binds a spacecraft to a model) | F1 |
| `Management.MissionModels` (models) -> `Management.ActivationPolicy` (fleet) | 1 | F1 | revision decisions move to Fleet `ModelPromotion`; governed packet definitions move to Models | F1 |
| `Management.MissionModels` (models) -> `Management.Governance` (fleet) | 1 | F1 | revision decisions move to Fleet `ModelPromotion`; governed packet definitions move to Models | F1 |
| `Management.TelemetryProjection` (models) -> `Management.Governance` (fleet) | 1 | F1 | revision decisions move to Fleet `ModelPromotion`; governed packet definitions move to Models | F1 |
| `Control.MissionProviders` (ground_network) -> `Control.Contacts` (contacts) | 1 | G1 | Ground network defines a listener behaviour (grant revoked, provider event, archive); Contacts registers the implementation | G1 |
| `Control.ProviderEvents` (ground_network) -> `Control.Contacts` (contacts) | 1 | G1 | Ground network defines a listener behaviour (grant revoked, provider event, archive); Contacts registers the implementation | G1 |
| `Control.Providers` (ground_network) -> `Control.Contacts` (contacts) | 1 | G1 | Ground network defines a listener behaviour (grant revoked, provider event, archive); Contacts registers the implementation | G1 |
| `Data.SourceWatermarks` (data_connections) -> `Data.Retention` (mission_runtime) | 1 | G2 | the retention horizon is passed to the plug-in by the engine (`retention_rules` context), not read from `Data.Retention` | G1 |
| `Control.DataSources` (data_connections) -> `Data.Telemetry` (telemetry) | 2 | G2 | `Probes.Telemetry` moves to Telemetry and registers as a probe (DataConnections defines `Probe`) | G1 |
| `Control.Commanding` (commanding) -> `Data.Telemetry` (telemetry) | 1 | M1 |  | X0i |
| `Control.Commanding` (commanding) -> `Data.TelemetryQuery` (telemetry) | 2 | M1 |  | X0i |
| `Reads.CommandCatalog` (commanding) -> `Reads.PointCatalog` (telemetry) | 1 | M1 |  | X0i |
| `Reads.CommandRequestHistory` (commanding) -> `Reads.PointInfo` (telemetry) | 1 | M1 |  | X0i |
| `Reads.VerifierSeries` (commanding) -> `Reads.PointCatalog` (telemetry) | 1 | M1 |  | X0i |
| `Reads.VerifierSeries` (commanding) -> `Reads.Telemetry` (telemetry) | 1 | M1 |  | X0i |
| `Control.Contacts` (contacts) -> `Data.SourceWatermarks` (data_connections) | 1 | M2 |  | X0i |
| `Reads.PassUplink` (contacts) -> `Reads.CommandGroups` (commanding) | 1 | RH | Reads.PassUplink re-homed to commanding | X0i |
| `Reads.PassUplink` (contacts) -> `Reads.UplinkContacts` (commanding) | 1 | RH | Reads.PassUplink re-homed to commanding | X0i |
| `Reads.SpacecraftPasses` (contacts) -> `Reads.CommandGroups` (commanding) | 1 | RH | Reads.SpacecraftPasses re-homed to workspace | X0i |
| `Reads.SpacecraftPasses` (contacts) -> `Management.ContactRequirements` (contact_planning) | 1 | RH | Reads.SpacecraftPasses re-homed to workspace | X0i |
| `Reads.PassTelemetryStored` (contacts) -> `Reads.WatermarkEvents` (data_connections) | 1 | RH | Reads.WatermarkEvents re-homed to contacts | X0i |
| `Control.PlatformBindings` (data_connections) -> `Control.Contacts` (contacts) | 1 | RH | Control.PlatformBindings re-homed to workspace | X0i |
| `Reads.WatermarkEvents` (data_connections) -> `Reads.WindowMoveEvents` (contacts) | 1 | RH | Reads.WatermarkEvents re-homed to contacts | X0i |
| `Control.PlatformBindings` (data_connections) -> `Management.GroundStations` (ground_network) | 2 | RH | Control.PlatformBindings re-homed to workspace | X0i |
| `Reads.ChangeSetOutcome` (fleet) -> `Management.Comms` (ground_network) | 2 | RH | Reads.ChangeSetOutcome re-homed to workspace | X0i |
| `Reads.ProfileRouting` (fleet) -> `Management.Comms` (ground_network) | 1 | RH | Reads.ProfileRouting re-homed to workspace | X0i |
| `Reads.ProfileRouting` (fleet) -> `Management.GroundStations` (ground_network) | 1 | RH | Reads.ProfileRouting re-homed to workspace | X0i |
| `Reads.SpacecraftConfig` (fleet) -> `Management.Comms` (ground_network) | 1 | RH | Reads.SpacecraftConfig re-homed to workspace | X0i |
| `Reads.SpacecraftConfig` (fleet) -> `Management.GroundStations` (ground_network) | 2 | RH | Reads.SpacecraftConfig re-homed to workspace | X0i |
| `Reads.SpacecraftDetail` (fleet) -> `Management.Comms` (ground_network) | 2 | RH | Reads.SpacecraftDetail re-homed to workspace | X0i |
| `Reads.SpacecraftDetail` (fleet) -> `Management.GroundStations` (ground_network) | 1 | RH | Reads.SpacecraftDetail re-homed to workspace | X0i |
| `Reads.SpacecraftDirectory` (fleet) -> `Management.Comms` (ground_network) | 1 | RH | Reads.SpacecraftDirectory re-homed to workspace | X0i |
| `Reads.SpacecraftDetail` (fleet) -> `Reads.FleetStatus` (telemetry) | 1 | RH | Reads.SpacecraftDetail re-homed to workspace; Reads.FleetStatus re-homed to workspace | X0i |
| `Reads.SpacecraftDirectory` (fleet) -> `Reads.FleetStatus` (telemetry) | 1 | RH | Reads.SpacecraftDirectory re-homed to workspace; Reads.FleetStatus re-homed to workspace | X0i |
| `Reads.SpacecraftLive` (fleet) -> `Reads.PointCatalog` (telemetry) | 1 | RH | Reads.SpacecraftLive re-homed to telemetry | X0i |
| `Reads.SpacecraftLive` (fleet) -> `Reads.PointLimitState` (telemetry) | 1 | RH | Reads.SpacecraftLive re-homed to telemetry | X0i |
| `Reads.SpacecraftLive` (fleet) -> `Reads.Telemetry` (telemetry) | 1 | RH | Reads.SpacecraftLive re-homed to telemetry | X0i |
| `Reads.ChangeSetOutcome` (fleet) -> `Reads.Readiness` (workspace) | 1 | RH | Reads.ChangeSetOutcome re-homed to workspace | X0i |
| `Control.RuntimeFactConsumer` (mission_runtime) -> `Control.Commanding` (commanding) | 2 | RH | Control.RuntimeFactConsumer re-homed to commanding | X0i |
| `Reads.MissionRuntimeAttention` (mission_runtime) -> `Control.Contacts` (contacts) | 3 | RH | Reads.MissionRuntimeAttention re-homed to contacts | X0i |
| `Reads.MissionRuntimeAttention` (mission_runtime) -> `Reads.AttentionIssue` (contacts) | 1 | RH | Reads.MissionRuntimeAttention re-homed to contacts | X0i |
| `Reads.MissionRuntimeAttention` (mission_runtime) -> `Reads.Contacts` (contacts) | 1 | RH | Reads.MissionRuntimeAttention re-homed to contacts | X0i |
| `Reads.MissionRuntimeAttention` (mission_runtime) -> `Reads.EventContacts` (contacts) | 1 | RH | Reads.MissionRuntimeAttention re-homed to contacts | X0i |
| `Control.Missions` (mission_runtime) -> `Control.ActivationExecution` (fleet) | 3 | RH | Control.Missions re-homed to fleet | X0i |
| `Control.Missions` (mission_runtime) -> `Control.ActivationGenerations` (fleet) | 2 | RH | Control.Missions re-homed to fleet | X0i |
| `Control.Missions` (mission_runtime) -> `Control.ScidRoutes` (fleet) | 2 | RH | Control.Missions re-homed to fleet | X0i |
| `Control.Missions` (mission_runtime) -> `Management.Governance` (fleet) | 1 | RH | Control.Missions re-homed to fleet | X0i |
| `Control.Replay` (mission_runtime) -> `Control.ActivationGenerations` (fleet) | 1 | RH | Control.Replay re-homed to telemetry | X0i |
| `Control.Replay` (mission_runtime) -> `Control.ScidRoutes` (fleet) | 1 | RH | Control.Replay re-homed to telemetry | X0i |
| `Control.Replay` (mission_runtime) -> `Management.Governance` (fleet) | 1 | RH | Control.Replay re-homed to telemetry | X0i |
| `Reads.MissionRuntimeAttention` (mission_runtime) -> `Management.Spacecraft` (fleet) | 1 | RH | Reads.MissionRuntimeAttention re-homed to contacts | X0i |
| `Control.Missions` (mission_runtime) -> `Control.ModelPromotion` (models) | 1 | RH | Control.Missions re-homed to fleet; Control.ModelPromotion re-homed to fleet | X0i |
| `Control.ModelPromotion` (models) -> `Control.ActivationGenerations` (fleet) | 3 | RH | Control.ModelPromotion re-homed to fleet | X0i |
| `Control.ModelPromotion` (models) -> `Management.ActivationLocks` (fleet) | 1 | RH | Control.ModelPromotion re-homed to fleet | X0i |
| `Control.ModelPromotion` (models) -> `Management.ConfigurationLock` (fleet) | 1 | RH | Control.ModelPromotion re-homed to fleet | X0i |
| `Control.ModelPromotion` (models) -> `Management.FleetSnapshot` (fleet) | 4 | RH | Control.ModelPromotion re-homed to fleet | X0i |
| `Reads.CatalogOverview` (models) -> `Management.SpacecraftDrafts` (fleet) | 1 | RH | Reads.CatalogOverview re-homed to fleet | X0i |
| `Reads.MissionModelApprovals` (models) -> `Control.ActivationExecution` (fleet) | 1 | RH | Reads.MissionModelApprovals re-homed to fleet | X0i |
| `Reads.MissionModelApprovals` (models) -> `Management.Spacecraft` (fleet) | 1 | RH | Reads.MissionModelApprovals re-homed to fleet | X0i |
| `Reads.MissionModels` (models) -> `Control.ActivationGenerations` (fleet) | 1 | RH | Reads.MissionModels re-homed to fleet | X0i |
| `Reads.MissionModels` (models) -> `Management.FleetSnapshot` (fleet) | 1 | RH | Reads.MissionModels re-homed to fleet | X0i |
| `Reads.RevisionsInUse` (models) -> `Control.ActivationGenerations` (fleet) | 1 | RH | Reads.RevisionsInUse re-homed to fleet | X0i |
| `Reads.TelemetryApplyRefusals` (models) -> `Management.Spacecraft` (fleet) | 1 | RH | Reads.TelemetryApplyRefusals re-homed to fleet | X0i |
| `Reads.FleetStatus` (telemetry) -> `Reads.Contacts` (contacts) | 1 | RH | Reads.FleetStatus re-homed to workspace | X0i |
| `Reads.ProtocolAnomalies` (mission_runtime) -> `Reads.EntityNames` (fleet) | 2 | T1 | `stale_after_s` and the open-refusal read move to Telemetry; names come from the fleet directory | T1 |
| `Reads.ProtocolAnomalies` (mission_runtime) -> `Reads.FleetStatus` (telemetry) | 1 | T1 | `stale_after_s` and the open-refusal read move to Telemetry; names come from the fleet directory | T1 |
| `Control.Composition` (mission_runtime) -> `Control.Commanding` (commanding) | 1 | W1 | the wiring module is split per area (W1); this edge disappears with it | W1 |
| `Control.ProcessNamespace` (mission_runtime) -> `Control.Commanding` (commanding) | 1 | W1 | the wiring module is split per area (W1); this edge disappears with it | W1 |
| `Control.Supervisor` (mission_runtime) -> `Control.Commanding` (commanding) | 3 | W1 | the wiring module is split per area (W1); this edge disappears with it | W1 |
| `Control.Missions` (mission_runtime) -> `Control.Contacts` (contacts) | 2 | W1 | per-mission processes are registered `MissionProcess` plug-ins (Fleet defines, Contacts and Ground network register) | W1 |
| `Control.ProcessNamespace` (mission_runtime) -> `Control.PassResultsCloseOut` (contacts) | 1 | W1 | the wiring module is split per area (W1); this edge disappears with it | W1 |
| `Control.Supervisor` (mission_runtime) -> `Control.Contacts` (contacts) | 3 | W1 | the wiring module is split per area (W1); this edge disappears with it | W1 |
| `Control.Supervisor` (mission_runtime) -> `Control.PassResultsCloseOut` (contacts) | 1 | W1 | the wiring module is split per area (W1); this edge disappears with it | W1 |
| `Control.Supervisor` (mission_runtime) -> `Control.UplinkQualification` (contacts) | 1 | W1 | the wiring module is split per area (W1); this edge disappears with it | W1 |
| `Control.Supervisor` (mission_runtime) -> `Control.DataSources` (data_connections) | 1 | W1 | the wiring module is split per area (W1); this edge disappears with it | W1 |
| `Control.Application` (mission_runtime) -> `Control.PassPrediction` (ground_network) | 1 | W1 | the wiring module is split per area (W1); this edge disappears with it | W1 |
| `Control.Application` (mission_runtime) -> `Control.Providers` (ground_network) | 2 | W1 | the wiring module is split per area (W1); this edge disappears with it | W1 |
| `Control.Missions` (mission_runtime) -> `Control.DeliveryListeners` (ground_network) | 1 | W1 | per-mission processes are registered `MissionProcess` plug-ins (Fleet defines, Contacts and Ground network register) | W1 |
| `Control.Supervisor` (mission_runtime) -> `Control.ProviderEvents` (ground_network) | 1 | W1 | the wiring module is split per area (W1); this edge disappears with it | W1 |

New pairs introduced by the re-homes (all coded):

| Source (area) -> sink (area) | Files | Code | How | Node |
|---|---|---|---|---|
| `Reads.AttentionObject` (contacts) -> `Reads.PassUplink` (commanding) | 1 | C1 |  | C1 |
| `Reads.ConfigKindSchema` (fleet) -> `Reads.ProfileDetail` (workspace) | 1 | F1 | kind schema and labels come from the participant contract (`ConfigKind` gains `schema/0`, `label/2`); the console list is assembled in Fleet | F1 |
| `Control.DataSourceWrites` (data_connections) -> `Control.PlatformBindings` (workspace) | 1 | G2 | a registered `SwitchGuard` (Data connections defines it, Workspace implements the blast-radius guard) | G1 |
| `Reads.VerifierSeries` (commanding) -> `Reads.SpacecraftLive` (telemetry) | 1 | M1 |  | X0i |
| `Reads.AlarmEpisodes` (telemetry) -> `Reads.FleetStatus` (workspace) | 1 | T1 | `stale_after_s` and the open-refusal read move to Telemetry; names come from the fleet directory | T1 |
| `Reads.PointConditions` (telemetry) -> `Reads.FleetStatus` (workspace) | 1 | T1 | `stale_after_s` and the open-refusal read move to Telemetry; names come from the fleet directory | T1 |
| `Reads.TelemetryLatest` (telemetry) -> `Reads.FleetStatus` (workspace) | 1 | T1 | `stale_after_s` and the open-refusal read move to Telemetry; names come from the fleet directory | T1 |


## 9. Work before the extraction nodes

The orchestrator asked for the fixes a clean extraction needs. They are pure code or tooling work in today's
layout, each is one node, and none moves a feature across apps. All of them run before E1 in three waves
(a ■ node runs alone, and a pre-fix that edits a module an E node renames would otherwise have to be replayed):

- wave 1 (parallel): **W1**, **D1**, **T1**;
- wave 2 (parallel): **F1a**, **G1a**, **G1b**;
- wave 3 (parallel): **F1b** (after F1a: both edit `Governance`), **C1** (after G1b: both touch Contacts).

`X0i` and `X1` come first, in that order.

| Node | Title | Size | ◆ | Edges |
|---|---|---|---|---|
| **X0i** | Area map targets, re-homes, matrix amendments, strict ratchet, checker transition (section 11) | M | | 66 pairs (RH 48, wiring 11, M1 6, M2 1) |
| **X1** | Tooling and test infrastructure (section 12), Platform homecoming, BUG-X0-1 | L | | 0 |
| **W1** | Control wiring split per area, in place; `MissionProcess`; `RootComposition` and drain generalised | L | | 2 (and the 4 wiring modules) |
| **D1** | `packages/cadence_contributions` and the contribution contracts | L | yes | 16 (89 file pairs) |
| **T1** | Telemetry freshness (`stale_after_s`), `ProtocolAnomalies` names | S | | 5 |
| **F1a** | Models independent of Fleet | M | yes | 4 |
| **F1b** | Fleet outbound fixes | L | yes | 11 |
| **G1a** | Data connections inbound fixes | S | | 3 |
| **G1b** | Ground network to Contacts listeners | M | | 3 |
| **C1** | `Control.Contacts` four-way split in place; pass contributions | L | yes | 4 |

### X0i: map and checker (implement after approval)

- `area_map.exs` gets the target of all 351 features (the generated `X0-targets.tsv` is its source), the 26
  re-homes, `{:wiring, ...}` for the four Control wiring features, `:split` for `Control.Contacts`.
- `AreaMap` and `Areas` learn the third element, the pseudo-area, the two amendments, and the new checks of
  section 11. `Layer` gains the area namespaces (section 11.1).
- ADR-026 section 1 and 2 text (the two amendments and the one sentence about model promotion), DAG status table
  and the E node order, DECISIONS entries `DEC-X0-1` to `DEC-X0-10`.
- Counts after: 52 cross-area edges, 1 role, 1 cycle. Tests: `areas_test`, `area_map_test` extended (every new
  rule, the strict ratchet, the pseudo-area), `layer_test`.

### X1: tooling, infrastructure, homecoming

All of section 12, plus: the five Platform features move into `cadence_platform` (`Management.Accountability`
and `Management.Extensions`, `Reads.PendingInvitations`, `Reads.PlatformDirectory`, `Reads.UserMemberships`;
their callers change in `apps`, web and tests); the baseline move of section 5.8; the generic `@area_apps` list;
the root-config line for `booking_outcome_listeners` with a root test that reads the root config in a `:prod`-like
evaluation (the existing root test only sees the test environment, which is why the gap was invisible).
Behaviour change (deliberate): in dev and prod a settled or lost booking now reaches its plan (BUG-X0-1).

### W1: Control wiring

As in section 4. Names while still in `cadence_control`: `Cadence.Control.FleetSupervisor`,
`GroundNetworkSupervisor`, `ContactsSupervisor`, `CommandingSupervisor`, `DataConnectionsSupervisor` (each with
`.Composition`, and `.ProcessNamespace` where it has one); map entries `{<area>, :orchestration, "<Area>.Supervisor"}`
and exact manifest rules per module (`Cadence.Control.FleetSupervisor -> Cadence.Fleet.Supervisor`,
`...FleetSupervisor.Composition -> Cadence.Fleet.Composition`). `Control.Supervisor` and `Control.Application`
shrink to a root that starts those five in today's order until E12. `MissionProcess` contract and its two
implementations (`Control.DeliveryListeners.MissionProcess`, `Control.Contacts.MissionProcess`, which C1 and
E7 relocate); `Fleet`'s recovery child spec; `RootComposition` struct, `job_handlers/0`, `drain_order/1`.
Tests to run: everything that builds a `Control.Composition`, `Control.ProcessNamespace` or `ControlRuntimeTestSupport`
(133 files name `Control.ProcessNamespace` or the support), the root integration tests, the drain and
boot tests, cadence_web's drain test. Behaviour: identical start order and names; recovery after the other
processes (section 4).

### D1: contribution contracts (◆, D-7)

A library package `packages/cadence_contributions`, namespace `Cadence.Contribution.*` (not an area prefix, so
the checker classifies it as a library and `LibraryPurity` applies). It takes:

- the dashboard kind contract (`Kind`), the value types kinds build (`Frame`, `Field`, `PlannedSourceRequest`,
  `RuntimeCacheKey`, `ExplorationSampleValue`, `LatestFreshness`, `OperationalMetricFrames`, the data-link types they
  need) and `Management.Dashboards.Contracts.ScopeContext`, with whatever of `Management.Dashboards.Contracts`
  they close over (D1 computes the closure and keeps anything that touches Repo, ETS or a process in
  Workspace, behind a pure type);
- the event and audit contracts: the mission-event producer contract (`Reads.MissionEvents` rows),
  `OrganizationAudit.Contracts.Source` and `Event`;
- `SettingsSectionSource`, `SettingsSectionDefinition`, `SettingsProvider`.

The interval core (`OperationalIntervals.{EffectiveInterval, Filters, Observables, ObservableMetrics, Transport}`)
reads only `Platform.OperationalEvents`, so it moves to Platform as `Platform.OperationalEvents.Intervals.*`; the
per-kind conversions of `OperationalIntervals.Snapshots` split into the kinds (Ground network 5, Telemetry 1).
`RuntimeActivity`'s verifier-outcome column becomes a registered contribution
(`Cadence.Contribution.RuntimeActivityOutcomes`: `outcomes(org, mission, ids)`; Commanding implements, key
`:cadence_mission_runtime, :runtime_activity_outcomes` in the root block); the dashboard result is identical.
Tests: every dashboards engine and observable test (~110 files, 45k lines), audit and event-log tests.

### T1

`Reads.FleetStatus.stale_after_s/0` and `:fleet_stale_after_s` move beside `Reads.TelemetryLatest`
(`AlarmEpisodes`, `PointConditions`, `TelemetryLatest` call it there, `FleetStatus` calls it too);
`Reads.ProtocolAnomalies` takes names from `Management.FleetDirectory` instead of `Reads.EntityNames` and drops its
`FleetStatus` read. Tests: the six files that name them.

### F1a: Models independent of Fleet (◆)

- `Catalog.SpacecraftModelBindings` becomes a Fleet feature (`Management.ModelBindings`, target `Fleet.ModelBindings`).
- `MissionModels.RevisionDecisions` (514 lines) and the approve, reject and withdraw entry points on the
  `MissionModels` top module become `Management.ModelRevisionDecisions` (Fleet; it needs `ActivationPolicy`,
  `DecisionRecord`, `Accountability`); callers in web and Reads change. Behaviour, errors, audit and facts identical.
- The governed packet definition modules of `Governance` (`PacketDefinitionVersions`, `PacketDefinitionContent`,
  `GovernedPacketDefinitionRow`, `PacketDefinitionFieldRow`) become `Management.PacketDefinitions` (Models,
  target `Models.PacketDefinitions`); `Governance` calls it. Tables stay where they are until DB.
- Removes the back references that forced the `catalog_*` and `composition_pins` ports (deleted at E4).

### F1b: Fleet outbound fixes (◆)

- Participant callbacks: `review_contribution/3` (optional) so `Control.SpacecraftConfiguration.Review` asks
  Telemetry's participant for the decom binding-set contribution instead of naming `TelemetryDecom`; `schema/0`
  and `label/2` on the participant's kinds for `ConfigKindSchema` and `ConfigLabels`; subject `{:revision, id}` for
  `uses/4` (Commanding answers "groups waiting on this revision" for `MissionModelApprovals`).
- `Comms.SourceEndpointReferences` moves to `Management.SourceEndpoints` (Fleet).
- `Reads.AppStatus`, `Reads.Applications`, `Reads.Spacecraft` use registered status and config providers
  (the `Applications` registry already has `StatusProvider`) instead of naming `TelemetryDecom`.
- `Governance.DerivedTelemetryKind` moves to Telemetry (`Management.DerivedTelemetryKind`) and
  `FleetParticipant` stops listing it; Telemetry's participant does.
- `Reads.ConfigKindSchema -> Reads.ProfileDetail` goes with the schema callbacks.
Tests: every activation, change set, review, participants and kind test (about 60 files); the participants
order test must still pass (DEC-S1-2).

### G1a: Data connections

`Control.DataSources.Probes.Telemetry` becomes `Control.TelemetryProbes` (Telemetry, target `Telemetry.Probes`)
registered as a probe (`DataConnections` defines the `Probe` behaviour it already has); `SourceWatermarks` takes
the retention horizon from the plug-in `retention_rules` context instead of reading `Data.Retention`;
`DataSourceWrites` asks a registered `SwitchGuard` for the blast radius (`PlatformBindings` implements it in
Workspace). Tests: data source probe, write and watermark tests.

### G1b: Ground network to Contacts listeners

Ground network defines three behaviours (`Providers.Contracts.GrantRevocationListener`,
`ProviderEvents.Contracts.ReservationListener`, `MissionProviders.Contracts.ArchiveListener`); Contacts implements
them in the modules that today are called directly (`ProviderGrants`, `ProviderEvents`,
`ProviderArchiveReservations`); the root block registers them. Same call position, same process, same
transaction, errors returned as today (the booking-outcome pattern, DEC-S2-1; S2's report names these three).
Tests: providers, provider events, archive, grants (about 40 files).

### C1: Contacts split in place and pass contributions (◆)

`Control.Contacts` (71 lib files, 41 test files) becomes `Control.Bookings`, `Control.Schedule`, `Control.Execution`
and `Control.Settlement`, each with a top module and `Contracts`, per Appendix B (the research's assignment, with
the shared items listed for C1 to settle: `ContactStore`, `Contracts.{Facts, OperationalEvents, KnownAtom}`,
`Validation`). `UplinkQualification`, `UplinkReadiness` and `PassResultsCloseOut` stay features of their own.
The 78 public functions of today's top module are divided; callers (Planning, Commanding, web, Reads, tests)
move with them; no wrapper or delegate survives. `Reads.Contacts.UplinkPasses` moves to Commanding. Pass
contributions: `Contacts.Contracts.PassContribution` (batch `decorate/3`), implemented by `Commanding` (uplink and
group fields, from `PassUplink`) and `ContactPlanning` (booking words, from `PassBooking`), registered in the
root block; `Reads.Passes`, `PassContactFields`, `AttentionObject` call the registry. Release targeting keeps S2's
`release_candidates/3` (DEC-S2-4's duplicated lifecycle rule folds into `Execution`). Tests: all of
`control/contacts`, the pass and attention reads (about 80 files), cadence_web pass and booking API tests.


## 10. The extraction nodes

### 10.1 Order and sizes

DAG order with two changes: Telemetry before Commanding (E9, E10; matrix amendment M1) and the recommended
splits of E4, E6 and E11 (each half is one long session; the first half leaves a compiling tree with the
remaining half of the area still in the plane apps, which is legal because the area app is still below them).
Every node is a ■ node. `lib/test` are the features' counts from section 3; test files are counted by their
first module name, so the real numbers are higher by the off-convention files the node finds with the
inventory script (section 12).

| Node | Area | App | Features | Lib files / lines | Test files / lines | Size | After |
|---|---|---|---|---|---|---|---|
| E1 | Mission runtime | `cadence_mission_runtime` | 22 | 235 / 44,359 | 109 / 25,648 | L | X1, W1, D1, T1 |
| E2 | Attention | `cadence_attention` | 1 | 10 / 618 | 2 / 343 | M | E1 |
| E3 | Models | `cadence_models` | 15 | 62 / 8,117 | 29 / 5,452 | M | E2, F1a |
| E4a | Fleet (Management.*) | `cadence_fleet` | 22 | 132 / 19,335 | 53 / 12,586 | M | E3, F1b |
| E4b | Fleet (Control.*, Reads.*) | `cadence_fleet` | 35 | 89 / 13,315 | 21 / 2,203 | L | E4a |
| E5 | Data connections | `cadence_data_connections` | 11 | 54 / 10,921 | 10 / 2,145 | M | E4b, G1a |
| E6a | Ground network (Management.*) | `cadence_ground_network` | 14 | 99 / 17,351 | 22 / 4,194 | M | E5, G1b |
| E6b | Ground network (Control.*, Reads.*) | `cadence_ground_network` | 20 | 92 / 16,230 | 25 / 6,446 | L | E6a |
| E7 | Contacts | `cadence_contacts` | 45 | 136 / 26,332 | 65 / 13,516 | L | E6b, C1 |
| E8 | Contact planning | `cadence_contact_planning` | 23 | 146 / 31,708 | 38 / 13,809 | M | E7 |
| E9 | Telemetry & monitoring | `cadence_telemetry` | 37 | 182 / 28,958 | 92 / 17,974 | L | E8 |
| E10 | Commanding | `cadence_commanding` | 19 | 109 / 20,221 | 67 / 12,801 | L | E9 |
| E11a | Workspace (dashboards) | `cadence_workspace` | 5 | 220 / 54,219 | 142 / 51,883 | L | E10 |
| E11b | Workspace (rest) | `cadence_workspace` | 26 | 70 / 9,840 | 17 / 2,624 | M | E11a |
| E12 | Dissolve the plane apps | (deletes four apps) | | | | M | E11b |

Splits: **E4a** is the `Management.*` half of Fleet (authoring, directory, participants), **E4b** the `Control.*`
and `Reads.*` half. **E6a** is the `Management.*` half of Ground network, **E6b** the rest. **E11a** is the dashboards
family (`DashboardDefinitions`, `Dashboards`, `OperationalEvidence`, `SourceTelemetry`), **E11b** the rest.
E1 (235 lib files) and E9 (182) are the two nodes I would watch: their moves are mechanical, but the test
relocation and the full suites are the long part.

**DAG changes this implies** (the orchestrator edits `DAG.md`): insert after node 13 the ten pre-extraction nodes of
section 9 (`X0i`, `X1`, `W1`, `D1`, `T1`, `F1a`, `G1a`, `G1b`, `F1b`, `C1`); replace nodes 14 to 25 by the table above
(E4, E6, E11 in two halves; E9 Telemetry, E10 Commanding); node 26 (DB) is unchanged; AZ (27) replaces the strict
ratchet list by `--areas-strict` and extends the surface rule across areas; ADR-026 section 1 (promotion) and section
2 (two amendments) are patched by X0i.

**Draft manifests.** `areas/scripts/X0/E*.moves.txt` and `X1.moves.txt` are generated from `X0-targets.tsv`: one prefix rule
per feature in the node (`Cadence.Management.Spacecraft.* -> Cadence.Fleet.Spacecraft.* @ cadence_fleet`), the
tests following by the tool's `<Old>Test` rule. They are drafts: the `@ app` suffix needs X1's tool change, and
`Control.Contacts` and the wiring features are left to C1 and W1, whose in-place names the manifests then take. X0i
adds `scripts/refactor/area_moves.exs <node>`, which prints the same rules from the area map after the pre-nodes, so the
E node regenerates instead of trusting a stale file.

### 10.2 What every E node does (the checklist the DAG's table summarises)

1. Cut the node worktree after the previous node merged; the preconditions of its row hold. Run
   `mix cadence.architecture.check` first and confirm **its area's own findings are already 0** (the
   ratchet below makes this blocking from the previous node on).
2. Create `apps/cadence_<area>` (copy of an existing area app's `mix.exs`, `config/{config,layer,test,runtime}.exs`,
   `test/test_helper.exs`, `test/cadence/<area>/boot_test.exs`), add it to the root `@area_apps`, `.workspace.exs`
   tags, `CompiledGraph.@projects` (or the derived list), `scripts/gate`, CI matrix names.
3. Write `areas/scripts/<E>/moves.txt`: one prefix rule per feature from section 3 (`Cadence.Management.Spacecraft.* ->
   Cadence.Fleet.Spacecraft.*`, with the `@ cadence_fleet` app suffix, section 12), exact rules for the renamed
   features and the split wiring modules, and rules for the off-convention tests the inventory finds. Run it. Hand-edit
   only what it reports; support modules (appendix C) move with `git mv`.
4. Grep the old config namespaces and rewrite per section 7; move the area's registrations (section 6) from
   the plane's `layer.exs` to the area's, naming downstream modules only in the root block; delete the ports marked
   deleted; move the area's `Application`/`Supervisor` pieces and its audit sources.
5. Update every caller: other apps, web (`CadenceWeb` controllers and channels), root, simulator, `dev/`, `scripts/`,
   `.github`, `docs` that name a path.
6. Area map: the tool rekeys; add the node's area to `area_policy.exs` `strict_areas`.
7. Run: `check_test_homes` in the new app and every shrunk app; `mix compile --warnings-as-errors` in every project;
   the full suite of the new app, of each shrunk plane app and the root's integration tests; web's API tests for the
   area's controllers; `mix test.planes`; `scripts/gate backend` (`all` if a console shape changed: none should).
8. Report: cross-area, role and cycle counts before and after (they must not rise), module and file counts, the
   off-convention tests moved, and decisions.

### 10.3 Per node: what is beyond the checklist

**E1 Mission runtime** (`cadence_mission_runtime`, 22 features). Everything of `Data.*` that is runtime substrate:
`Runtime` (as `Engine`, 115 files), `Protocol`, `ProviderAdapters`, `Ingress*`, `Capabilities`, `Dispatch`, `Replay`,
`SemanticRuntime`, `Retention`, `ActionRequests`, `Cfdp`, `MissionGenerations`, `MissionRecords`, `UplinkSessions`,
and the four Data wiring modules; reads `RuntimeObservables`. Keys of section 7 and the plug-in list move to the
root block. Preconditions: W1, D1, T1. Engine tests that drive the telemetry sinks, the watermark sink or the
Commanding gateway stay in `cadence_data` (and are moved by E9 and E10); `check_test_homes` decides, expect
roughly half of the 109 files to move. Persisted names: `DataSemanticRuntime.Terms.load_semantic_modules/0` filters the
prefix `Elixir.Cadence.Data.SemanticRuntime.` (DEC-S3-7; a string the tool rewrites, verify), the TCP adapter and
`ProtocolCheckpoint` documents are versioned (`cop1_fop_v1`) and hold no module names (check by test), and nothing
persists `Data.Runtime` atoms (6 files hold module-name string literals: `execution_lock.ex`, `queue_lane_lock.ex`,
`terms.ex` and three more: the tool rewrites them, review each). `cadence_data`, `cadence_control`, `cadence_reads`,
the root, web and simulator gain the dependency.

**E2 Attention** (`cadence_attention`). `Platform.Attention.*` (10 files) -> `Attention.Issues.*`, from `cadence_platform`.
A1: a generic `Attention.Issues.Builder` (build with default rank P2, no pass fields, names from the registered
directory) and the four non-contacts sources (`ActivationApplyAttention`, `WithdrawnApprovalAttention`,
`ProviderEphemerisAttention`, `RelayRefusalAttention`) switch to it; the contacts builders `AttentionIssue` and
`AttentionObject` stay with Contacts. Keys `attention_*` move. No processes, no `mod`. The attention load's
query count (S4: 103 in the action queue) is measured before and after.

**E3 Models** (`cadence_models`, 15 features). After F1a. `Models.Application` starts `RevisionPlans`;
`catalog_import_run` handler; `withdrawn_decisions` port documented as downstream-implemented. `AuthoredHead` and
`AuthoredLayer` stay (DEC-S1-1).

**E4 Fleet** (`cadence_fleet`, 57 features, two halves). After F1b. Deletes the `catalog_*`, `composition_pins` and
`configuration_generation` ports; `Management.FleetDirectory` becomes `Fleet.Directory`, so `AreaMap.directory_module?/1`
and the one place that names the view schema change in the same commit; the views stay in `management` until DB.
`Fleet.Application` and `Fleet.Supervisor` come from W1's `FleetSupervisor`. `Missions.Recovery` is handed to the root.
Ground and Telemetry participants stay in their areas and are listed in the root block.

**E5 Data connections** (`cadence_data_connections`, 11 features). After G1a. `ManagedQuestDBProvisioningJobs` and
`TSDBBackendLifecycleJobs` policy capture moves out of the root's `Application`. Bootstrapping the default managed
sources becomes `DataConnections.ensure_default_sources!/0`, called from the root's post-start step.

**E6 Ground network** (`cadence_ground_network`, 34 features, two halves). After G1b. Deletes the
`provider_delivery_generations` and `ephemeris_pairs` ports (both ends are Ground network now) and moves
`Reads.Ephemeris.Pairs` to its feature; `OutboundGuard.validate_config!` runs in `GroundNetwork.Application`.
Web and simulator reference `Providers`, `Comms`, `GroundStations` heavily: expect the largest caller update.

**E7 Contacts** (`cadence_contacts`, 45 features after C1 counted as the four sub-features). After C1. Registers
`:mission_processes`, `:booking_outcome_listeners` (root block), `PassContribution` consumers, the three Ground
network listeners; `Contacts.Application`/`Supervisor` from W1.

**E8 Contact planning** (`cadence_contact_planning`, 23 features). `Plans` and `Planner` renamed; implements
`BookingOutcomeListener` and the pass contribution; `approval_tightening` implementer (`GrantSuspension`) is
listed in the root block. No processes.

**E9 Telemetry** (`cadence_telemetry`, 37 features). After F1b and T1. `Storage` gets the sinks' policies
(`composed_policies/1`); removes the `Storage -> SourceWatermarks` role edge by sending the history store's write
through the sinks; deletes the `derived_point_catalog` port; takes `ReplayRuns`, `Probes`, `DerivedTelemetryKind`,
`TelemetryDecom` and the packet binding features; `Telemetry.Application` starts `DurableReceiptCache` and
`PointParameters`; the engine tests that needed telemetry (about 60 files of E1's) move here.

**E10 Commanding** (`cadence_commanding`, 19 features). `Queue` (53 files, 10k lines) is the bulk;
`Commanding.Uplink.Runtime.Plugin` and `UplinkGateway` (S3a) stay plug-ins; `RuntimeFactConsumer` arrives from
Control; `Commanding.ProcessNamespace` gains the two consumer names; implements the pass contribution, the
runtime-activity outcomes, the participant `uses/4` revision subject.

**E11 Workspace** (`cadence_workspace`, 31 features, two halves). E11a: dashboards (the `Dashboards` engine with its 132
files, `DashboardDefinitions` with 72). E11b: the rest and the wiring (`Workspace.Application`, `Supervisor`,
`Composition`, `Dashboards.Supervisor`), settings, the composed screens of section 2.4, the audit and the event
log. The dashboard engine's `Reads.DataSources` use (source registry) becomes a `DataConnections` top-module call.

**E12 Dissolve** (M). Nothing of the four plane apps remains but empty `lib` trees, `plane_test` leftovers,
config and docs. Delete `cadence_management`, `cadence_control`, `cadence_data`, `cadence_reads`; remove the
`:wiring` pseudo-area and the plane prefixes from `Layer`; `.workspace.exs`; the root `mix.exs`; CI and docs
that name the apps; assert `{area, role, target}` has no remaining third element anywhere.

### 10.4 The strict ratchet

`priv/architecture/area_policy.exs` is `%{strict_areas: [...]}`, empty today. Cross-area edges, role edges and
cycle findings whose **source** feature's area is in the list are blocking (`error:`, exit 1), the rest stay
`info:`. X0i adds `:platform` (no edges leave it). Each node adds its own area as its last commit, after which
nothing in that area can regress; nodes before E1 add nothing. AZ replaces the list with `--areas-strict`
for all. This is what makes "the area's own area findings reach 0" checkable instead of reported.

## 11. The checker transition

### 11.1 Classification

`Cadence.Platform.Architecture.Layer` classifies by prefix: `Cadence.<Layer>.` for the five layer names, the
composition list, `CadenceWeb`, libraries. Two changes, both in X0i:

- the prefix table gains the eleven area namespaces. A module `Cadence.Fleet.Spacecraft` has namespace `Fleet`,
  feature `Spacecraft`; `feature_key/1` returns `"Fleet.Spacecraft"`, exactly as it returns `"Management.Spacecraft"`
  now, so both kinds of key live in the one map and in `scripts/db/schema_map.tsv` (whose owner modules the
  tool rewrites). `Platform` is both a legacy layer and an area; its modules are unchanged.
- **area and role come only from the map**, never from the namespace; the namespace is used for the sealing rules (a
  feature's top module and `Contracts` are public) and for one new check: **a module whose namespace names an area
  that is not the area the map gives its feature is an error** (a move that did not update the map), and so is a map
  entry whose key namespace is an area but whose area differs.
- the direction table `@allowed` and `Layer.allowed?/2` (layer to layer) stay for plane apps and are enforced by
  Mix (`.workspace.exs`); the area matrix replaces them for area apps. `:library` gains `Cadence.Contribution.*`.

### 11.2 Each rule, before and after

| Rule | Keys on today | While plane apps hold modules | After E12 |
|---|---|---|---|
| surface (`:surface`) | layer differs and sink layer is a plane or Platform | namespace differs and sink namespace is a plane, an area or Platform; a sink whose map role is `read` is never sealed (replaces "Reads is not a sink") | same |
| `:schema_internal` | a schema module referenced from another feature, Reads exempt | same, with "Reads" meaning the `read` role from the map | same |
| `:reads_write` | source layer is `Reads` | source role is `read` (map) or layer is `Reads`; allowed to write only tables owned by a `read` feature (the Workspace projections) | same |
| `:contracts_purity`, library purity, source size | module name / path | unchanged | unchanged |
| `:unclassified_module` | no layer | no namespace | same |
| `:sql_table` | owner map `schema_map.tsv`, feature key | unchanged (keys are `Layer.Feature` or `Area.Feature`, rewritten by the tool) | per area: a `read` feature may name any table of its own area; the fleet directory views are the only cross-area SQL |
| `:schema_prefix` | the layer's Postgres schema | **the schema the table has in `schema_map.tsv`** (so an extracted `Fleet.Spacecraft` row module keeps `@schema_prefix "management"` until DB) | per area schema (DB node) |
| `:config_inversion` | a config value that names a module of a higher layer needs a behaviour in the same layer or Platform | a config value that names a module of a **downstream area** needs a behaviour defined in the reader's area or upstream (or Platform, or the contribution package); a value naming the reader's own or an upstream area is "a needless port" (info) | same, blocking |
| areas: unmapped | map vs graph | unchanged, plus unique targets, valid target namespaces, wrong-namespace error | same |
| areas: cross-area, role, cycle | map, matrix | the amended matrix, the pseudo-area, the ratchet | `--areas-strict` |
| (new) pending targets | | informational count of entries with a third element | 0, blocking |

`Platform.Architecture` stays in `cadence_platform`; `CompiledGraph.@projects` is derived from `apps/*/mix.exs`
(every app but the simulator's test apps, in dependency order) in X1, so an E node does not edit it.

### 11.3 When area rules become blocking

- X0i: unmapped, targets, wrong namespace, unique targets: blocking (as unmapped is today).
- From each E node: its own area's cross-area, role and cycle findings (ratchet).
- Before E1: everything leaving `mission_runtime` and `attention` is 0.
- AZ (after DB): `--areas-strict` for all; the surface rule across areas for non-`read` features; the
  same-area sibling-internal count informational (DEC-BS-1); plug-in exemption pattern is
  `["Cadence", area, feature, "Runtime" | _]` and does not change. `Boundary` is not adopted (DEC-BS-1).

### 11.4 X0i test plan

Unit tests for every new rule (a fixture graph per rule as `areas_test.exs` does), the real map validates
(`area_map_test.exs`), the real tree reports exactly the 52 / 1 / 1 above, the ratchet makes a finding of a
strict area blocking and one of another area informational, the pseudo-area is accepted and counted,
`layer_test.exs` classifies area modules.

## 12. Tooling

**Move tool** (`scripts/refactor/move.exs`, 1,792 lines; self-test `move_test.exs`)
- **Target app.** A rule may end with `@ <app>` (`Cadence.Management.Spacecraft.* -> Cadence.Fleet.Spacecraft.* @ cadence_fleet`);
  `target_path/3` uses it instead of `f.proj` for lib files and their tests and support files; `remove_empty_dirs`
  keeps using the source project. The app must exist. One line in `Inventory.analyse` (`proj`) and three in
  `target_path`; the self-test gains a cross-app case.
- **Map rekey.** After a non-dry run, if `area_map.exs` exists, every entry whose key is the old feature
  (`Layer.Feature`) of a rule that moved the whole feature is rekeyed to the new key and loses its third element (the
  rule's `Cadence.X.Y` -> `Cadence.A.B` at feature granularity). Features renamed by exact rules are rekeyed too.
  A split (`:split`) is rejected with a message: C1 writes the four entries by hand.
- **Test inventory.** `scripts/refactor/tests_of.exs <area>` lists, for the features of an area (from the map), every test
  file that names one of its modules (alias, struct, call) whose first module is off-convention, with the
  rule it would need, so the E node does not rediscover about 100 files (53 in Reads, 23 in Control) by hand. It prints
  rules; it does not run them.
- **Support files.** `git mv` by list (appendix C); the tool already moves the ones whose module mirrors a path.
- The things it cannot see, as before: encoded terms and config atoms (section 7).

**Other** (all X1): `config/test_partition.exs` (area apps `cadence_test_<app>_<p>`, `full` for root, web, simulator, the
plane apps keep theirs), root `mix.exs` (`@area_apps`, `child_path/1`, `test.<area>`, `test.planes`),
`.workspace.exs` (tags, section 5.1), `scripts/gate` line 112 (`apps/*`), `check_test_homes.exs` (section 5.7),
`CompiledGraph` projects (section 11.2), `Repo.migration_paths/0` and `scripts/db/*` (section 5.8),
`scripts/ci/run_scale_tests.py` and the CI matrix names (left to the CI node; X1 only keeps CI green by listing the
existing apps).


## 13. Behaviour, tests and risks

**Behaviour.** Every node but X1 (the deliberate booking-outcome fix), D1 (the dashboard result is pinned
identical) and W1 (start order, section 4) is a move or an inversion that keeps the call position, the transaction
and the error result (the S2 callback pattern). Fix nodes are measured the same way S2 was: a test that fails on the
old code and passes on the new for any query-count or ordering claim; no query-count change is expected anywhere.

**Test plan per node** is section 10.2 step 7. Postgres headroom: every app's database is now the full one, and an E
node runs two or three suites; check `pg_stat_activity` (about 70 is the limit in the guide) and never run two `mix
test` in one worktree. The X1 node creates the databases once (`mix db.setup.test` per app).

**Risks, in the order I would worry**

1. *Transitional dependency cycles.* An E node that leaves a reference to a module still in a plane app fails
   to compile in the new app. Mitigation: the ratchet and the pre-fix nodes (the 112 edges were assigned for this),
   plus the checker's pending-target count. If an E node meets an edge not in section 8, it stops with PARTIAL and the
   edge gets a node, as the AGENT_GUIDE says.
2. *Test relocation.* About 100 off-convention test files in the layer apps and the engine tests that cross areas
   (E1/E9/E10). `tests_of.exs` and `check_test_homes` are the instruments; a test may stay in a plane app until its
   lowest home exists (that is allowed and reported, not a failure) but E12 requires none left.
3. *Config atoms.* 75 `Application.get_env/fetch_env` call sites in `lib` name a layer app and 218 files mention the four layer
   atoms (tests, docs, scripts). Grep by the section 7 table; a missed key fails at runtime, not at compile time: each E node
   adds a test that reads every key it moved with `Application.fetch_env!` in the app's boot test.
4. *Start order and drain* (W1, section 4). Boot tests and the drain integration test pin them.
5. *Merge conflicts with later nodes.* The area map merges line by line; moved test files conflict by path only;
   manifests are replayable (the guide's rule 3).
6. *E1 size.* 253 files and the largest runtime test suite (about 16k lines in `runtime/`); if the node cannot
   finish its full suites in one session, split at "moves" and "relocate tests and suites".
7. *Persisted module names.* None found, but "Elixir.Cadence." appears in 5 files (section 10.3, E1); each E node
   greps its area's old prefix in `priv`, fixtures, goldens and `docs/` before the full suite.

## 14. Findings, follow-ups, what I did not do

- **BUG-X0-1** (logged in `areas/BUGS.md`): `:cadence_control, :booking_outcome_listeners` is set only in
  `apps/cadence_control/config/test.exs`; no dev, prod or root config sets it (S2's report says the root config
  does; `grep` over `apps/*/config` and `config/` finds one match, the test). In a running node a settled or lost
  booking therefore never reaches `ContactPlanning`. Fix in X1 with a root test that reads the root config.
- `Control.Ingress` (20 lines) is mapped Fleet and keeps its name; E4 may fold it into `Fleet.ScidRoutes`.
- `Management.Settings` (workspace) composes sections registered by Fleet, Contacts and itself; after D1 the
  contract is in the package, so no area names Workspace for it.
- The audit sources move into `<Area>.AuditSources.*` with their areas (S5b table); the config list stays in
  Workspace and names them in the root block. Pushing "since" into the plan, policy, contact, model, dashboard,
  account, provider and platform APIs (S5b follow-up) is part of each source's move.
- Workspace reads left after S5b (DEC-S5b-2): **left as they are, through the owning area's top module.** Workspace
  may depend on every area, so `MissionTimeline` and the event log keep merging `ConfigRevisionEvents` (Fleet) and
  `OffPlanBookingEvents` (Contacts) at request time, `EventLog.spacecraft_filter` keeps asking `Fleet.Spacecraft`
  for `plane`, and `EventLog.Context` keeps asking `GroundNetwork.GroundStations` for the station code. None reads a
  table. The two producers get the event contract in D1 (their only area edge). Projecting them into
  `reads.mission_events` (and a `plane` column in the directory view) stays the S5b follow-up; it is not on the
  extraction path.
- **Not decided here:** the attention projection of BUG-S4-1, fact-driven audit refresh (DEC-S5b-1), Pass prediction
  moving to Planning (ADR follow-up), `commanding_enabled` switches. None blocks extraction.
- **Not touched:** no module moved, no code changed, no test run beyond `mix cadence.architecture.check` (three runs,
  two with a scratch copy of the map that is not committed) and the read-only scans behind the counts above.

## Appendix A: where each file goes in short

Section 3 is the complete feature table. Totals by node (lib files / lib lines / test files by first module name /
test lines):

| Node | Features | Lib files | Lib lines | Test files | Test lines |
|---|---|---|---|---|---|
| - | 47 | 157 | 21,135 | 60 | 8,434 |
| E1 | 22 | 235 | 44,359 | 109 | 25,648 |
| E10 | 19 | 109 | 20,221 | 67 | 12,801 |
| E11a | 5 | 220 | 54,219 | 142 | 51,883 |
| E11b | 26 | 70 | 9,840 | 17 | 2,624 |
| E2 | 1 | 10 | 618 | 2 | 343 |
| E3 | 15 | 62 | 8,117 | 29 | 5,452 |
| E4a | 22 | 132 | 19,335 | 53 | 12,586 |
| E4b | 35 | 89 | 13,315 | 21 | 2,203 |
| E5 | 11 | 54 | 10,921 | 10 | 2,145 |
| E6a | 14 | 99 | 17,351 | 22 | 4,194 |
| E6b | 20 | 92 | 16,230 | 25 | 6,446 |
| E7 | 45 | 136 | 26,332 | 65 | 13,516 |
| E8 | 23 | 146 | 31,708 | 38 | 13,809 |
| E9 | 37 | 182 | 28,958 | 92 | 17,974 |
| W1 | 4 | 4 | 567 | 0 | 0 |
| X1 | 5 | 17 | 1,326 | 3 | 693 |


## Appendix B: the `Control.Contacts` four-way split (input to C1, from `research/contacts.md` section 4 and the files)

Module names relative to `Cadence.Control.Contacts`; line counts in parentheses. C1 confirms and settles the
items marked *shared*.

| Sub-feature | Modules |
|---|---|
| **Bookings** | `ProviderBooking` (605), `ProviderReservations` (1,728) and `Store.ProviderReservationRow`, `ProviderReservationReconciler` (312), `ProviderReservationChange` and `Changes` (970) with their store row, `ReservationChange`, `ReservationActivity`, `ProviderChangeApproval(s)` with row, `SingleBookings` (+ `Occupancy`, `Routes`, `Search`), `SearchOutputBound`, `ScheduleCommands`, `ScheduleOperations`, `ScheduleOperation`, `ProviderArchiveReservations`, `UplinkLegs`, `LateUplink`, `ReservationContactRepair`, `BookingResolutions` (+ `Row`: the conflict half and the ledger), `BookingOutcomes`, `OpportunityCapability`, `ProviderEvents`, `ProviderGrants`, `Contracts.{BookingOutcomeListener, BookingResolution, ProviderReservation}` |
| **Schedule** | `Scheduler` (620), `SchedulerReadModel`, `ScheduledContactRevision(s)` with row, `ContactRuntimeConfig`, `ScheduleCancellations`, `ConfigUses`, `ActivationParticipant`, the scheduled side of `ContactStore` (`ScheduledContactRow`, `ContactActionRow`), `Contracts.ScheduledContact`, `MissionProcess` (W1) |
| **Execution** | `ContactLifecycle` (927), `Runtime` (the runtime spec), `StartFailures`, `RealizationFailure`, `OpenContacts`, `ListenerRefusals`, `CommandWindow`, `RuntimeAttentionActions`, the realized side of `ContactStore` (`RealizedContactRow`), `Contracts.{RealizedContact, ContactStartFailure}` |
| **Settlement** | `ContactSettler`, `ContactSettlement`, `ScidMismatch`, `JournalReclaim`, `PassResults` (+ `Outcome`, `Row`), `AttentionActions` |
| *shared* | `ContactStore` (764, both sides: split by row or keep with Schedule as its owner and have Execution call it through Schedule's top), `Contracts.Facts`, `Contracts.OperationalEvents`, `Contracts.KnownAtom`, `Validation` (117) |
| own features | `UplinkQualification`, `UplinkReadiness`, `PassResultsCloseOut` |

Cross-references to expect and settle: Bookings creates scheduled contacts on confirmation (Bookings -> Schedule), Schedule
realizes them (Schedule -> Execution), Execution's `CommandWindow` reads reservations and uplink legs (Execution ->
Bookings), Settlement reads all three. These are same-area references between sealed features (informational count,
AZ); C1 may keep them or add `Contracts` types, and must not introduce a delegate.

## Appendix C: test support modules (proposed home; `check_test_homes` has the last word)

| App today | Module | Lines | Proposed area |
|---|---|---|---|
| `cadence_data` | `Cadence.ReplayDiff` | 182 | mission_runtime |
| `cadence_data` | `Cadence.TestSupport.ObservationIdentityFixtures` | 153 | telemetry |
| `cadence_data` | `Cadence.TestSupport.StubHistoryStore` | 128 | telemetry |
| `cadence_data` | `Cadence.TestSupport.LazyCurrentValueStore` | 27 | telemetry |
| `cadence_data` | `Cadence.TestSupport.LazyHistoryStore` | 13 | telemetry |
| `cadence_data` | `Cadence.TestSupport.StubCurrentValueStore` | 39 | telemetry |
| `cadence_data` | `Cadence.ControllableIngressArchive` | 44 | mission_runtime |
| `cadence_data` | `Cadence.TestSupport.CapturingTelemetryStorageWriter` | 19 | telemetry |
| `cadence_data` | `Cadence.TestSupport.SemanticRuntimeFixture` | 92 | mission_runtime |
| `cadence_data` | `Cadence.OutageTelemetryWriter` | 36 | telemetry |
| `cadence_data` | `Cadence.ConfigCase` | 45 | mission_runtime |
| `cadence_data` | `Cadence.RuntimeCase` | 76 | mission_runtime |
| `cadence_data` | `Cadence.TestSupport.PhysicalSampleFixtures` | 94 | telemetry |
| `cadence_data` | `Cadence.ProcessDataCase` | 44 | mission_runtime |
| `cadence_data` | `Cadence.DataFixtures.ListenerAuthorizations` | 88 | mission_runtime |
| `cadence_data` | `Cadence.Data.TestPorts` | 39 | mission_runtime |
| `cadence_data` | `Cadence.SessionTestSupport` | 64 | mission_runtime |
| `cadence_data` | `Cadence.TestSupport.TelemetryPersistencePolicies` | 61 | telemetry |
| `cadence_data` | `Cadence.UplinkSessionFixture` | 125 | mission_runtime |
| `cadence_data` | `Cadence.Data.Telemetry.Storage.Writers.PostgresReadModel` | 26 | telemetry |
| `cadence_data` | `Cadence.RuntimeTestSupport` | 30 | mission_runtime |
| `cadence_data` | `Cadence.TestSupport.TelemetryStub` | 44 | telemetry |
| `cadence_data` | `Cadence.Data.SemanticRuntime.TestProbe` | 7 | mission_runtime |
| `cadence_management` | `Cadence.TestSupport.BindingSetEquivalence` | 72 | fleet |
| `cadence_management` | `Cadence.TestSupport.BindingFleet` | 128 | fleet |
| `cadence_management` | `Cadence.SourceEndpointFixtures` | 28 | fleet |
| `cadence_management` | `Cadence.TestSupport.CatalogTestActor` | 18 | models |
| `cadence_management` | `Cadence.FleetStartFixtures` | 203 | fleet |
| `cadence_management` | `Cadence.ActivationGovernanceFixtures` | 14 | fleet |
| `cadence_management` | `Cadence.AutomationGrantFixtures` | 150 | contact_planning |
| `cadence_management` | `Cadence.ReadyProviderFixtures` | 77 | ground_network |
| `cadence_management` | `Cadence.Management.TestPorts` | 37 | fleet |
| `cadence_management` | `Cadence.Management.Applications.TelemetryDecomFixtures` | 295 | telemetry |
| `cadence_management` | `Cadence.MissionModelApproval` | 24 | fleet |
| `cadence_management` | `Cadence.CompositionFixtures` | 97 | models |
| `cadence_management` | `Cadence.MissionModelCatalogNaming` | 120 | models |
| `cadence_control` | `Cadence.ContactPlanExecutionFixtures` | 427 | contact_planning |
| `cadence_control` | `Cadence.MonitoringPlanFixtures` | 218 | telemetry |
| `cadence_control` | `Cadence.OperationalEventsFixtures` | 418 | platform |
| `cadence_control` | `Cadence.CommandReviewFixtures` | 88 | commanding |
| `cadence_control` | `Cadence.TestSupport.QuestDBCase` | 166 | telemetry |
| `cadence_control` | `Cadence.RelayMissionFixture` | 300 | fleet |
| `cadence_control` | `Cadence.DerivedPointFixtures` | 210 | telemetry |
| `cadence_control` | `Cadence.FleetRevisionFixtures` | 63 | fleet |
| `cadence_control` | `Cadence.ProviderChangeFixtures` | 273 | contacts |
| `cadence_control` | `Cadence.CommandMemberFixtures` | 268 | commanding |
| `cadence_control` | `Cadence.ControlRuntimeTestSupport` | 48 | fleet |
| `cadence_control` | `Cadence.TestSupport.TCPContactFixture` | 201 | contacts |
| `cadence_control` | `Cadence.ActivationFixtures` | 264 | fleet |
| `cadence_control` | `Cadence.ContactScheduleFixtures` | 213 | contacts |
| `cadence_control` | `Cadence.EphemerisUploadFixtures` | 193 | ground_network |
| `cadence_control` | `Cadence.SharedListenerFixtures` | 228 | ground_network |
| `cadence_control` | `Cadence.TestSupport.FakeProviderClient` | 343 | ground_network |
| `cadence_control` | `Cadence.FleetRunFixtures` | 132 | contact_planning |
| `cadence_control` | `Cadence.IngressTestSupport` | 60 | mission_runtime |
| `cadence_reads` | `Cadence.CommandAuthoringFixtures` | 87 | commanding |
| `cadence_reads` | `Cadence.Support.DashboardInvalidCapabilitiesAdapter` | 26 | workspace |
| `cadence_reads` | `Cadence.Reads.Dashboards.EngineFixtures` | 275 | workspace |
| `cadence_reads` | `Cadence.GroupReleaseFixtures` | 219 | commanding |
| `cadence_reads` | `Cadence.Reads.Dashboards.DocumentStoreFixtures` | 198 | workspace |
| `cadence_reads` | `Cadence.Support.DashboardSourceContractAdapter` | 182 | workspace |
| `cadence_reads` | `Cadence.Reads.Dashboards.Sources.OperationalObservablesReplayFixtures` | 613 | workspace |
| `cadence_reads` | `Cadence.DataSourcesFixtures` | 403 | data_connections |
| `cadence_reads` | `Cadence.MissionModelFixtures` | 128 | models |
| `cadence_reads` | `Cadence.Reads.TestPorts` | 51 | workspace |
| `cadence_reads` | `Cadence.Support.DashboardSourceTestAdapter` | 216 | workspace |
| `cadence_reads` | `Cadence.CommandHistoryFixtures` | 86 | commanding |
| `cadence_reads` | `Cadence.Reads.Dashboards.Sources.TelemetryFixtures` | 172 | workspace |
| `cadence_reads` | `Cadence.CommandGroupFixtures` | 404 | commanding |
| `cadence_reads` | `Cadence.ExactCommandAuthoringFixtures` | 127 | commanding |
| `cadence_reads` | `Cadence.Reads.Dashboards.ReadinessFixtures` | 16 | workspace |
| `cadence_reads` | `Cadence.Reads.Dashboards.DataLinkResolverFixtures` | 378 | workspace |
| `cadence_reads` | `Cadence.Reads.Dashboards.SourceRegistryFixtures` | 396 | workspace |
| `cadence_reads` | `Cadence.Reads.Dashboards.Sources.OperationalObservablesFixtures` | 363 | workspace |

## Appendix D: off-convention test files in the layer apps (to find with `tests_of.exs`)

Counted by first module not following `<Feature>Test`: `cadence_reads` 53 (for example `FleetStatusDegradedTest`,
`RoutingRuleGroupsTest`, `EventLogContextNamesTest`, `MissionTimelinePagingTest`), `cadence_control` 23 (`UplinkCLCWReadinessTest`,
`MonitoringApplyTest`, `ActivationAuthorSeparationTest`, `Integration.Configuration.*`), `cadence_management` 10,
`cadence_data` 7, `cadence_platform` 7, root 10 (integration), web 184 and simulator 46 (not moved; their
references change). Platform-named tests inside other apps (`Cadence.Platform.JobsOutcomeUnknownTest` in
`cadence_data`, `Cadence.Platform.StoredHashGuardTest` in `cadence_management`, `AccountsPendingInvitationsTest`...)
belong in `cadence_platform` if they can compile there, otherwise they are cross-area tests that the lowest
home rule places; X1 relocates them.
