# D1 ◆ `packages/cadence_contributions`: design
Status: DESIGN

Brief: `X0-design.md` section 9 "D1" and D-7, plus the 16 edges (89 file pairs) that section 8 assigns to D1.
Read with S5a (kinds), S5b (audit sources, mission events), S7b (settings sections) and X1 (move tool).
Everything below was checked against the files at `areas/integration` 1a502a162; the architecture check was
run first and gives the "before" (52 cross-area edges, 1 role edge, 1 cycle, 0 unmapped, 0 library-purity violations).

## 0. Summary

1. **One new library package**, `packages/cadence_contributions` (app `:cadence_contributions`, namespace
   `Cadence.Contribution.*`, tag `{:layer, :foundation}`, one dependency: `cadence_boundary`). `Layer.contribution?/1`
   already classifies the namespace as `:library`, so `LibraryPurity` applies and area checks ignore it.
2. **It takes 15 dashboard modules (3,659 lines), the mission-event entry, the audit source contract and event shape,
   the three settings-section contracts, and one new contract** (`RuntimeActivityOutcomes`). About 4,100 lines, all pure.
   Section 1 gives the closure and what stays behind.
3. **Four things are not a pure move** and are the real work (section 2): the adapter-policy lookup inside
   `Frame` and `PlannedSourceRequest`; `RuntimeCacheKey` (stays in Workspace; kinds call `Cadence.Boundary.Fingerprint`);
   `SourceFreshness.resolve_policy` and `ProductPolicy.metric_history_product_family` (each split); and the verifier-outcome
   column of `RuntimeActivity`.
4. **The interval core** (5 modules, 872 lines) moves to `Cadence.Platform.OperationalEvents.Intervals.*`;
   `Snapshots` splits per kind (section 3).
5. After D1: the 16 edges are gone (52 -> 36 cross-area edges, nothing added; section 6). No behaviour changes: the
   dashboard results, observable ids, revisions and fingerprints are identical (section 7).
6. **Two small tool/infra edits** (listed under "Out-of-scope edits" in section 9): `move.exs` learns `@ <package>`;
   CI gets the package's test step.
7. **Size L, one node.** A fallback split is in section 10 if the first gate run shows too much churn.

Decisions for the orchestrator are collected in section 11.

## 1. What moves: the closure

### 1.1 Method

Start from what the five kind features and the three event producers actually name (the 89 file pairs), then
follow references until a module either is pure or has to stay. A module is **pure** if it uses no Repo, Ecto, process,
ETS, PubSub, `Application.*_env`, and names no module under `apps/` (`LibraryPurity`). I built the closure with a reference
scan over `apps/*/lib` and checked the result by reading each module. Documentation and `@typedoc` mentions were
not followed.

### 1.2 Dashboard contract and value types (move)

| Today | Lines | New (package) | External names it uses | Pure? |
|---|---|---|---|---|
| `Reads.Dashboards.Sources.OperationalObservables.Kind` | 81 | `Cadence.Contribution.Dashboards.ObservableKind` | `Frame`, `PlannedSourceRequest` | yes |
| `Reads.Dashboards.Frame` | 113 | `...Dashboards.Frame` | `ContractNormalization`; `Frame.sources/1` calls `Platform.ExtensionPorts` and `Flight.DataSources.AdapterRegistry` | **no, fixed in 2.1** |
| `Reads.Dashboards.Field` | 56 | `...Dashboards.Field` | `ContractNormalization` | yes |
| `Reads.Dashboards.PlannedSourceRequest` | 211 | `...Dashboards.PlannedSourceRequest` | `ContractNormalization`, the four contexts; `logical_sources/1` calls `SourceRegistry.AdapterSelection` (Platform env) | **no, fixed in 2.1** |
| `Management.Dashboards.Contracts.ScopeContext` | 368 | `...Dashboards.ScopeContext` | `Platform.Params.maybe_put/3` | no, fixed in 2.2 |
| `Management.Dashboards.Contracts.TimeContext` | 161 | `...Dashboards.TimeContext` | same | no, fixed in 2.2 |
| `Management.Dashboards.Contracts.DataContext` | 213 | `...Dashboards.DataContext` | same | no, fixed in 2.2 |
| `Management.Dashboards.Contracts.LimitContext` | 93 | `...Dashboards.LimitContext` | same | no, fixed in 2.2 |
| `Reads.Dashboards.DataLinks` | 723 | `...Dashboards.DataLinks` | `Platform.Params.maybe_put/3` | no, fixed in 2.2 |
| `Reads.Dashboards.DataLinks.EvidenceRefs` | 797 | `...Dashboards.DataLinks.EvidenceRefs` | none | yes |
| `Reads.Dashboards.DataLink` | 224 | `...Dashboards.DataLink` | `ContractNormalization` | yes |
| `Reads.Dashboards.EvidenceRef` | 144 | `...Dashboards.EvidenceRef` | `ContractNormalization` | yes |
| `Reads.Dashboards.ExplorationSampleValue` | 81 | `...Dashboards.ExplorationSampleValue` | none | yes |
| `Reads...OperationalObservables.LatestFreshness` | 71 | `...Dashboards.LatestFreshness` | `SourceFreshness.resolve_policy/1` | **no, fixed in 2.4** |
| `Reads...OperationalObservables.OperationalMetricFrames` | 323 | `...Dashboards.OperationalMetricFrames` | `ProductPolicy.metric_history_product_family/1` (reads the kind registry, i.e. app env) | **no, fixed in 2.5** |

