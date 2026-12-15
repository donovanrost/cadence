# AM1 Area map and checker
Status: DONE

## What changed
- `apps/cadence_platform/priv/architecture/area_map.exs`: the area map, 340 features, one `{area, role}` per line
  (DEC-AM1-1). Per area: platform 57, fleet 49, ground_network 30, telemetry 29, mission_runtime 29, contacts 29,
  models 23, workspace 23, contact_planning 22, attention 22, commanding 14, data_connections 13.
- `Cadence.Platform.Architecture.AreaMap`: loads and validates the map and holds the section 2 matrix.
- `Cadence.Platform.Architecture.Areas`: the areas rules over the same compiled graph as the surface rule
  (`CompiledGraph.load_with_modules!` through `DependencyBoundary`'s inputs; no new extraction).
- `mix cadence.architecture.check`: prints the findings as `info:` lines (or `error:` when blocking), then
  `Architecture areas: N cross-area edges, N role edges, N cycles, N unmapped features.` on the line after the
  boundaries line, so `scripts/gate` (which fails on any non-zero count after `boundaries:`) is untouched
  (DEC-AM1-2). New switch `--areas-strict` makes cross-area, role and cycle findings fail; unmapped features
  (a feature without an entry, an entry without a feature, an invalid entry) always fail.
- Tests: `areas_test.exs` (13 tests: unmapped, stale, invalid, allowed and disallowed edges, platform, attention
  surface, runtime plug-in, the three role rules, cycles, strict) and `area_map_test.exs` (3 tests, incl. the real
  file is valid).
- Messages are one line per finding, sorted, and name the rule, both features with their areas, the file count,
  what the source area may depend on, and the fix.
- `git diff --shortstat areas/integration...HEAD`: see the final message.

## Area findings
Initial counts (the burn-down baseline, on this commit):

    Architecture areas: 167 cross-area edges, 8 role edges, 1 cycles, 0 unmapped features.

An edge is a (source feature, sink feature) pair; its weight is the number of referencing file pairs (280 in total).
The one cycle is every area at once (12 areas; the graph of cross-area edges is one strongly connected component).

Top 20 cross-area edges by weight:

|  # | Edge | Weight |
|---|---|---|
| 1 | Data.Runtime (mission_runtime) -> Data.Telemetry (telemetry) | 25 |
| 2 | Reads.ContactStartAttention (attention) -> Control.Contacts (contacts) | 10 |
| 3 | Data.Runtime (mission_runtime) -> Data.Semantics (telemetry) | 8 |
| 4 | Data.Composition (mission_runtime) -> Data.Telemetry (telemetry) | 6 |
| 5 | Control.Configuration (fleet) -> Control.Commanding (commanding) | 5 |
| 6 | Control.Configuration (fleet) -> Control.Contacts (contacts) | 4 |
| 7 | Control.Contacts (contacts) -> Control.ContactPlanning (contact_planning) | 4 |
| 8 | Control.ModelPromotion (models) -> Management.FleetSnapshot (fleet) | 4 |
| 9 | Control.Providers (ground_network) -> Control.Contacts (contacts) | 4 |
| 10 | Data.Supervisor (mission_runtime) -> Data.Telemetry (telemetry) | 4 |
| 11 | Reads.ListenerRefusalAttention (attention) -> Control.Contacts (contacts) | 4 |
| 12 | Reads.ScidMismatchAttention (attention) -> Control.Contacts (contacts) | 4 |
| 13 | Control.Commanding (commanding) -> Data.Telemetry (telemetry) | 3 |
| 14 | Control.Contacts (contacts) -> Management.ContactPlanning (contact_planning) | 3 |
| 15 | Control.Missions (mission_runtime) -> Control.ActivationExecution (fleet) | 3 |
| 16 | Control.ModelPromotion (models) -> Control.ActivationGenerations (fleet) | 3 |
| 17 | Control.Supervisor (mission_runtime) -> Control.Commanding (commanding) | 3 |
| 18 | Control.Supervisor (mission_runtime) -> Control.Contacts (contacts) | 3 |
| 19 | Reads.ActionQueue (attention) -> Management.GroundStations (ground_network) | 3 |
| 20 | Reads.ArchiveQuarantineAttention (attention) -> Control.Contacts (contacts) | 3 |

By area pair (pairs / file pairs): mission_runtime -> telemetry 10/50 (S3), attention -> contacts 20/47 (S4),
models -> fleet 17/22, fleet -> ground_network 17/21 (S1), mission_runtime -> fleet 8/13, contacts ->
contact_planning 5/11 (S2), commanding -> telemetry 6/9, mission_runtime -> contacts 6/9, attention ->
ground_network 6/8, fleet -> telemetry 7/8 (S1).

The 8 role edges are all runtime features reaching runtime features of other areas (telemetry,
data_connections): Data.Runtime -> Data.Telemetry (20 files) and -> Data.Semantics (8), Data.Composition -> Data.Telemetry (6),
Data.Supervisor -> Data.Telemetry (4) and -> Data.SourceWatermarks (1), Data.Telemetry -> Data.SourceWatermarks (2),
Data.Capabilities -> Data.Telemetry (1), Data.Ingress -> Data.Telemetry (1). They are the S3 output-sink work.
There are no authoring -> runtime or read-referenced findings (Mix already forbids them).

## Behaviour
Nothing but the checker changed. The existing sections report the same 0 on every count
(`0 surface edges, ... 0 config inversion edges`; library purity 0).

## Judgement calls
`research/assignment.tsv` was re-read feature by feature against ADR-026 section 1; 155 of 340 differ from it
(12 are only the rename `data_sources` to `data_connections`). Roles are by layer (Management authoring, Control
orchestration, Data runtime, Reads read, Platform platform). The calls the DAG text does not settle:

- **mission_runtime** gets the whole Data substrate (Runtime, Protocol, ProviderAdapters, Ingress*, Capabilities,
  Dispatch, MissionGenerations, MissionRecords, ProcessNamespace, Cfdp, Contacts, Composition, Supervisor,
  Application, Retention, Replay, ActionRequests, UplinkSessions) and the Control lifecycle (Missions,
  Application, Composition, Supervisor, ProcessNamespace, RuntimeFactConsumer, Replay).
  - The layer supervision modules (`Control.Supervisor/Application/Composition`, `Data.*`, and `Reads.Application/
    Supervisor/Composition` in workspace) start processes of every area, so they produce many cross-area edges.
    They dissolve at E12; S3 decides whether the composition lists are registered.
  - `Data.Retention` is mission_runtime: its decisions are the journal, archive and replay horizon.
- **Control.Ingress and Control.ScidRoutes are fleet** (not mission_runtime): both resolve source endpoints and
  hand exact evidence or routes to the runtime, which is Fleet orchestration pushing into Mission runtime.
- **Control.DeliveryListeners is ground_network** (ADR 1: "delivery listeners"), not mission_runtime.
- **Control.PassResultsCloseOut, UplinkQualification, UplinkReadiness are contacts** (Settlement, Execution).
  `Data.UplinkSessions` stays mission_runtime (ADR: "transport and uplink sessions").
- **Control.Contacts, Management.Contacts**: Control.Contacts is `contacts`. Management.Contacts (provider and
  transport profiles, path templates, link assignments) is `ground_network` (comms), not contacts.
- **Control.ModelPromotion is models** (ADR: "model promotion and its approval gate"); its edges into Fleet's
  activation are S1's.
- **Management.AuthoredHead and AuthoredLayer are models**: the versioned authored monitoring layer is a Mission
  Model layer (`MissionModels` references `AuthoredHead`), though its kinds are Telemetry's.
- **Management.CatalogAuthority is fleet**: it keeps a spacecraft's configuration following its profile's catalog;
  Catalog, CatalogApids, CatalogReimport, CatalogUpload, TelemetryProjection are models.
- **Management.StationConflicts is contact_planning** (ADR 1), not ground_network.
- **Management.Accountability and Management.Extensions are platform** (separation-of-duties identity;
  the extension-package registry). Neither names flight logic; both are candidates to move into Platform.
- **Management.Settings is workspace** (composes sections of every area; S7b makes sections registered).
- **Data.SourceHealth, SourceState, SourceWatermarks are data_connections** (runtime role).
- **Data.Commanding is commanding** (runtime role); `UplinkGateway` is a runtime plug-in of Commanding at S3.
- **Reads**:
  - the 19 `*Attention` sources, `Attention`, `ActionQueue` and `JobOutcomeWords` are attention until S4;
  - `Administration`, `OrganizationMissions`, `ConsoleSample`, `Readiness`, `OperationalState`,
    `OperationalEvidence`, `OperationalIntervals`, `SourceTelemetry`, `MissionHealthSampler`, `FactConsumers`,
    `EventSentences`, `OpsCounts`, `MissionEvents`, `MissionTimeline` are workspace: they compose or aggregate
    across areas;
  - `PlatformDirectory`, `PendingInvitations` and `UserMemberships` read Platform tables only: platform;
  - event-log sentence producers follow their domain (`ContactEndingEvents`, `ScidMismatchEvents`,
    `WindowMoveEvents`, `EventContacts`, `OffPlanBookingEvents` contacts; `WatermarkEvents` data_connections);
  - pass screens are contacts, except `PassGeometry` (predicted geometry) ground_network and `PassBooking`
    (words from the plan) contact_planning; `PlanAlternatives`, `RepairDiff` and `ContactPlanDays` are
    contact_planning; `StationImpact` is contacts (reads bookings); `StationWindowActors`, `Ephemeris`,
    `SpacecraftRouteDocument`, `Comms*`, `TransportProviderOptions`, `ProviderDeliveryGenerations` ground_network;
  - `CommandCatalog` and `CommandEndpoints` are commanding (compose screens); `UplinkContacts` is
    commanding, `CommandCounts` commanding;
  - `ProtocolAnomalies` is mission_runtime (reads the protocol archive); `MissionRuntimeStatus` mission_runtime;
  - the Point reads (`PointCatalog`, `PointInfo`, `PointParameters`, `DerivedPoints`, `PointSearch`,
    `PointConditions`, `PointHistory`, `PointLimitState`), `DurableReceiptCache`, `FleetStatus`,
    `MonitoredParameters`, `LimitBands` are telemetry; `RevisionsInUse`, `RevisionPlans`, `CompositionActors`,
    `Catalog*` (except `CatalogRevisionSpacecraft` and `CatalogRollout`, fleet) are models;
    `ChangeSetOutcome`, `ConfigRevisionEvents`, `EntityNames`, `SpacecraftNames`, `SpacecraftCursor` fleet.
- **Platform**: all 57 are `platform`; `PassPredictionJobs` and `EphemerisUploadJobs` (ground_network),
  `PassReviewSettings` (contacts), `ConfigurationSettings` (fleet) and `PointCatalog` (telemetry) carry a
  `# planned:` comment.

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: exit 0, green (every step ok). The first run was red on one
credo nesting finding in the task's areas printer, fixed before the final run. The architecture check printed
`Architecture areas: 167 cross-area edges, 8 role edges, 1 cycles, 0 unmapped features.` and 0 on every blocking count.

## Targeted tests
`cd apps/cadence_platform && mix test test/cadence/platform/architecture/`: 66 passed (13 new `AreasTest`, 3 new
`AreaMapTest`).

## Out-of-scope edits
None.

## Bugs logged
None.

## Decisions logged
DEC-AM1-1 (map location and format), DEC-AM1-2 (areas line, edge granularity, role and plug-in rules),
DEC-AM1-3 (judgement calls).

## Follow-ups / notes for downstream nodes
- A node that adds, moves or deletes a feature edits `area_map.exs` in the same commit; a feature moved by
  `move.exs` changes its key (`<Layer>.<Feature>`), so the move manifest needs a map edit too (merges line by line).
- Seams own these counts: S1 fleet -> ground_network/telemetry/commanding/contacts and models -> fleet;
  S2 contacts <-> contact_planning and commanding -> contacts; S3 mission_runtime -> telemetry and the 8 role
  edges; S4 attention -> everything (47 file pairs into contacts alone); S5 workspace; S7 the Platform flight features.
- `Reads.CommandCatalog -> Reads.PointCatalog` and the other Reads-to-Reads edges between areas are real: Reads
  dissolves into areas, and those joins are fleet-directory or per-area queries then.