The scan ends here: nothing else is reachable from these 15 modules. In particular, `Frame`, `PlannedSourceRequest`
and the kinds do **not** reach `Document`, `DashboardResolveRequest`, `SourceActions`, `ResolveWarning`,
`ResolvedSourceBinding` or `WidgetDef`; those appeared in a first, over-wide scan only through `RuntimeCacheKey`
(see 2.3).

### 1.3 What stays behind in Workspace, and the pure type that replaces it

| Stays | Why (the impure or too-wide part) | What the package has instead |
|---|---|---|
| `Reads.Dashboards.RuntimeCacheKey` | `plan/2` takes a `Document` and a `DashboardResolveRequest`; `source_result/2` names `Data.SourceWatermarks...SourceWatermark`. It reaches 12 more modules (`Document`, `Placement`, `Section`, `WidgetRegistry`, ...). | Nothing. Kinds only call its `fingerprint/1`, which is `Cadence.Boundary.Fingerprint.canonical_url_sha256/1`; the kinds call that (2.3). |
| `Reads.Dashboards.SourceFreshness` | classifies `SourceWatermark` (Data) and builds `ResolveWarning` via `SourceActions` | `Cadence.Contribution.Dashboards.FreshnessPolicy` (policy parsing and merging only, 2.4) |
| `Reads.Dashboards.SourceRegistry.AdapterSelection` | `Application` env through `Platform.ExtensionPorts.adapter_policy/0` | the type modules take the list of logical sources as an argument (2.1) |
| `Reads...OperationalObservables.{Kinds, ProductPolicy, RevisionPolicy, AggregateProducts}` and the source | `Kinds` reads `config :cadence_reads, :operational_observable_kinds`; the policies read `Kinds` | `ObservableKind` is the behaviour they implement against |
| `Management.Dashboards.Contracts.{Document, Placement, Section, WidgetDef, WidgetRegistry, WidgetType, WidgetFrameContract, OperationalObservable, ValidationResult, PlacementEditor, ...}` | not in the closure of any kind. `WidgetDef` also reads `ExtensionPorts` and `Document` names `Management.Dashboards`. | Nothing: they are authoring contracts of Workspace. |
| `Reads.Dashboards.{DashboardResolveRequest, DashboardAction, ResolveWarning, ResolvedSourceBinding, SourceActions, ...}` | engine types, not named by a kind or contribution | Nothing |
| `Reads.MissionEvents` (+ `Projection`, `MissionEventRow`, `Run`, `RebuildRunRow`) | Repo | only `Entry` moves (1.4) |
| `Reads.OrganizationAudit` (+ `Projection`, `Sources`, `EntryRow`, `BuildRow`, 15 sources) | Repo; the sources move to their areas in the E nodes | only `Source` and `Event` move (1.4) |
| `Management.Settings`, `Management.Applications.{Registry, ...}`, `ApplicationDefinition` | Repo, Application env | only the three section contracts move (1.4) |

### 1.4 Event, audit and settings contracts (move)

| Today | Lines | New (package) | Notes |
|---|---|---|---|
| `Reads.MissionEvents.Entry` | 176 | `Cadence.Contribution.MissionEvents.Entry` | the row both producers (`Reads.ConfigRevisionEvents`, `Reads.OffPlanBookingEvents`) build; pure. The 7 test files and 12 lib files that name it follow by rewrite. |
| `Reads.OrganizationAudit.Contracts.Source` | 23 | `Cadence.Contribution.Audit.Source` | behaviour `entries_since/3`, as is |
| `Reads.OrganizationAudit.Event` | 42 | `Cadence.Contribution.Audit.Event` | pure map builder used by all 15 sources |
| `Management.Applications.Contracts.SettingsSectionSource` | 11 | `Cadence.Contribution.Settings.SectionSource` | behaviour `settings_sections/0` |
| `Management.Applications.Contracts.SettingsSectionDefinition` | 92 | `Cadence.Contribution.Settings.SectionDefinition` | struct, `field/4`, `enum_field/4`, `ratio_field/3`, `validate/1`; pure |
| `Management.Applications.SettingsProvider` | 9 | `Cadence.Contribution.Settings.Provider` | the `save/4` callback names `Platform.Auth.Contracts.Scope.t()`; in a library it is `struct()` (docs say "the caller's `Scope`"). A type change only. |

New module: `Cadence.Contribution.RuntimeActivityOutcomes` (2.6). New helper: `Cadence.Contribution.Maps.maybe_put/3` (2.2).

`ApplicationDefinition` (Fleet) keeps `settings_sections: [SectionDefinition.t()]` and aliases the package.

**Mission-event producer contract.** X0 says "the mission-event producer contract (`Reads.MissionEvents` rows)". The two
producers are called by name from `MissionTimeline`, `EventLog.*` and `EventSentences`; nothing registers them, so a
behaviour would have no reader. D1 moves the row (`Entry`), which is the only thing that made the producers name
Workspace, and adds no `Producer` behaviour (decision 11.3).

### 1.5 Package contents

```
packages/cadence_contributions/
  mix.exs                        deps: {:cadence_boundary, path: "../cadence_boundary"}; tag {:layer, :foundation}
  lib/cadence/contribution/
    maps.ex                      maybe_put/3
    runtime_activity_outcomes.ex behaviour (2.6)
    dashboards/                  the 15 modules of 1.2 + freshness_policy.ex
    mission_events/entry.ex
    audit/{source,event}.ex
    settings/{section_source,section_definition,provider}.ex
  test/test_helper.exs, test/support/unit_case.ex   (same shape as the other packages)
```
`.gitignore` as in `cadence_flight_types`. Registered in root `mix.exs` `@other_apps`, depended on by `cadence_management`,
`cadence_reads` and the root (`apps/cadence`, for `smoke/data_sources/byo_questdb.ex`); `cadence_web` and the others get it if
the compile gate says so. CI gets a `cadence_contributions` step in the package test job.

## 2. The five non-mechanical changes

### 2.1 The adapter policy: `Frame` and `PlannedSourceRequest` take the logical sources

`Frame.normalize/2` and `PlannedSourceRequest.normalize/2` resolve the known `logical_source` atoms through
`opts[:data_source_adapter_policy]`, defaulting to `ExtensionPorts.adapter_policy()`, which reads Application env. A
library cannot.

- Package: `Frame.normalize(frame, logical_sources)` and `Frame.new(attrs, logical_sources)`;
  `PlannedSourceRequest.normalize(request, logical_sources)` and `new/2`. The second argument is a **required**
  `[atom()]` (a default of `[]` would silently turn every source into `nil`). `Frame.sources/1` and
  `PlannedSourceRequest.logical_sources/1`, `logical_source?/2` are removed.
- Callers (about 10 lib files and 12 test files) pass `AdapterSelection.logical_sources(opts)`, which is exactly
  the old computation (`opts |> adapter_policy() |> AdapterRegistry.logical_sources()`). Lib callers:
  `dashboard_contract.ex` (3 `Frame`, 6 `PlannedSourceRequest`, 5 `logical_sources`), `frame_materializer`,
  `placement_frames`, `source_registry`, `source_registry/provenance`, `source_result`, `workspace_frame` (2),
  `dashboard_resolve_result`, `source_registry/contract_validation`, root `smoke/data_sources/byo_questdb.ex`.
- This is a signature change, not a wrapper: no function delegates to the old one. The pure normalizers stay
  in the type modules, where `Field.new/normalize` also stays.
- `planned_source_request_test.exs` asserts the same results with the new call shape (it builds the synthetic adapter
  policy, takes its logical sources, passes them). It stays in Reads (uses `ExtensionPorts`, `SourceCapabilities`, `WidgetDef`).

### 2.2 `Platform.Params.maybe_put/3`

Five moved modules `import Cadence.Platform.Params, only: [maybe_put: 3]` (the four contexts and `DataLinks`). Platform cannot be a package dependency, and `Params` has 45 other users. The package gets
`Cadence.Contribution.Maps.maybe_put/3` (two clauses, identical). `Platform.Params.maybe_put/3` stays for its other users.
Two copies of a two-line function is the price of keeping the library free of Platform.

### 2.3 `RuntimeCacheKey` stays; kinds call the fingerprint directly

The kinds (9 files) call only `RuntimeCacheKey.fingerprint/1`, whose body is `Fingerprint.canonical_url_sha256(value)`.
Moving the whole module would drag `Document`, the widget registry and `SourceWatermark` into the package. So `RuntimeCacheKey` stays
in Workspace untouched, and the kinds call `Cadence.Boundary.Fingerprint.canonical_url_sha256/1`. Same function, same
input, same output, so every revision fingerprint is unchanged (S5a pinned them). This is also the answer to "does a
rename change a fingerprint": `canonicalize/1` turns structs into maps with `Map.from_struct`, so module names never
reach the hash (checked in `Cadence.Boundary.Fingerprint`).

If this were not done, 7 of the 89 file pairs would remain (`... -> Reads.Dashboards.RuntimeCacheKey`).

### 2.4 `FreshnessPolicy` out of `SourceFreshness`

`LatestFreshness` (moves) calls `SourceFreshness.resolve_policy/1`, whose body is policy parsing and merging
(`normalize_policy`, `normalize_policy_key`, `normalize_stale_after`, `merge_policy`, `get_attr`: about 55 lines, no watermark).
`SourceFreshness` also uses `normalize_policy/1` privately in `annotate/4`.

- New `Cadence.Contribution.Dashboards.FreshnessPolicy` with `resolve/1` (was `resolve_policy/1`) and `normalize/1`
  (the former private `normalize_policy/1`), and the private helpers.
- `SourceFreshness` calls `FreshnessPolicy.normalize/1` in `annotate/4` and loses the moved code. The two
  callers of `resolve_policy` (`LatestFreshness`, `source_result_annotation.ex:118`) call `FreshnessPolicy.resolve/1`.
- New unit test in the package for `resolve/1` and `normalize/1`: today's cases (atom and string keys, integer and
  numeric-string `stale_after_ms`, invalid values dropped, merge takes the smaller). `source_freshness`
  behaviour is covered by the existing `source_health_test`, `source_watermarks_test`, `source_result_*` tests.

### 2.5 `OperationalMetricFrames.history`: the product family comes from the caller

`OperationalMetricFrames` (moves) sets `meta.product_family` from `ProductPolicy.metric_history_product_family(observable_id)`,
which looks the observable up in `Kinds.products(:raw_series)`, i.e. in the Application-env registry.

- New signature: `history(request, rows, capability, product_family, source_context)`. The three kinds that call it pass
  the `:product_family` their own raw-series product already declares: `LinkRf` `:link_rf`, `TransportBitrate`
  `:transport_bitrate`, `IngressProcessingLatency` `:runtime_ingress` (lines 100, 44, 49 of those files).
- Same value as the lookup returns today: each observable is in exactly one raw-series product, the caller's. The
  `:operational_metric` fallback in `ProductPolicy` is for ids no kind backs, which the three callers never pass.
  `ProductPolicy.metric_history_product_family/1` stays (the capability catalog uses it). S5a's catalog dumps
  and `operational_observables_kinds_test` are the check.

### 2.6 `RuntimeActivityOutcomes`: the verifier-outcome column becomes a contribution

Today `Reads.RuntimeObservables.RuntimeActivity` (mission runtime) calls `Control.Commanding.list_command_verifier_instances/3`
per release attempt (`default_command_verifier_instances/3`, line 476). That is the mission_runtime -> commanding edge.

- **Contract** (package), `Cadence.Contribution.RuntimeActivityOutcomes`:
  `@callback outcomes(organization_id :: binary(), mission_id :: binary(), release_attempt_ids :: [binary()]) :: [struct() | map()]`.
  It returns what the old default returned: the command verifier instances for those attempts, one per instance, in
  attempt order. `RuntimeActivity` already reads them by attribute (`attr/2`), so a struct and a map both work.
- **Implementation (Commanding):** new `Cadence.Reads.CommandObservables.RuntimeActivityOutcomes` (feature already mapped
  to commanding/read) implements it as `Enum.flat_map(ids, &Commanding.list_command_verifier_instances(org, mission, command_release_attempt_id: &1))`:
  the old code moved verbatim.
- **Registration:** `config :cadence_reads, :runtime_activity_outcomes, Cadence.Reads.CommandObservables.RuntimeActivityOutcomes`
  in `apps/cadence_reads/config/layer.exs` next to `:operational_observable_kinds`, same layer, same as S5a did. X0
  names the final key `:cadence_mission_runtime, :runtime_activity_outcomes` in the root block: E1 renames it, and E10
  moves the line into the root block when Commanding leaves Reads (the implementation then names a downstream module). Recorded as a follow-up.
- **Reader:** `RuntimeActivity.default_command_verifier_instances/3` keeps its guard (`[]` ids -> `[]`, no lookup),
  then calls `Application.get_env(:cadence_reads, :runtime_activity_outcomes)`; unset means `[]` (a deployment without
  Commanding has no outcomes; the dashboard column is empty). The existing `:command_verifier_instances_fun` option, the test seam, is unchanged.
- **Result identical.** With the line set (always, in every env config of the repo), the dashboard rows and
  `transport_revision` input are the same lists as before.
- New tests: `runtime_activity_outcomes_test` (reads): registered module is called with (org, mission, ids) and its
  result attached; unset gives `[]`; `[]` ids never reach the module; the Commanding implementation returns the same
  instances as calling `Commanding.list_command_verifier_instances/3` per id (DataCase fixtures from the existing
  runtime activity tests).

## 3. `OperationalIntervals`: the core to Platform, `Snapshots` split

### 3.1 The core

`Reads.OperationalIntervals.{EffectiveInterval, Filters, Observables, ObservableMetrics, Transport}` (872 lines) read
only `Platform.OperationalEvents` and `...OperationalEvents.Contracts.Event` (checked: no other `Cadence.*` names).
They move to `Cadence.Platform.OperationalEvents.Intervals.*` in `cadence_platform` (exact rules, one per module).

Stay in Reads (Workspace feature `Reads.OperationalIntervals`): `BindingSets` (uses `Management.Governance`),
`CatalogRevisions`, `SourceBindings`, `SourceHealth`. They use `EffectiveInterval` and `Filters`, so they now name
Platform, which a Workspace module may. Their callers inside Workspace follow by rewrite.

The tests `observable_families_test` and `transport_test` build events from `Data.Runtime.Contracts` and use `DataCase`,
so they cannot compile in `cadence_platform` and stay in `cadence_reads`. `move.exs` derives
`...TransportTest -> ...Intervals.TransportTest @ cadence_platform` for the one named after its module; the implementer moves
that file back by hand (noted in the report, same as S7b did for unconventional tests).

Note for the Platform charter ("no flight logic"): `Observables` has `connection_state_intervals`, `link_rf_state_intervals`
and similar. X0 decided the core is Platform's (it reads only `Platform.OperationalEvents`); D1 does not rename the functions.

### 3.2 `Snapshots` split per kind

`Snapshots` is called only by the kinds (`ground_network_observables` 4 files, `telemetry_observables` 1; nothing else).
Its 245 lines are (a) option shaping and two generic conversions that every kind shares, (b) per-kind lists of observable ids
and snapshot shapes.

| Piece | Used by | Goes to |
|---|---|---|
| `metric_sample_opts/2`, `state_interval_opts/2`, `historical_order/1`, `maybe_add_latest_at/2`, `attr/2` (option shaping) | all | new `Cadence.Platform.OperationalEvents.Intervals.Snapshots` (generic) |
| `metric_snapshots/4` and `metric_snapshot/1` (one OperationalEvents sample -> the stable metric map) | transport bitrate, link RF metric (Ground network), ingress latency (Telemetry) | same Platform `Snapshots`, as `Snapshots.metric(org, mission, observable_ids, opts)` |
| `state_intervals(org, mission, observable_ids, opts, interval_fun)` (the `Observables.*_intervals` call with `state_interval_opts`) | connection, antenna pointing, RF lock and frame sync | same Platform `Snapshots`, taking the `Observables` function to call |
| `@connection_observable_ids`, `@antenna_pointing_...`, `@link_rf_*`, `@bitrate_...`; `connection_snapshot/1`, `antenna_pointing_snapshot/1`, `rf_lock_snapshot/1`, `rf_frame_sync_snapshot/1`, `state_snapshot/2` | Ground network only | new `Cadence.Reads.GroundNetworkObservables.Snapshots` (functions `connection/3`, `antenna_pointing/3`, `transport_bitrate/3`, `link_rf_lock/3`, `link_rf_frame_sync/3`, `link_rf_metric/3`; same names and arities as today so the kinds only change the alias) |
| `@ingress_latency_observable_ids`, `ingress_latency/3` | Telemetry only | private to `Reads.TelemetryObservables.IngressProcessingLatency` (one function: `Snapshots.metric(org, mission, ["ingress.processing_latency_ms"], opts)`) |

The kinds' `*_snapshots_fun` options and `&Snapshots.fun/3` captures keep working (`&GroundNetworkObservables.Snapshots.connection/3`).
`Reads.OperationalIntervals.Snapshots` is deleted. Result maps are produced by the same code, key for key.

## 4. Module mapping and move manifest plan

### 4.1 Manifest `areas/scripts/D1/moves.txt` (one pure-move commit)

```
# Dashboard contract and value types
Cadence.Reads.Dashboards.Sources.OperationalObservables.Kind            -> Cadence.Contribution.Dashboards.ObservableKind @ cadence_contributions
Cadence.Reads.Dashboards.Frame                                          -> Cadence.Contribution.Dashboards.Frame @ cadence_contributions
Cadence.Reads.Dashboards.Field                                          -> Cadence.Contribution.Dashboards.Field @ cadence_contributions
Cadence.Reads.Dashboards.PlannedSourceRequest                           -> Cadence.Contribution.Dashboards.PlannedSourceRequest @ cadence_contributions
Cadence.Reads.Dashboards.DataLinks.*                                    -> Cadence.Contribution.Dashboards.DataLinks.* @ cadence_contributions
Cadence.Reads.Dashboards.DataLinks                                      -> Cadence.Contribution.Dashboards.DataLinks @ cadence_contributions
Cadence.Reads.Dashboards.DataLink                                       -> Cadence.Contribution.Dashboards.DataLink @ cadence_contributions
Cadence.Reads.Dashboards.EvidenceRef                                    -> Cadence.Contribution.Dashboards.EvidenceRef @ cadence_contributions
Cadence.Reads.Dashboards.ExplorationSampleValue                         -> Cadence.Contribution.Dashboards.ExplorationSampleValue @ cadence_contributions
Cadence.Reads.Dashboards.Sources.OperationalObservables.LatestFreshness -> Cadence.Contribution.Dashboards.LatestFreshness @ cadence_contributions
Cadence.Reads.Dashboards.Sources.OperationalObservables.OperationalMetricFrames -> Cadence.Contribution.Dashboards.OperationalMetricFrames @ cadence_contributions
Cadence.Management.Dashboards.Contracts.ScopeContext                    -> Cadence.Contribution.Dashboards.ScopeContext @ cadence_contributions
Cadence.Management.Dashboards.Contracts.TimeContext                     -> Cadence.Contribution.Dashboards.TimeContext @ cadence_contributions
Cadence.Management.Dashboards.Contracts.DataContext                     -> Cadence.Contribution.Dashboards.DataContext @ cadence_contributions
Cadence.Management.Dashboards.Contracts.LimitContext                    -> Cadence.Contribution.Dashboards.LimitContext @ cadence_contributions
# Events, audit, settings
Cadence.Reads.MissionEvents.Entry                                       -> Cadence.Contribution.MissionEvents.Entry @ cadence_contributions
Cadence.Reads.OrganizationAudit.Contracts.Source                        -> Cadence.Contribution.Audit.Source @ cadence_contributions
Cadence.Reads.OrganizationAudit.Event                                   -> Cadence.Contribution.Audit.Event @ cadence_contributions
Cadence.Management.Applications.Contracts.SettingsSectionSource         -> Cadence.Contribution.Settings.SectionSource @ cadence_contributions
Cadence.Management.Applications.Contracts.SettingsSectionDefinition     -> Cadence.Contribution.Settings.SectionDefinition @ cadence_contributions
Cadence.Management.Applications.SettingsProvider                        -> Cadence.Contribution.Settings.Provider @ cadence_contributions
# The interval core
Cadence.Reads.OperationalIntervals.EffectiveInterval  -> Cadence.Platform.OperationalEvents.Intervals.EffectiveInterval @ cadence_platform
Cadence.Reads.OperationalIntervals.Filters            -> Cadence.Platform.OperationalEvents.Intervals.Filters @ cadence_platform
Cadence.Reads.OperationalIntervals.Observables        -> Cadence.Platform.OperationalEvents.Intervals.Observables @ cadence_platform
Cadence.Reads.OperationalIntervals.ObservableMetrics  -> Cadence.Platform.OperationalEvents.Intervals.ObservableMetrics @ cadence_platform
Cadence.Reads.OperationalIntervals.Transport          -> Cadence.Platform.OperationalEvents.Intervals.Transport @ cadence_platform
```
Test rules (derived `<Old>Test -> <New>Test`, inheriting the app): the manifest adds exact rules for the tests that can compile in the package
(4.3). `Snapshots` is not in the manifest: it is split by hand in the fix commit (3.2) because it has no 1:1 target.
The area map is not touched by the tool for libraries; `Reads.OperationalIntervals` and `Platform.OperationalEvents`
keep their entries.

**Tool change needed (first commit).** `move.exs` resolves `@ <app>` to `apps/<app>` only (`app_issues/2` and `project_for/3`).
D1 extends both to `packages/<name>` when `apps/<name>` does not exist and adds a case to `move_test.exs`
(move into a package, replay is a no-op, unknown name is an error). `MOVES.md` gets one line.

### 4.2 Commit order

1. `[D1] move tool: @ <package>`; package skeleton (`mix.exs`, test helper, root `mix.exs`, CI step, deps in management/reads/root); package compiles empty.
2. `[D1] move the contribution contracts into the package` and `[D1] move the interval core into Platform`: tool runs only; commit even if it does not compile (as S5a/S7b did), because the fixes below depend on the rewritten names.
3. `[D1] frame and planned request take the logical sources` (2.1), `[D1] Maps.maybe_put` (2.2), `[D1] kinds fingerprint through Boundary` (2.3), `[D1] FreshnessPolicy` (2.4), `[D1] metric history product family` (2.5).
4. `[D1] split OperationalIntervals.Snapshots per kind` (3.2).
5. `[D1] RuntimeActivityOutcomes` (2.6).
6. Tests moved into the package, credo, docs (`CLAUDE.md` package row, `docs/architecture/context-dependency-policy.md` list, `docs/apogee/api/inventory.md` by rewrite), gate, report.

### 4.3 Tests that move into the package

A test moves only if it compiles with `cadence_boundary` and the package alone (`use Cadence.UnitCase` becomes the package's copy of it; assertions unchanged):
`management/.../contracts/scope_context_test` (83 lines), `data_context_test` (38), `reads/.../dashboards/data_links_test` (619), `evidence_ref_test` (94).
`planned_source_request_test` (needs `ExtensionPorts`) and `result_contracts_test` (needs `SourceWatermark`) stay in Reads. The implementer checks the first four by compiling them in the package; any that fails to compile stays where it is.

## 5. How each of the 16 edges disappears

Counts are the checker's "file(s)" per edge (89 in total). Every row ends in the same state: the kind or producer names
`Cadence.Contribution.*`, `Cadence.Platform.*` or `Cadence.Boundary.*`, never Workspace.

| Edge | n | The module it named | After |
|---|---|---|---|
| `CommandObservables -> Management.Dashboards` | 1 | `ScopeContext` | `Contribution.Dashboards.ScopeContext` |
| `CommandObservables -> Reads.Dashboards` | 7 | `Kind`, `LatestFreshness`, `DataLinks`, `Field`, `Frame`, `PlannedSourceRequest`, `RuntimeCacheKey` | the first six move; `RuntimeCacheKey` -> `Boundary.Fingerprint` (2.3) |
| `ContactObservables -> Management.Dashboards` | 1 | `ScopeContext` | as above |
| `ContactObservables -> Reads.Dashboards` | 7 | same seven | same |
| `OffPlanBookingEvents -> Reads.MissionEvents` | 1 | `MissionEvents.Entry` | `Contribution.MissionEvents.Entry` |
| `ConfigRevisionEvents -> Reads.MissionEvents` | 1 | `MissionEvents.Entry` | same |
| `GroundNetworkObservables -> Management.Dashboards` | 6 | `ScopeContext` (six row/kind files) | `Contribution.Dashboards.ScopeContext` |
| `GroundNetworkObservables -> Reads.Dashboards` | 39 | `Kind`, `LatestFreshness`, `OperationalMetricFrames`, `DataLinks`, `Field`, `Frame`, `PlannedSourceRequest`, `RuntimeCacheKey` over 13 files | seven move, `RuntimeCacheKey` -> `Boundary.Fingerprint`; `OperationalMetricFrames.history` gets the product family (2.5) |
| `GroundNetworkObservables -> Reads.OperationalIntervals` | 5 | `Snapshots` (4 files), `Transport` (1) | `Snapshots` split (3.2): the kinds call `GroundNetworkObservables.Snapshots` (same area) and `Platform...Intervals.Snapshots`; `Transport` -> `Platform...Intervals.Transport` |
| `RuntimeObservables -> Control.Commanding` | 1 | `Commanding.list_command_verifier_instances` | `Contribution.RuntimeActivityOutcomes` through the registered module (2.6) |
| `RuntimeObservables -> Management.Dashboards` | 1 | `ScopeContext` | contribution |
| `RuntimeObservables -> Reads.Dashboards` | 6 | `Kind`, `DataLinks`, `Field`, `Frame`, `PlannedSourceRequest`, `RuntimeCacheKey` | five move, fingerprint direct |
| `RawObservations -> Reads.Dashboards` | 1 | `ExplorationSampleValue` | contribution |
| `TelemetryObservables -> Management.Dashboards` | 2 | `Contracts` (alias of `DataContext`, `ScopeContext`) | contribution |
| `TelemetryObservables -> Reads.Dashboards` | 9 | `Kind` (2), `Field`, `Frame` (2), `PlannedSourceRequest` (3), `RuntimeCacheKey`, `OperationalObservables.{LatestFreshness, OperationalMetricFrames}` | as above |
| `TelemetryObservables -> Reads.OperationalIntervals` | 1 | `Snapshots` (ingress latency) | `Platform...Intervals.Snapshots` (3.2) |

Verification of the claim: the "after" of the area section is checked by running the architecture check (section 8); the
implementer reports the 16 lines gone and the total.

Edges that D1 does **not** touch and that the checker may show in a changed form: none are added. The settings registrars
(`Fleet.ActivationPolicy.SettingsSections`, `Contacts.PassReviewSettings.SettingsSections`,
`Fleet.ConfigurationSettings.SettingsSections`) and the 15 audit sources already show no area edge today and now name only the package.

## 6. Area findings (expected)

Before (measured at 1a502a162): 52 cross-area edges, 1 role edge, 1 cycle, 0 unmapped; library purity 0 violations.
After: 36 cross-area edges (52 - 16), 1 role edge (`Data.Telemetry -> Data.SourceWatermarks`, not D1's), 1 cycle, 0 unmapped;
purity 0 violations over the new package. The implementer reports the real numbers. W1 and T1 run in parallel and also remove
or add edges; counts are re-measured on the merged head by the orchestrator.

## 7. Behaviour stays identical

| Concern | How |
|---|---|
| Dashboard results | All new code paths compute what the old ones did: the same functions under new names (types, DataLinks, OperationalMetricFrames), `Fingerprint.canonical_url_sha256` for `RuntimeCacheKey.fingerprint`, the same logical-source list passed in, the same family literal. The ~110 dashboards and observable test files are the proof; none is deleted, weakened or skipped. |
| Fingerprints / revisions | `canonicalize/1` drops struct module names; `metric_history_contracts` and revision fingerprints are pinned by S5a's tests. A scan for `term_to_binary` or `inspect` over the moved structs is part of the implementation (none found in the closure now; `engine.ex:172` only inspects a value in an error message). |
| Ordering | Kind registration and `:order` positions are unchanged (`Kinds`, `config/layer.exs` list untouched). Audit source order (`:organization_audit_sources`) and settings section order (`:settings_sections`) are unchanged; only the behaviour names inside moved modules change. |
| Transactions, authorization, errors | No Repo code moves except `Platform.OperationalEvents` readers, which move whole. No authorization code is touched. The settings `save/4` callback keeps its arity and return. |
| `RuntimeActivityOutcomes` | Same instances in the same order (2.6); the empty-ids guard stays; unset registration -> `[]` (only a deployment without Commanding). |
| Compile-time | Moved structs keep their fields and defaults; `@enforce_keys`, `defstruct` untouched. `mix compile --warnings-as-errors` in every project, with `--force` on `cadence_web` after the struct move (known false type warnings otherwise). |
| String literals | The tool rewrites names in strings. After the run, grep the diff for changed literals (`"Cadence.Reads.Dashboards..."`, `Module.concat`); expected: docs and `docs/apogee/api/inventory.md` only. |

## 8. Library purity

- Names: `Cadence.Contribution.*` never starts with a layer segment (`Management`, `Control`, `Data`, `Platform`, `Reads`).
- No `Ecto`, `Repo`, process, ETS, `:persistent_term`, PubSub, `EventBus`, Application env in any moved module: grepped over all 24 source files, no hits.
- No `apps/` module is named. The four places that did are the ones fixed in section 2: `Platform.Params` (2.2), `ExtensionPorts` and `AdapterRegistry` (2.1), `SourceFreshness` (2.4), `ProductPolicy` (2.5), `Platform.Auth.Contracts.Scope` (1.4, `struct()`).
- `LibraryPurity.scan/1` runs in the architecture check and in `scripts/gate backend`; both must report 0 on the new package. `.workspace.exs` `foundation_boundaries`: the package depends only on `cadence_boundary`.
- `Frame` no longer names `cadence_flight_types`, so the package needs nothing but the boundary library.

## 9. Test plan

**Targeted runs (never a whole layer; full suites at the milestone):**

| App | What |
|---|---|
| `cadence_contributions` (package) | the moved tests of 4.3, and new `freshness_policy_test`, `maps_test` (`maybe_put` nil/non-nil), a `frame_test`/`planned_source_request_test` case for `normalize(_, logical_sources)` (known atom, string, unknown -> nil, nested `source_dependencies`) |
| `cadence_reads` | **everything under `test/cadence/reads/dashboards`** (98 files, 41,800 lines: engine, sources, source registry, data links, runtime cache, exploration, freshness, evidence, workspace snapshot), `operational_intervals` (7 files, 1,714 lines), `organization_audit` (3 files, 357 lines) plus `organization_audit_projection_test` and `organization_audit_names_test`, `mission_events_test`, `mission_events_runtime_test`, `mission_timeline*`, `event_log_context_names_test`, `event_sentences_test`, `event_density_test`, `config_revision_events_test`, `off_plan_booking_events_test`, `scid_mismatch_*`, `alarm_events_test`, every test naming a kind (`*_observables_*`, `source_registry*`, `operational_observables_kinds_test` pinning the old catalog), `raw_observations` tests, and the new `runtime_activity_outcomes_test` |
| `cadence_management` | `test/cadence/management/dashboards` (authoring, contracts), `settings`, `applications`, `activation_policy`, `pass_review_settings`, `configuration_settings`, `settings_sections_golden_test` (listing order and field specs unchanged) |
| `cadence_platform` | the architecture directory (library purity over the new package, checker, area map, compiled graph) and a compile of the new `Intervals` modules |
| `cadence_web` | dashboard exploration read test, dashboard authoring API test, audit API files (the 13 `organization_audit` files of S5b), `event_api_test`, settings golden/API tests |
| root | `mix test` for files naming `PlannedSourceRequest` (`smoke/data_sources/byo_questdb.ex` is a smoke) and the integration tests that drive dashboards (`root/integration`) if any name the moved modules |

Postgres headroom check before the reads and web runs (more than 20 files).

**Gate:** `GATE_BASE=areas/integration scripts/gate backend`; `scripts/gate all` only if a web decoder or API shape changed (none expected: payloads are unchanged).
Also `mix cadence.architecture.check` in `MIX_ENV=test` from `apps/cadence_web` for before/after area counts, `mix credo --strict`, `mix format` on every touched file, `elixir scripts/refactor/move_test.exs`, `check_test_homes` (new package test dir).

**Out-of-scope edits expected (to list in the report):** `scripts/refactor/move.exs`, `move_test.exs`, `MOVES.md` (package target); root `mix.exs` and CI workflow (package registration and test step); `CLAUDE.md` and `docs/architecture/context-dependency-policy.md` (the package list); test support under `apps/cadence_reads/test/support` (5 files that name moved modules, by rewrite).

## 10. Risks and the split question

| Risk | Mitigation |
|---|---|
| About 170 files rewritten (160 under `cadence_reads`, 18 `cadence_management`) in one commit | the tool does it; the pure move commit is separate from the fixes; credo alias order is handled by the tool |
| Required `logical_sources` argument misses a call site, or a test relies on the old default | compile-time arity errors find every site; the default is deliberately absent |
| A moved test depends on app fixtures | it stays where it is (4.3); nothing is rewritten to make it compile |
| `Observables`/`Transport` tests derived into `cadence_platform` | moved back by hand; the tool reports "does not compile in" only at test time, so the implementer checks `check_test_homes` |
| W1/T1 touching the same files (area map ordering, `docs`) | D1 edits `area_map.exs` not at all; `docs` edits are rewrites only; merge assist with `areas/scripts/D1/moves.txt` |
| `apps/cadence_web` incremental build false type warnings after struct moves | `mix compile --force` before trusting warnings |
| `Platform.Params.maybe_put/3` duplicated | accepted, documented in `Maps` moduledoc |

**Split?** Not needed. If the gate run after commit 3 is red in more than the expected places, split at the seam between the
dashboard types (sections 1.2, 2.1 to 2.5, 3) and the rest (1.4, 2.6): D1a = package + dashboards + intervals (removes
15 of the 16 edges), D1b = events, audit, settings, `RuntimeActivityOutcomes` (removes `RuntimeObservables -> Control.Commanding`
and the two mission-event edges). The orchestrator decides after the first red gate; the design is already ordered that way.

## 11. Decisions for the orchestrator

1. **Namespaces inside the package** (`Contribution.Dashboards.*`, `MissionEvents.Entry`, `Audit.*`, `Settings.*`, top-level `RuntimeActivityOutcomes` and `Maps`) and the rename of `Kind` to `ObservableKind`, `SettingsSection*` to `Settings.Section*`. Say if you want X0's old short names instead.
2. **`Frame.new/2` and `PlannedSourceRequest.new/2` take the list of logical sources** (required), instead of keeping the opts form. This changes about 22 call sites and 12 tests; the alternative (a Workspace-side wrapper that resolves the policy) is a facade the rules forbid.
3. **No `Producer` behaviour for mission events.** Only `Entry` moves. A registered producer list belongs to the node that projects `ConfigRevisionEvents` and `OffPlanBookingEvents` into `reads.mission_events` (the S5b follow-up); D1 would add a behaviour nothing reads.
4. **`RuntimeActivityOutcomes` registers under `:cadence_reads` now** (layer.exs, next to the kinds), and the root-block placement under `:cadence_mission_runtime` that X0 names happens at E1/E10. If you want it in the root block now, `cadence_reads` tests need the line in the reads test config too.
5. **`RuntimeCacheKey` stays in Workspace** and kinds call `Cadence.Boundary.Fingerprint` (2.3).

Decisions to log when implementing: DEC-D1-1 (namespaces and the two renames), DEC-D1-2 (explicit logical sources),
DEC-D1-3 (kinds fingerprint through Boundary; `RuntimeCacheKey` stays), DEC-D1-4 (outcomes registration key and move), DEC-D1-5 (`maybe_put` copy).

## 12. Follow-ups for other nodes

- E1/E10: rename `:runtime_activity_outcomes` to `:cadence_mission_runtime` and move the line to the root block (X0 section 6 gets this row).
- E11 (Workspace): `Reads.OperationalIntervals` keeps four modules; `Platform...Intervals.Observables` still has flight-named functions (Platform charter).
- The mission-event producers (S5b follow-up 3): project into `reads.mission_events`, then a registered producer list.
- `Platform.Params.maybe_put/3` and `Contribution.Maps.maybe_put/3` could be unified if `Params` moves to a package later.
