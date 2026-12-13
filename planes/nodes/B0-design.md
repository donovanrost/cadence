# B0 Dashboards design
Status: DESIGN

Node B0 (◆), branch `planes/B0`. Inputs read: ADR-025, `planes/DAG.md`, `planes/DECISIONS.md` (all), the EV, R1 and L2d reports, `planes/AGENT_GUIDE.md`, the 219 dashboards files (`apps/cadence/lib/cadence/dashboards`, `reads/dashboards`), the web callers, and a compiled file-level graph (`mix xref graph`) of `apps/cadence`. Counts below were computed from that graph and the baseline, not estimated.

## 1. Summary of the decision

The DAG's three-way split is right in shape and wrong in one place: **the "telemetry query engine" is mostly not a data-plane thing.** The 63 files MAP calls `dashboards:data` are the planner's source adapters, its source registry and the frame materializer. They read cross-plane projections (`Reads.OperationalState`, `OperationalEvidence`, `MonitoredParameters`, `ContactStations`, `Reads.Limits`, `Reads.DataSources`) and build dashboard frames. They belong in Reads. What is genuinely data-plane is a **backend-agnostic telemetry series query** (latest, bounded history, decimated envelope, watermark, exact physical sample, identity states), which is already half-built as `Telemetry.HistoryStore`. B2 extracts it as a small sealed Data feature, `Cadence.Data.TelemetryQuery`.

| Layer | Gets | Files |
|---|---|---|
| `Cadence.Management.Dashboards` | definitions, documents, versions, lifecycle, library, playlists, presets, preferences, sharing, snapshots, settings, authoring; plus the definition value types under `Contracts` | 70 (29 of them `Contracts`), about 13.4k lines |
| `Cadence.Data.TelemetryQuery` (new, B2) | the typed series `Query`/`Target`/`Result` contract and its executor over `HistoryStore` backends | about 6 new files, carved out of `Sources.Telemetry` (about 700 lines) |
| `Cadence.Reads.Dashboards` | frame assembly, planner/engine, source registry and adapters, binding resolver, data links and resolver, publish readiness, runtime cache, invalidation, circuit breaker, fact consumer, screens | 149 (26 already there), about 44.7k lines |

Every one of the 219 files has a destination in section 3 (2 are deleted facades, 1 is split). All 367 baseline edges disappear (section 7): 362 by re-homing MAP rows and 5 by real fixes.

## 2. Evidence behind the departure from ADR-025's "engine in Data"

1. **34 of the baseline edges run from the proposed data files into Reads.** 21 of them go to cross-plane operational projections: `Reads.OperationalState` (12), `OperationalState.Snapshots` (5), `OperationalEvidence` (2), `MonitoredParameters` (1), `ContactStations` (1). `OperationalState` alone reads the comms stores, the command queue, contacts, source endpoints, the spacecraft store and `RuntimeHealth`. Data may depend only on Platform and libraries, so the operational-observables sources (25 files, about 8k lines), the events sources (6 files, about 2.6k) and the limits source (6 files, about 3.2k) cannot live there. Moving those projections into Data would pull management and control reads into Data.
2. **261 baseline edges run from the proposed data files into dashboard value types** MAP calls `reads` (`PlannedSourceRequest` 55, `DataLinks` 25, `Frame` 23, `ResolveWarning` 19, `ScopeContext` 18, `Field` 17, ...). Making all of them Data `Contracts` would make Data own dashboard frame semantics.
3. **The TSDB abstraction already exists below the dashboards.** `Telemetry.HistoryStore` is a pluggable backend (policy `%{backend, backend_opts}`, optional callbacks for history, decimated history, watermark, exact physical lookup), selected by the data-source binding. Multiple TSDBs (`project_tsdb_strategy`) means more `HistoryStore` backends and adapter definitions, not a new engine. What the dashboards add on top is a planner-to-store translation (`Sources.Telemetry.QueryOptions`, `PhysicalSampleRequest`, the watermark merge, the identity-state fetch). That translation is the telemetry query contract worth owning in Data.

Rejected options:
- **ADR literal, 63 files to Data.** Fails (1) and (2); it would need Data to read Reads.
- **Everything to Reads, nothing to Data.** Works for the checker but leaves the query contract implicit in a 888-line frame-building module and does nothing for a second TSDB. Kept as a fallback if B2 finds the seam too entangled (question 1).
- **Cache and breaker in Data or Control.** They hold `DashboardResolveResult`, `Frame` and `SourceResult` values built from cross-plane reads; a plane cannot own what it cannot depend on.
- **Publish readiness in Management.** It runs `Engine.plan`, which reads data-source bindings, health and capabilities. Management may not call it.

## 3. Module mapping (all 219 files)

Mechanical rules: management modules become `Cadence.Management.Dashboards.<Same>`; value types that Reads, web, the planner or composition reference become `Cadence.Management.Dashboards.Contracts.<Same>`; Reads modules become `Cadence.Reads.Dashboards.<Same>` (sub-namespaces `Sources.*`, `SourceRegistry.*`, `DataLinkResolver.*`, `DataLinks.*`, `RuntimeInvalidation.*` keep their shape). No last-segment collision exists inside Reads.Dashboards or inside the new Management namespace (checked against the existing 26 files).

Definition types in `Contracts` are the ones the compiled graph shows Reads, web, composition or the planner using: `Document` (18 Reads files), `Placement`, `Section`, `WidgetDef`, `WidgetType`, `WidgetRegistry`, `WidgetFrameContract`, `Version`, `VersionDiff`, `ValidationResult`, the four contexts (`DataContext` 20 users, `ScopeContext` 19, `LimitContext`, `TimeContext`), `TimeRange` (web too), `OperationalObservable` (the registry of observable ids a widget can bind), `DashboardSummary`, `DashboardShare`, `DashboardSnapshot`, `DashboardLibraryVersion`, `DashboardPlaylist`, `LifecycleEvent`, the pure admission helpers `AuthoringInput`, `AuthoringDefaults`, `AuthoringWidget`, `SettingsInput`, `LibraryInput`, `SharedViewContext`, and the dashboards operational-event vocabulary.

Why the MAP guesses move (the `dashboards:*` column was a filename guess): `PublishReadiness*`, `SourceResultAnnotation`, `TelemetryRevisionSummary`, `Annotation*`, `SaveWarnings`, `Capabilities`, `Snapshots`/`SettingsStore`/`SettingsInput` (these write, so they are Management, not Reads), and the widget/context types (Document embeds them, so they are definitions, not Reads).

#### Management.Dashboards (internal to the feature, or reached through its top module)

| old module (`Cadence.Dashboards.` unless shown) | new module | note |
|---|---|---|
| `AsCode` | `Cadence.Management.Dashboards.AsCode` |  |
| `Authoring` | `Cadence.Management.Dashboards.Authoring` |  |
| `AuthoringChanges` | `Cadence.Management.Dashboards.AuthoringChanges` |  |
| `AuthoringErrors` | `Cadence.Management.Dashboards.AuthoringErrors` |  |
| `ComparisonReviewQueue` | `Cadence.Management.Dashboards.ComparisonReviewQueue` |  |
| `ConfigAudit` | `Cadence.Management.Dashboards.ConfigAudit` |  |
| `Creation` | `Cadence.Management.Dashboards.Creation` |  |
| `CurrentVersions` | `Cadence.Management.Dashboards.CurrentVersions` | Publishes a fact instead of calling RuntimeInvalidation. |
| `DashboardDeployment` | `Cadence.Management.Dashboards.DashboardDeployment` |  |
| `DashboardLibraryItem` | `Cadence.Management.Dashboards.DashboardLibraryItem` |  |
| `DashboardLifecycleStatus` | `Cadence.Management.Dashboards.DashboardLifecycleStatus` |  |
| `DashboardUserPreference` | `Cadence.Management.Dashboards.DashboardUserPreference` |  |
| `DirectoryActions` | `Cadence.Management.Dashboards.DirectoryActions` |  |
| `DocumentCodec` | `Cadence.Management.Dashboards.DocumentCodec` |  |
| `DocumentDiff` | `Cadence.Management.Dashboards.DocumentDiff` |  |
| `DocumentStore` | `Cadence.Management.Dashboards.DocumentStore` | `publish_document` takes the readiness check as an argument; publishes a fact instead of calling RuntimeInvalidation. |
| `DocumentStore.DashboardRow` | `Cadence.Management.Dashboards.DocumentStore.DashboardRow` |  |
| `DocumentStore.History` | `Cadence.Management.Dashboards.DocumentStore.History` |  |
| `DocumentStore.LifecycleEventRow` | `Cadence.Management.Dashboards.DocumentStore.LifecycleEventRow` |  |
| `DocumentStore.LifecycleEvents` | `Cadence.Management.Dashboards.DocumentStore.LifecycleEvents` |  |
| `DocumentStore.VersionRow` | `Cadence.Management.Dashboards.DocumentStore.VersionRow` |  |
| `Documents` | `Cadence.Management.Dashboards.Documents` |  |
| `InvestigationPreset` | `Cadence.Management.Dashboards.InvestigationPreset` |  |
| `InvestigationPresets` | `Cadence.Management.Dashboards.InvestigationPresets` |  |
| `InvestigationPresets.PresetRow` | `Cadence.Management.Dashboards.InvestigationPresets.PresetRow` |  |
| `LibraryAuthoring` | `Cadence.Management.Dashboards.LibraryAuthoring` |  |
| `LibraryLifecycle` | `Cadence.Management.Dashboards.LibraryLifecycle` |  |
| `LibraryStore` | `Cadence.Management.Dashboards.LibraryStore` |  |
| `Lifecycle` | deleted | DELETED (defdelegates to DocumentStore). `status/version_action` call `DashboardLifecycleStatus`; the readiness payload moves to Reads. |
| `Management` | `Cadence.Management.Dashboards.Management` | SPLIT in B1 into sharing, library and playlists modules (never `Management.Dashboards.Management`). |
| `Personalization` | deleted | DELETED (defdelegates); callers use the top module. |
| `PlacementEditor` | `Cadence.Management.Dashboards.PlacementEditor` |  |
| `PlaylistAuthoring` | `Cadence.Management.Dashboards.PlaylistAuthoring` |  |
| `PlaylistInput` | `Cadence.Management.Dashboards.PlaylistInput` |  |
| `PlaylistStore` | `Cadence.Management.Dashboards.PlaylistStore` |  |
| `SettingsAuthoring` | `Cadence.Management.Dashboards.SettingsAuthoring` |  |
| `SettingsStore` | `Cadence.Management.Dashboards.SettingsStore` | It writes (the one `reads_write` baseline edge). |
| `Snapshots` | `Cadence.Management.Dashboards.Snapshots` | Writes snapshots. |
| `StatelessAuthoring` | `Cadence.Management.Dashboards.StatelessAuthoring` | `versions/3` moves to `Reads.Dashboards.Versions`; readiness presentation of errors moves to the controller. |
| `UserPreferences` | `Cadence.Management.Dashboards.UserPreferences` |  |
| `UserPreferences.PreferenceRow` | `Cadence.Management.Dashboards.UserPreferences.PreferenceRow` |  |

#### Management.Dashboards.Contracts (definition value types that Reads, web, the planner and composition read)

| old module (`Cadence.Dashboards.` unless shown) | new module | note |
|---|---|---|
| `AuthoringDefaults` | `Cadence.Management.Dashboards.Contracts.AuthoringDefaults` |  |
| `AuthoringInput` | `Cadence.Management.Dashboards.Contracts.AuthoringInput` |  |
| `AuthoringWidget` | `Cadence.Management.Dashboards.Contracts.AuthoringWidget` |  |
| `Contracts.OperationalEvents` | `Cadence.Management.Dashboards.Contracts.OperationalEvents` | One vocabulary stays whole; Reads calls its `from_source_capability_posture`. |
| `DashboardLibraryVersion` | `Cadence.Management.Dashboards.Contracts.DashboardLibraryVersion` |  |
| `DashboardPlaylist` | `Cadence.Management.Dashboards.Contracts.DashboardPlaylist` |  |
| `DashboardShare` | `Cadence.Management.Dashboards.Contracts.DashboardShare` |  |
| `DashboardSnapshot` | `Cadence.Management.Dashboards.Contracts.DashboardSnapshot` |  |
| `DashboardSummary` | `Cadence.Management.Dashboards.Contracts.DashboardSummary` |  |
| `DataContext` | `Cadence.Management.Dashboards.Contracts.DataContext` |  |
| `Document` | `Cadence.Management.Dashboards.Contracts.Document` | Struct plus validation; B1 may split validation into an internal module. |
| `LibraryInput` | `Cadence.Management.Dashboards.Contracts.LibraryInput` |  |
| `LifecycleEvent` | `Cadence.Management.Dashboards.Contracts.LifecycleEvent` |  |
| `LimitContext` | `Cadence.Management.Dashboards.Contracts.LimitContext` |  |
| `OperationalObservable` | `Cadence.Management.Dashboards.Contracts.OperationalObservable` |  |
| `Placement` | `Cadence.Management.Dashboards.Contracts.Placement` |  |
| `ScopeContext` | `Cadence.Management.Dashboards.Contracts.ScopeContext` |  |
| `Section` | `Cadence.Management.Dashboards.Contracts.Section` |  |
| `SettingsInput` | `Cadence.Management.Dashboards.Contracts.SettingsInput` |  |
| `SharedViewContext` | `Cadence.Management.Dashboards.Contracts.SharedViewContext` |  |
| `TimeContext` | `Cadence.Management.Dashboards.Contracts.TimeContext` |  |
| `TimeRange` | `Cadence.Management.Dashboards.Contracts.TimeRange` |  |
| `ValidationResult` | `Cadence.Management.Dashboards.Contracts.ValidationResult` |  |
| `Version` | `Cadence.Management.Dashboards.Contracts.Version` |  |
| `VersionDiff` | `Cadence.Management.Dashboards.Contracts.VersionDiff` |  |
| `WidgetDef` | `Cadence.Management.Dashboards.Contracts.WidgetDef` |  |
| `WidgetFrameContract` | `Cadence.Management.Dashboards.Contracts.WidgetFrameContract` |  |
| `WidgetRegistry` | `Cadence.Management.Dashboards.Contracts.WidgetRegistry` | Fingerprint via `Cadence.Boundary.Fingerprint` (drops the RuntimeCacheKey call). |
| `WidgetType` | `Cadence.Management.Dashboards.Contracts.WidgetType` |  |

#### Reads.Dashboards (engine, registry, sources, resolver, data links, runtime, screens)

| old module (`Cadence.Dashboards.` unless shown) | new module | note |
|---|---|---|
| `Annotation` | `Cadence.Reads.Dashboards.Annotation` |  |
| `AnnotationComposition` | `Cadence.Reads.Dashboards.AnnotationComposition` |  |
| `AnnotationSpan` | `Cadence.Reads.Dashboards.AnnotationSpan` |  |
| `Capabilities` | `Cadence.Reads.Dashboards.Capabilities` | Reads: console session capabilities, derived from Policy. |
| `Contracts` | deleted | DELETED (delegate facade). Document validation is `Contracts.Document.validate/1`; readiness and engine-contract checks go to Reads. |
| `DashboardAction` | `Cadence.Reads.Dashboards.DashboardAction` |  |
| `DashboardContract` | `Cadence.Reads.Dashboards.DashboardContract` |  |
| `DashboardResolveRequest` | `Cadence.Reads.Dashboards.DashboardResolveRequest` |  |
| `DashboardResolveResult` | `Cadence.Reads.Dashboards.DashboardResolveResult` |  |
| `DataLink` | `Cadence.Reads.Dashboards.DataLink` |  |
| `DataLinkInspector` | `Cadence.Reads.Dashboards.DataLinkInspector` |  |
| `DataLinkResolver` | `Cadence.Reads.Dashboards.DataLinkResolver` |  |
| `DataLinkResolver.CommandTargets` | `Cadence.Reads.Dashboards.DataLinkResolver.CommandTargets` |  |
| `DataLinkResolver.EventTargets` | `Cadence.Reads.Dashboards.DataLinkResolver.EventTargets` |  |
| `DataLinkResolver.LimitTargets` | `Cadence.Reads.Dashboards.DataLinkResolver.LimitTargets` |  |
| `DataLinkResolver.OperationalResourceTargets` | `Cadence.Reads.Dashboards.DataLinkResolver.OperationalResourceTargets` |  |
| `DataLinkResolver.SourceStateTargets` | `Cadence.Reads.Dashboards.DataLinkResolver.SourceStateTargets` |  |
| `DataLinkResolver.Support` | `Cadence.Reads.Dashboards.DataLinkResolver.Support` |  |
| `DataLinkResolver.TransportRuntimeTargets` | `Cadence.Reads.Dashboards.DataLinkResolver.TransportRuntimeTargets` |  |
| `DataLinks` | `Cadence.Reads.Dashboards.DataLinks` |  |
| `DataLinks.EvidenceRefs` | `Cadence.Reads.Dashboards.DataLinks.EvidenceRefs` |  |
| `DataSourceRegistry` | `Cadence.Reads.Dashboards.DataSourceRegistry` |  |
| `DataSourceRegistry.HistoricalResolver` | `Cadence.Reads.Dashboards.DataSourceRegistry.HistoricalResolver` |  |
| `Engine` | `Cadence.Reads.Dashboards.Engine` |  |
| `EvidenceRef` | `Cadence.Reads.Dashboards.EvidenceRef` |  |
| `Field` | `Cadence.Reads.Dashboards.Field` |  |
| `Frame` | `Cadence.Reads.Dashboards.Frame` |  |
| `FrameMaterializer` | `Cadence.Reads.Dashboards.FrameMaterializer` |  |
| `HydratedResolveRequest` | `Cadence.Reads.Dashboards.HydratedResolveRequest` |  |
| `LimitSelectedClockAudit` | `Cadence.Reads.Dashboards.LimitSelectedClockAudit` | Writes a platform operational event (open question 4). |
| `PlacementExpansion` | `Cadence.Reads.Dashboards.PlacementExpansion` |  |
| `PlacementFrames` | `Cadence.Reads.Dashboards.PlacementFrames` |  |
| `PlannedRequestValidation` | `Cadence.Reads.Dashboards.PlannedRequestValidation` |  |
| `PlannedSourceRequest` | `Cadence.Reads.Dashboards.PlannedSourceRequest` |  |
| `PublishReadiness` | `Cadence.Reads.Dashboards.PublishReadiness` | Calls the planner, so it cannot be management (Management may not call Reads). |
| `PublishReadinessPayload` | `Cadence.Reads.Dashboards.PublishReadinessPayload` | Presentation of readiness. |
| `PublishReadinessPresentation` | `Cadence.Reads.Dashboards.PublishReadinessPresentation` | Presentation of readiness. |
| `RenderWidget` | `Cadence.Reads.Dashboards.RenderWidget` |  |
| `Resolution` | `Cadence.Reads.Dashboards.Resolution` |  |
| `ResolutionContext` | `Cadence.Reads.Dashboards.ResolutionContext` |  |
| `ResolveRequestHydrator` | `Cadence.Reads.Dashboards.ResolveRequestHydrator` |  |
| `ResolveWarning` | `Cadence.Reads.Dashboards.ResolveWarning` |  |
| `ResolvedSourceBinding` | `Cadence.Reads.Dashboards.ResolvedSourceBinding` |  |
| `RuntimeCache` | `Cadence.Reads.Dashboards.RuntimeCache` | Own supervisor (section 5). |
| `RuntimeCacheKey` | `Cadence.Reads.Dashboards.RuntimeCacheKey` |  |
| `RuntimeComposition` | `Cadence.Reads.Dashboards.RuntimeComposition` |  |
| `RuntimeFactConsumer` | `Cadence.Reads.Dashboards.RuntimeFactConsumer` | Own supervisor; also subscribes to the new dashboard fact. |
| `RuntimeInvalidation` | `Cadence.Reads.Dashboards.RuntimeInvalidation` | Management stops calling it: it publishes a fact instead. |
| `RuntimeInvalidation.Event` | `Cadence.Reads.Dashboards.RuntimeInvalidation.Event` |  |
| `SaveWarnings` | `Cadence.Reads.Dashboards.SaveWarnings` | Derived from readiness. |
| `SourceActions` | `Cadence.Reads.Dashboards.SourceActions` |  |
| `SourceCircuitBreaker` | `Cadence.Reads.Dashboards.SourceCircuitBreaker` | Own supervisor (section 5). |
| `SourceExecutionPolicy` | `Cadence.Reads.Dashboards.SourceExecutionPolicy` |  |
| `SourceExecutionSemantics` | `Cadence.Reads.Dashboards.SourceExecutionSemantics` |  |
| `SourceFacts` | `Cadence.Reads.Dashboards.SourceFacts` |  |
| `SourceFreshness` | `Cadence.Reads.Dashboards.SourceFreshness` |  |
| `SourceReadiness` | `Cadence.Reads.Dashboards.SourceReadiness` |  |
| `SourceRegistry` | `Cadence.Reads.Dashboards.SourceRegistry` |  |
| `SourceRegistry.AdapterOptions` | `Cadence.Reads.Dashboards.SourceRegistry.AdapterOptions` |  |
| `SourceRegistry.AdapterSelection` | `Cadence.Reads.Dashboards.SourceRegistry.AdapterSelection` |  |
| `SourceRegistry.CapabilityPosture` | `Cadence.Reads.Dashboards.SourceRegistry.CapabilityPosture` |  |
| `SourceRegistry.ContractValidation` | `Cadence.Reads.Dashboards.SourceRegistry.ContractValidation` |  |
| `SourceRegistry.ExecutionMonitoring` | `Cadence.Reads.Dashboards.SourceRegistry.ExecutionMonitoring` |  |
| `SourceRegistry.FactsAggregation` | `Cadence.Reads.Dashboards.SourceRegistry.FactsAggregation` |  |
| `SourceRegistry.HealthMerge` | `Cadence.Reads.Dashboards.SourceRegistry.HealthMerge` |  |
| `SourceRegistry.OperationalIntervalProvenance` | `Cadence.Reads.Dashboards.SourceRegistry.OperationalIntervalProvenance` |  |
| `SourceRegistry.Provenance` | `Cadence.Reads.Dashboards.SourceRegistry.Provenance` |  |
| `SourceRegistry.SampleInspection` | `Cadence.Reads.Dashboards.SourceRegistry.SampleInspection` | Reads; the physical sample lookup calls `Data.TelemetryQuery` (B2). |
| `SourceRegistry.SegmentResultMerge` | `Cadence.Reads.Dashboards.SourceRegistry.SegmentResultMerge` |  |
| `SourceRegistry.SourceHealthLookup` | `Cadence.Reads.Dashboards.SourceRegistry.SourceHealthLookup` |  |
| `SourceRegistry.SourceIdentity` | `Cadence.Reads.Dashboards.SourceRegistry.SourceIdentity` |  |
| `SourceRegistry.WatermarkMerge` | `Cadence.Reads.Dashboards.SourceRegistry.WatermarkMerge` |  |
| `SourceRequestExecution` | `Cadence.Reads.Dashboards.SourceRequestExecution` |  |
| `SourceRequestPlanning` | `Cadence.Reads.Dashboards.SourceRequestPlanning` |  |
| `SourceResult` | `Cadence.Reads.Dashboards.SourceResult` |  |
| `SourceResultAnnotation` | `Cadence.Reads.Dashboards.SourceResultAnnotation` | Engine freshness and provenance. |
| `SourceResultPreflight` | `Cadence.Reads.Dashboards.SourceResultPreflight` |  |
| `Sources.Events` | `Cadence.Reads.Dashboards.Sources.Events` |  |
| `Sources.Events.Annotations` | `Cadence.Reads.Dashboards.Sources.Events.Annotations` |  |
| `Sources.Events.ContactIntervals` | `Cadence.Reads.Dashboards.Sources.Events.ContactIntervals` |  |
| `Sources.Events.Presentation` | `Cadence.Reads.Dashboards.Sources.Events.Presentation` |  |
| `Sources.Events.Reads` | `Cadence.Reads.Dashboards.Sources.Events.Reads` |  |
| `Sources.Events.RequestPlanning` | `Cadence.Reads.Dashboards.Sources.Events.RequestPlanning` |  |
| `Sources.Limits` | `Cadence.Reads.Dashboards.Sources.Limits` |  |
| `Sources.Limits.FrameBuilder` | `Cadence.Reads.Dashboards.Sources.Limits.FrameBuilder` |  |
| `Sources.Limits.FrameMetadata` | `Cadence.Reads.Dashboards.Sources.Limits.FrameMetadata` |  |
| `Sources.Limits.QueryContext` | `Cadence.Reads.Dashboards.Sources.Limits.QueryContext` |  |
| `Sources.Limits.RecomputedAnalysis` | `Cadence.Reads.Dashboards.Sources.Limits.RecomputedAnalysis` |  |
| `Sources.Limits.RequestPolicy` | `Cadence.Reads.Dashboards.Sources.Limits.RequestPolicy` |  |
| `Sources.OperationalObservables` | `Cadence.Reads.Dashboards.Sources.OperationalObservables` |  |
| `Sources.OperationalObservables.AggregateProducts` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.AggregateProducts` |  |
| `Sources.OperationalObservables.AntennaPointing` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.AntennaPointing` |  |
| `Sources.OperationalObservables.AntennaPointingFrames` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.AntennaPointingFrames` |  |
| `Sources.OperationalObservables.AntennaPointingRows` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.AntennaPointingRows` |  |
| `Sources.OperationalObservables.CommandQueueDepth` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.CommandQueueDepth` |  |
| `Sources.OperationalObservables.Connection` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.Connection` |  |
| `Sources.OperationalObservables.ConnectionFrames` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.ConnectionFrames` |  |
| `Sources.OperationalObservables.ConnectionRows` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.ConnectionRows` |  |
| `Sources.OperationalObservables.ConstellationHealth` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.ConstellationHealth` |  |
| `Sources.OperationalObservables.ContactPhase` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.ContactPhase` |  |
| `Sources.OperationalObservables.IngressProcessingLatency` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.IngressProcessingLatency` |  |
| `Sources.OperationalObservables.IngressProcessingLatencyRows` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.IngressProcessingLatencyRows` |  |
| `Sources.OperationalObservables.LatestFreshness` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.LatestFreshness` |  |
| `Sources.OperationalObservables.LinkRf` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.LinkRf` |  |
| `Sources.OperationalObservables.LinkRfMetricRows` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.LinkRfMetricRows` |  |
| `Sources.OperationalObservables.LinkRfStateFrames` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.LinkRfStateFrames` |  |
| `Sources.OperationalObservables.LinkRfStateRows` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.LinkRfStateRows` |  |
| `Sources.OperationalObservables.OperationalMetricFrames` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.OperationalMetricFrames` |  |
| `Sources.OperationalObservables.ProductPolicy` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.ProductPolicy` |  |
| `Sources.OperationalObservables.RevisionPolicy` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.RevisionPolicy` |  |
| `Sources.OperationalObservables.RuntimeActivity` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.RuntimeActivity` |  |
| `Sources.OperationalObservables.TransportBitrate` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.TransportBitrate` |  |
| `Sources.OperationalObservables.TransportBitrateRows` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.TransportBitrateRows` |  |
| `Sources.OperationalObservables.TransportExecutionState` | `Cadence.Reads.Dashboards.Sources.OperationalObservables.TransportExecutionState` |  |
| `Sources.Telemetry` | `Cadence.Reads.Dashboards.Sources.Telemetry` | Reads; its fetch half is extracted to `Data.TelemetryQuery` in B2. |
| `Sources.Telemetry.FrameBuilder` | `Cadence.Reads.Dashboards.Sources.Telemetry.FrameBuilder` |  |
| `Sources.Telemetry.FrameContext` | `Cadence.Reads.Dashboards.Sources.Telemetry.FrameContext` |  |
| `Sources.Telemetry.PhysicalSampleRequest` | `Cadence.Reads.Dashboards.Sources.Telemetry.PhysicalSampleRequest` | Reads (builds the Query for a physical sample). |
| `Sources.Telemetry.QueryOptions` | `Cadence.Reads.Dashboards.Sources.Telemetry.QueryOptions` | Reads (planned request to Query); B2 moves the store-option assembly into Data. |
| `Sources.Telemetry.RevisionState` | `Cadence.Reads.Dashboards.Sources.Telemetry.RevisionState` |  |
| `Sources.Telemetry.Warnings` | `Cadence.Reads.Dashboards.Sources.Telemetry.Warnings` |  |
| `TelemetryActions` | `Cadence.Reads.Dashboards.TelemetryActions` |  |
| `TelemetryRevisionSummary` | `Cadence.Reads.Dashboards.TelemetryRevisionSummary` | Summarises Data identity states. |
| `Cadence.Reads.Dashboards.Activity` | stays | already Reads |
| `Cadence.Reads.Dashboards.Authors` | stays | already Reads |
| `Cadence.Reads.Dashboards.BindingSummary` | stays | already Reads |
| `Cadence.Reads.Dashboards.CanonicalTelemetryPoints` | stays | already Reads |
| `Cadence.Reads.Dashboards.DashboardPage` | stays | already Reads |
| `Cadence.Reads.Dashboards.Directory` | stays | already Reads |
| `Cadence.Reads.Dashboards.Editor` | stays | already Reads |
| `Cadence.Reads.Dashboards.ExecutionDiagnostics` | stays | already Reads |
| `Cadence.Reads.Dashboards.ExecutionEvidence` | stays | already Reads |
| `Cadence.Reads.Dashboards.Exploration` | stays | already Reads |
| `Cadence.Reads.Dashboards.ExplorationQuery` | stays | already Reads |
| `Cadence.Reads.Dashboards.ExplorationRequest` | stays | already Reads |
| `Cadence.Reads.Dashboards.ExplorationSample` | stays | already Reads |
| `Cadence.Reads.Dashboards.ExplorationSampleSnapshot` | stays | already Reads |
| `Cadence.Reads.Dashboards.ExplorationSampleValue` | stays | already Reads |
| `Cadence.Reads.Dashboards.Library` | stays | already Reads |
| `Cadence.Reads.Dashboards.LibraryRows` | stays | already Reads |
| `Cadence.Reads.Dashboards.ObservableChoices` | stays | already Reads |
| `Cadence.Reads.Dashboards.PlaylistRows` | stays | already Reads |
| `Cadence.Reads.Dashboards.Settings` | stays | already Reads |
| `Cadence.Reads.Dashboards.SharedViewRecords` | stays | already Reads |
| `Cadence.Reads.Dashboards.SharedViews` | stays | already Reads |
| `Cadence.Reads.Dashboards.Versions` | stays | already Reads |
| `Cadence.Reads.Dashboards.Workspace` | stays | already Reads |
| `Cadence.Reads.Dashboards.WorkspaceFrame` | stays | already Reads |
| `Cadence.Reads.Dashboards.WorkspaceSnapshot` | stays | already Reads |


The test files follow their module (125 test files plus 34 fixtures and about 9 support files). 51 of the 125 test names do not match a module (for example `engine_*_test`, `source_*_test`, `data_sources_*_test`, `sources/operational_observables_*_test`). B1 and B3 triage them by the module they exercise: engine, source, registry, resolver, cache and runtime tests go to Reads; document, authoring, store, lifecycle, library, preset and preference tests go to Management. The `data_sources_*`, `managed_questdb_*` and `source_probe_scheduler_test` files test C7's modules from a dashboards directory; they stay for C7 unless they name a dashboards module.

## 4. Contracts between the three

### 4.1 Reads to Data: `Cadence.Data.TelemetryQuery` (new, sealed)

Reads' telemetry source compiles a `PlannedSourceRequest` (dashboard semantics: time context, scope context, sampling policy, warnings) into a plain query value and hands Data the resolved physical target. Data knows nothing of placements, frames or warnings.

```
Cadence.Data.TelemetryQuery                      # top module
  capabilities() :: SourceCapabilities.t()       # what this engine can do (sampling modes, native decimation, watermarks)
  run(Contracts.Query.t(), Contracts.Target.t()) :: {:ok, Contracts.Result.t()} | {:error, reason}
  inspect_sample(Contracts.SampleQuery.t(), Contracts.Target.t()) :: {:ok, %{organization_id, sample}} | {:error, reason}

Contracts.Query        kind :latest | :history | :decimated | :watermark
                       organization_id, mission_id, point_ids [binary]
                       spacecraft_id, source_endpoint_ids
                       realm :flight|:rehearsal|:replay|:simulation, replay_run_id
                       time: axis (:generation_time | :receipt_time), from, to  (already resolved by Reads)
                       limit, order, target_points, bucket_width_ms
                       selection (Telemetry.SelectionPolicy value, D1's type)
Contracts.Target       data_source_id, binding_id, dataset
                       history_store_policy (the captured HistoryStore policy)
                       connection: http_endpoint, headers, profile, credential material (execution only)
                       capabilities: native_decimation?, watermarks?
Contracts.Result       per point: samples | buckets, diagnostics, watermark
                       latest: sample | nil
                       watermark: min/max over the points, confidence
                       identity_states (for the revision summary; Reads turns them into TelemetryRevisionSummary)
                       notes: structured atoms/maps, never ResolveWarning
Contracts.SampleQuery  wraps D1's PhysicalSampleQuery
```

- **Typing replaces keyword lists.** Today `QueryOptions.history/latest/decimated/watermark` build keyword lists for the store (about 15 keys) and, in the same function, `ResolveWarning`s. B2 splits that: Reads keeps the warning-bearing time/sampling decisions and fills `Query`; Data turns a `Query` plus `Target` into the store options. A second TSDB adds a `HistoryStore` backend and an adapter definition; `Query`/`Result` do not change, and `Target.capabilities` is what lets Reads choose native decimation or its existing fallback.
- **Per-point calls stay per-point.** `run/2` makes exactly the store calls `Sources.Telemetry` makes today (one per observable, one identity-state batch, one watermark per point). Samples are returned as the store's own `Telemetry.Sample` structs, not copied.
- **Breaker and timeout stay in Reads.** `ExecutionMonitoring` already wraps every adapter call with a timeout and the circuit breaker, and the breaker key (tenant, mission, logical source, data source, realm, dataset) spans the four logical sources, three of which are not TSDB reads. Data stays process-free.
- **Test hooks.** Tests inject `history_fun`, `latest_fun`, `decimated_history_fun` today. B2 replaces them with a stub `HistoryStore` backend in the `Target` policy (the behaviour already supports it).
- **Not in this feature:** the limits, events and operational-observable sources (Reads), and `Reads.Telemetry`'s other callers (`console_sample`, `raw_observations`, `source_telemetry`). Folding those into `TelemetryQuery` is a follow-up.

Name: `TelemetryQuery`, not `Data.Dashboards`, because nothing in it is dashboard-specific and D1 owns the `Data.Telemetry` stores (question 3).

### 4.2 Reads to Management: definitions

Reads may read Management directly. It needs:
- the value types in `Contracts` (section 3);
- a small keyed-read surface on the top module `Cadence.Management.Dashboards`: `fetch_document/…` for a mode (`:view`, `:edit`), `fetch_summary`, `fetch_version`, `fetch_library_version` (to hydrate library references; one keyed read per placement, as today), `fetch_playlist`, `fetch_share`, `fetch_snapshot`. Same functions as `Documents.*`/`Management.*` now, one line each (the EV precedent: forwarding functions are allowed, `defdelegate` is not).
- Screen listings (`Directory`, `LibraryRows`, `PlaylistRows`, `Settings`, `SharedViews`, `Activity`, `BindingSummary`) already live in `Reads.Dashboards` and query the tables with their own joins (Reads may use any schema read-only). They stay.
- `Reads.OrganizationAudit`, `Reads.EventLog.Context` and `Reads.OrganizationAudit.DashboardEvents` read `ConfigAudit`, `DocumentStore` and `Documents` today: they use `Contracts.LifecycleEvent` and the top-module reads.
- `Dashboards.Authoring.authorize/2` (5 Reads callers) becomes `Platform.Auth.Policy` calls in Reads; it is the same check.

### 4.3 Management to Reads: nothing flows up except facts

Management may not call the engine, the cache or Reads. The five real edges and the three the new classification exposes:

| Today | After |
|---|---|
| `DocumentStore`, `CurrentVersions` call `RuntimeInvalidation.dashboard_version_changed` (2 baseline edges) | Management publishes `Cadence.Management.Dashboards.Contracts.Facts` (`{:dashboard_version_changed, ...}`, EventBus topic, same shape as `Catalog.Facts`, `Limits.Facts`). `RuntimeFactConsumer` already subscribes to five fact topics; it subscribes to this one and calls `RuntimeInvalidation`. The `ScopedReadUpdates.publish(:dashboards_changed, ...)` calls are Platform and stay. |
| `AsCode`, `DocumentStore` call `Contracts.validate_document` (2) | They call `Contracts.Document.validate/1` directly; `Dashboards.Contracts` is deleted. |
| Every create, save and restore ends in `CurrentVersions.publish` and `DocumentStore.publish_document`, which call `Contracts.validate_publish_readiness`, which runs `Engine.plan` (inside the transaction, today) | Management takes the check as an argument: every publishing use case takes `publish_readiness: (Document.t() -> ValidationResult.t())` in its opts, and `publish_document` calls it at the same point it calls the validator today. No default: a call without it raises (`Keyword.fetch!`), so no path can skip the check. The web layer passes one function, `&Reads.Dashboards.PublishReadiness.validate(org, mission, &1)`, from a single helper. Behavior, cost and atomicity are unchanged. |
| `StatelessAuthoring.versions/3` builds people through `Reads.Dashboards.Authors` (1) | It is a screen read: it becomes `Reads.Dashboards.Versions.list/3` (same statements: `list_versions`, `Authors.members`, the reverted-lifecycle query). The controllers (2 call sites) change. |
| `StatelessAuthoring.normalize` presents errors via `PublishReadinessPresentation` | `StatelessAuthoring` returns `{:error, {:invalid_dashboard_document, validation}}`; the controller maps it with the Reads presentation module. |
| `Lifecycle.readiness payload` via `PublishReadinessPayload` | `Lifecycle` is a defdelegate facade and is deleted; the payload is built in Reads (`Reads.Dashboards.PublishReadinessPayload`), called by the controller that needs it. |
| `WidgetRegistry` calls `RuntimeCacheKey.fingerprint` | It calls `Cadence.Boundary.Fingerprint.canonical_url_sha256/1`, which `RuntimeCacheKey.fingerprint/1` wraps. |
| `SettingsStore` writes `DashboardShare` while MAP says reads (the `reads_write` entry) | `SettingsStore` is Management. |

### 4.4 Data to Management and Reads: nothing

`Data.TelemetryQuery` references only `Telemetry.*` (D1: `Data.Telemetry`), `DataSources.SourceCapabilities`/`SourceWatermark` (C7: Data), Platform and libraries.

## 5. Process ownership (answers DEC-ORCH-11)

The cache, invalidation and breaker are Reads processes. Where they run:

- `Cadence.Reads.Dashboards.RuntimeCache` (GenServer plus ETS: plans, source results, frames), `SourceCircuitBreaker` (GenServer) and `RuntimeFactConsumer` (GenServer: facts to invalidations) form a new **`Cadence.Reads.Dashboards.Supervisor`**, started by `Cadence.Application` as a sibling just before `Reads.Supervisor`, built from `RootComposition.dashboard_runtime_composition` as today.
- `Reads.Supervisor` keeps only its fact consumers (domain, runtime, telemetry), the mission-health sampler and, until C7 moves it, the probe scheduler. `RuntimeHealth` is D1's.
- Why a sibling and not a child: a crash loop in the cache or breaker must not exhaust `Reads.Supervisor`'s restart budget and take the projection consumers with it. The application already starts three other Reads-owned caches as top-level children (`DurableReceiptCache`, `RevisionPlans`, `PointParameters`), so this follows the precedent.
- Why Reads and not a plane: what these processes hold is derived from cross-plane reads and is safe to lose. No plane may depend on it (the planes never call the cache), and `RuntimeInvalidation.subscribe/1` is what the console channels use.
- `RuntimeInvalidation` (the pubsub broadcast and the telemetry event `[:cadence, :dashboards, :runtime_invalidation, :invalidate]`) stays Reads. Management reaches it only by fact (4.3). The event name is a literal in the metric catalog (DEC-PF1-2), so it does not change with the rename.
- **D1's two baseline edges** (`Telemetry.RuntimeHealth -> RuntimeInvalidation` and `.Event`): `RuntimeHealth` is a data-plane collector that decodes a dashboards cache event as one of its sources (`:dashboards_runtime_invalidation`). Only the two tests read it (no console code). Recommendation for D1: drop that source from `RuntimeHealth`; the metric catalog already attaches to the event name. If D1 keeps it, the decoding must move out of Data. B3 does not own those edges.
- The consumer starts today only when the runtime cache is enabled, while the pubsub broadcast is made by the direct `RuntimeInvalidation` call and does not depend on it. With facts, `RuntimeFactConsumer` must start whenever invalidation is enabled, even with the cache off (B3 test, risk 2).

## 6. `EffectiveInterval`

`Cadence.Platform.OperationalEvents.Contracts.EffectiveInterval` has no Platform user (EV, L2d). Its users are `Reads.OperationalIntervals.{BindingSets, SourceBindings, Transport, SourceHealth, CatalogRevisions, Observables, Filters}` and, in the dashboards, `SourceRegistry.{HealthMerge, SourceHealthLookup, OperationalIntervalProvenance}`, `DataLinkResolver.SourceStateTargets` (all Reads in this design). It becomes **`Cadence.Reads.OperationalIntervals.EffectiveInterval`**, moved by B3 with the rest of its users (exact rule in B3's manifest; 5 test files and 2 support fixtures carry the rename). Not a library type.

## 7. The 367 baseline edges

| Pattern | Edges | How it disappears |
|---|---|---|
| Reads to Reads inside the dashboards (engine, registry, sources, links, resolver; both ends now Reads) | 241 | MAP re-home: both ends are `reads` |
| Reads to a Management definition type (`WidgetDef`, `DataContext`, `Placement`, ...) | 43 | Reads may depend on Management; the targets are `Contracts` |
| Reads to Reads outside the dashboards (`OperationalState` 17, `DataSources` 5, `Telemetry` 3, `OperationalEvidence` 2, `Limits` 2, `MonitoredParameters`, `ContactStations`) | 31 | the sources that called them are Reads |
| Reads to Data (`Projections.DataSources.Health/Watermarks` 4, `Telemetry.ObservationIdentity*` 2) | 6 | Reads may read Data; C7 and D1 own the target names |
| Management to Management (types, authoring, stores) | 40 | MAP re-home: both ends are `management` |
| `reads_write` (`SettingsStore -> DashboardShare`) | 1 | `SettingsStore` is Management |
| Management to Reads (`AsCode -> Contracts`, `DocumentStore -> Contracts`, `DocumentStore`/`CurrentVersions -> RuntimeInvalidation`, `StatelessAuthoring -> Authors`) | 5 | the fixes in 4.3 |
| **Total** | **367** | |

Three further Management-to-Reads edges are invisible to the baseline today (both ends are MAP `management`) and appear the moment the rows are re-homed: `Lifecycle -> PublishReadinessPayload`, `StatelessAuthoring -> PublishReadinessPresentation`, `WidgetRegistry -> RuntimeCacheKey`. Their fixes are in 4.3. B1 must land them before it re-homes the rows (commit order in section 8).

## 8. Node plan

**Order:** B1 and B2 in parallel, then B3. D1 should merge before B2 starts (B2 calls the `Data.Telemetry` names); C7 is soft (B2 names `SourceCapabilities` and `SourceWatermark`, which the move tool renames whichever merges first). B3 must run after B1, because B3's manifest is the prefix rule `Cadence.Dashboards.* -> Cadence.Reads.Dashboards.*`, which would otherwise capture the management modules. The split is B1/B2/B3 as the DAG says, with two changes: B2 shrinks and B3 grows (B3 to L). No B4.

### B1 Definitions to Management (M-L)

- Files: 67 moved plus the split of `Dashboards.Management` (553 lines) into sharing, library and playlist modules, and the deletion of `Contracts` (R side), `Lifecycle` and `Personalization`. About 13.4k lines; about 24 matching test files and the document, authoring and store fixtures.
- New: `Management.Dashboards` top module (the keyed reads of 4.2 and the use-case commands web calls today: create, clone, import, star, archive, restore, save, preview, rebase, copy, settings, snapshots, library, playlists, presets, preferences, export), `Contracts.Facts`. `Contracts.OperationalEvents` is rewritten to the new name by the tool and by `config.exs` (vocabulary list).
- Web: about 18 files in `apps/cadence_web` (the five dashboard controllers, `console/dashboard_*.ex`, `capabilities.ex`, the mission, dashboard and spacecraft channels, `ops_workspace_url.ex`).
- Commit order: (1) fix the 8 Management-to-Reads edges in 4.3 while MAP still says management (readiness stays callable at its old name); (2) move the 67 through `planes/scripts/B1/moves.txt` (below); (3) edit MAP rows for all 219 files (`target_layer`, `node`: Management 70 rows B1, Reads rows B3, new Data rows B2), then `--prune-baseline` (removes 362 stale entries); (4) web call-site changes; (5) seal `Management.Dashboards`.
- Baseline: owns all 367 (the 5 fixes plus the 362 that go stale when the rows are re-homed). Re-tag the 367 entries to B1.
- Seal: `Management.Dashboards`.

### B2 `Data.TelemetryQuery` (M-L)

- Carve the fetch half out of `Sources.Telemetry` (888 lines), `QueryOptions` (492), `PhysicalSampleRequest` (228), `RevisionState` (247, the fetch half) and `SourceRegistry.SampleInspection` (228): about 700 lines to the new feature, about 1.9k stay in Reads and call it.
- New: `Data.TelemetryQuery`, `Contracts.{Query, Target, Result, SampleQuery}`, one internal execution module. All new MAP rows (data, node B2).
- Tests: about 8 files (`engine_questdb_decimation`, `sources/telemetry_*`, `source_registry/sample_inspection`, the physical-sample and watermark tests) are rewritten to a stub `HistoryStore` backend. New contract tests for `Query` to store options and `Result` shape. Assertions are kept; only the injection point changes.
- No baseline entries. Seal `Data.TelemetryQuery`.
- Does not touch files B1 moves.

### B3 Frames, engine and runtime to Reads (L)

- 123 `Cadence.Dashboards.*` files to `Cadence.Reads.Dashboards.*` (about 44k lines with the 26 already there; about 100 tests; fixtures; 9 support modules; `smoke/data_sources/byo_questdb`, `root_composition`, `extension_catalog`, `mix cadence.scale.run` are composition callers the tool rewrites).
- Manifest: the prefix rule above plus the `EffectiveInterval` rule, one run.
- Fixes: `Reads.Dashboards.Supervisor` (section 5) and the three child removals from `Reads.Supervisor`; `RuntimeFactConsumer` subscribes to the dashboard fact and starts when invalidation is enabled; `EffectiveInterval` move; `Reads.Dashboards.PublishReadiness*` and `Versions.list/3` (written in B1 at the old names, renamed here); web: `RuntimeInvalidation` alias in 3 channels, `SaveWarnings`, `Capabilities`, `TimeRange` already Contracts.
- No baseline entries. Do not seal `Reads.Dashboards` (question 5).
- If B3 is too big for one session, the cut is at the engine: B3a (`Engine`, planner, registry, cache, supervisor, readiness) and B3b (`Sources.*`, resolver, data links), run in that order.

### B1 manifest (`planes/scripts/B1/moves.txt`)

The `Management` split rules are added by B1.

```
Cadence.Dashboards.AsCode                          -> Cadence.Management.Dashboards.AsCode
Cadence.Dashboards.Authoring                       -> Cadence.Management.Dashboards.Authoring
Cadence.Dashboards.AuthoringChanges                -> Cadence.Management.Dashboards.AuthoringChanges
Cadence.Dashboards.AuthoringDefaults               -> Cadence.Management.Dashboards.Contracts.AuthoringDefaults
Cadence.Dashboards.AuthoringErrors                 -> Cadence.Management.Dashboards.AuthoringErrors
Cadence.Dashboards.AuthoringInput                  -> Cadence.Management.Dashboards.Contracts.AuthoringInput
Cadence.Dashboards.AuthoringWidget                 -> Cadence.Management.Dashboards.Contracts.AuthoringWidget
Cadence.Dashboards.ComparisonReviewQueue           -> Cadence.Management.Dashboards.ComparisonReviewQueue
Cadence.Dashboards.ConfigAudit                     -> Cadence.Management.Dashboards.ConfigAudit
Cadence.Dashboards.Contracts.OperationalEvents     -> Cadence.Management.Dashboards.Contracts.OperationalEvents
Cadence.Dashboards.Creation                        -> Cadence.Management.Dashboards.Creation
Cadence.Dashboards.CurrentVersions                 -> Cadence.Management.Dashboards.CurrentVersions
Cadence.Dashboards.DashboardDeployment             -> Cadence.Management.Dashboards.DashboardDeployment
Cadence.Dashboards.DashboardLibraryItem            -> Cadence.Management.Dashboards.DashboardLibraryItem
Cadence.Dashboards.DashboardLibraryVersion         -> Cadence.Management.Dashboards.Contracts.DashboardLibraryVersion
Cadence.Dashboards.DashboardLifecycleStatus        -> Cadence.Management.Dashboards.DashboardLifecycleStatus
Cadence.Dashboards.DashboardPlaylist               -> Cadence.Management.Dashboards.Contracts.DashboardPlaylist
Cadence.Dashboards.DashboardShare                  -> Cadence.Management.Dashboards.Contracts.DashboardShare
Cadence.Dashboards.DashboardSnapshot               -> Cadence.Management.Dashboards.Contracts.DashboardSnapshot
Cadence.Dashboards.DashboardSummary                -> Cadence.Management.Dashboards.Contracts.DashboardSummary
Cadence.Dashboards.DashboardUserPreference         -> Cadence.Management.Dashboards.DashboardUserPreference
Cadence.Dashboards.DataContext                     -> Cadence.Management.Dashboards.Contracts.DataContext
Cadence.Dashboards.DirectoryActions                -> Cadence.Management.Dashboards.DirectoryActions
Cadence.Dashboards.Document                        -> Cadence.Management.Dashboards.Contracts.Document
Cadence.Dashboards.DocumentCodec                   -> Cadence.Management.Dashboards.DocumentCodec
Cadence.Dashboards.DocumentDiff                    -> Cadence.Management.Dashboards.DocumentDiff
Cadence.Dashboards.DocumentStore                   -> Cadence.Management.Dashboards.DocumentStore
Cadence.Dashboards.DocumentStore.DashboardRow      -> Cadence.Management.Dashboards.DocumentStore.DashboardRow
Cadence.Dashboards.DocumentStore.History           -> Cadence.Management.Dashboards.DocumentStore.History
Cadence.Dashboards.DocumentStore.LifecycleEventRow -> Cadence.Management.Dashboards.DocumentStore.LifecycleEventRow
Cadence.Dashboards.DocumentStore.LifecycleEvents   -> Cadence.Management.Dashboards.DocumentStore.LifecycleEvents
Cadence.Dashboards.DocumentStore.VersionRow        -> Cadence.Management.Dashboards.DocumentStore.VersionRow
Cadence.Dashboards.Documents                       -> Cadence.Management.Dashboards.Documents
Cadence.Dashboards.InvestigationPreset             -> Cadence.Management.Dashboards.InvestigationPreset
Cadence.Dashboards.InvestigationPresets            -> Cadence.Management.Dashboards.InvestigationPresets
Cadence.Dashboards.InvestigationPresets.PresetRow  -> Cadence.Management.Dashboards.InvestigationPresets.PresetRow
Cadence.Dashboards.LibraryAuthoring                -> Cadence.Management.Dashboards.LibraryAuthoring
Cadence.Dashboards.LibraryInput                    -> Cadence.Management.Dashboards.Contracts.LibraryInput
Cadence.Dashboards.LibraryLifecycle                -> Cadence.Management.Dashboards.LibraryLifecycle
Cadence.Dashboards.LibraryStore                    -> Cadence.Management.Dashboards.LibraryStore
Cadence.Dashboards.LifecycleEvent                  -> Cadence.Management.Dashboards.Contracts.LifecycleEvent
Cadence.Dashboards.LimitContext                    -> Cadence.Management.Dashboards.Contracts.LimitContext
Cadence.Dashboards.OperationalObservable           -> Cadence.Management.Dashboards.Contracts.OperationalObservable
Cadence.Dashboards.Placement                       -> Cadence.Management.Dashboards.Contracts.Placement
Cadence.Dashboards.PlacementEditor                 -> Cadence.Management.Dashboards.PlacementEditor
Cadence.Dashboards.PlaylistAuthoring               -> Cadence.Management.Dashboards.PlaylistAuthoring
Cadence.Dashboards.PlaylistInput                   -> Cadence.Management.Dashboards.PlaylistInput
Cadence.Dashboards.PlaylistStore                   -> Cadence.Management.Dashboards.PlaylistStore
Cadence.Dashboards.ScopeContext                    -> Cadence.Management.Dashboards.Contracts.ScopeContext
Cadence.Dashboards.Section                         -> Cadence.Management.Dashboards.Contracts.Section
Cadence.Dashboards.SettingsAuthoring               -> Cadence.Management.Dashboards.SettingsAuthoring
Cadence.Dashboards.SettingsInput                   -> Cadence.Management.Dashboards.Contracts.SettingsInput
Cadence.Dashboards.SettingsStore                   -> Cadence.Management.Dashboards.SettingsStore
Cadence.Dashboards.SharedViewContext               -> Cadence.Management.Dashboards.Contracts.SharedViewContext
Cadence.Dashboards.Snapshots                       -> Cadence.Management.Dashboards.Snapshots
Cadence.Dashboards.StatelessAuthoring              -> Cadence.Management.Dashboards.StatelessAuthoring
Cadence.Dashboards.TimeContext                     -> Cadence.Management.Dashboards.Contracts.TimeContext
Cadence.Dashboards.TimeRange                       -> Cadence.Management.Dashboards.Contracts.TimeRange
Cadence.Dashboards.UserPreferences                 -> Cadence.Management.Dashboards.UserPreferences
Cadence.Dashboards.UserPreferences.PreferenceRow   -> Cadence.Management.Dashboards.UserPreferences.PreferenceRow
Cadence.Dashboards.ValidationResult                -> Cadence.Management.Dashboards.Contracts.ValidationResult
Cadence.Dashboards.Version                         -> Cadence.Management.Dashboards.Contracts.Version
Cadence.Dashboards.VersionDiff                     -> Cadence.Management.Dashboards.Contracts.VersionDiff
Cadence.Dashboards.WidgetDef                       -> Cadence.Management.Dashboards.Contracts.WidgetDef
Cadence.Dashboards.WidgetFrameContract             -> Cadence.Management.Dashboards.Contracts.WidgetFrameContract
Cadence.Dashboards.WidgetRegistry                  -> Cadence.Management.Dashboards.Contracts.WidgetRegistry
Cadence.Dashboards.WidgetType                      -> Cadence.Management.Dashboards.Contracts.WidgetType
```

### B3 manifest

```
Cadence.Dashboards.*                                              -> Cadence.Reads.Dashboards.*
Cadence.Platform.OperationalEvents.Contracts.EffectiveInterval    -> Cadence.Reads.OperationalIntervals.EffectiveInterval
```

## 9. API and console changes

No JSON shape changes. Elixir surface changes the console API controllers must follow:
1. `StatelessAuthoring.versions/3` becomes `Reads.Dashboards.Versions.list/3` (`dashboard_authoring_controller`, `dashboard_sharing_controller`).
2. Every publishing call (`create`, `clone`, `import`, `duplicate`, `save`, `copy`, `restore`, `publish`) takes `publish_readiness:` in its opts; the controllers pass the helper of 4.3. Responses are unchanged.
3. Save, preview: `{:invalid_dashboard_document, validation}` is mapped to `{:not_ready, issues}` in the controller (the editor markers are unchanged).
4. `RuntimeInvalidation` (3 channels), `Capabilities`, `SaveWarnings`, `TimeRange` change module names.
5. `Personalization`, `Lifecycle`, `Contracts`, `Dashboards.Management` are gone; callers use the top module or Contracts types.
6. Web tests that name moved modules (32 files) change names only.

## 10. Risks, request cost and tests

1. **Request cost.** No new query. The moves are renames; the Reads screens keep their single-statement joins. The three real changes keep their statement counts: `Versions.list` (same three reads), readiness (one `Engine.plan` per publish, as now), `TelemetryQuery.run` (the same per-point store calls, the same one identity-state batch). Facts replace a synchronous call by an async one (risk 2). `dashboard_registry_cost_test` and `engine_cache_execution_test` are the cost guards; run them in B1 and B3.
2. **Invalidation timing.** Today a save invalidates the cache before the response returns. With a fact there is a short window. B3 verifies `RuntimeCacheKey.plan` embeds the document version, so a new version cannot hit the old plan; the fact only cleans. The consumer-start condition in section 5 needs a test with the cache disabled.
3. **B2 seam.** `QueryOptions` mixes store options with warnings and `FrameContext`. If the split is not clean, B2 falls back to "Data owns nothing" (question 1); B1 and B3 are unaffected.
4. **Reads writes operational events.** `SourceRegistry` records `source_capability_*` posture events once per resolve, and `LimitSelectedClockAudit` persists selected-clock events. They go through the Platform event store, not a plane schema, so the Reads write proxy does not flag them, but "Reads never writes plane state" is read narrowly here. The vocabulary stays in Management Contracts (one module). Question 4.
5. **Readiness is supplied by the caller.** Management cannot verify that the function passed is the real check. The guarantee is that every publishing path requires one (`Keyword.fetch!`), and the web helper is the only caller. A test pins that every controller action that publishes passes it. Authorization and structural validation stay in Management.
6. **Top module size.** `Management.Dashboards` fronts a few dozen functions the console uses. Forwarding functions follow the EV precedent; B1 must not use `defdelegate`.
7. **Move hazards.** The tool cannot see names inside encoded terms: B3 greps persisted job args and the pinned fixtures under `test/fixtures/dashboards` (34) for old module strings; `Cadence.Dashboards.*` also appears in `config/` (vocabulary list, runtime composition) and in docs/apogee API notes. Dev databases need `dev/stack reset`.
8. **Parallel edits.** B1 and B2 edit disjoint files; both edit `planes/MAP.tsv`, so B1 owns the MAP re-home and B2 only adds its rows.
9. **Test strategy.** Each node runs the gate and the tests of every file it moved or changed (B1 about 24 plus the 32 web tests naming moved modules; B2 about 8 plus new contract tests; B3 about 100), never full suites (DEC-ORCH-10). Tests keep their assertions. New tests: fact to invalidation, consumer start with the cache off, a save and a restore through the controller with an unready source, and a pin that every publishing controller action passes `publish_readiness:`, `TelemetryQuery` contract tests against a stub backend, and the supervisor boot test. Browser e2e is left to the end-of-DAG run.

## 11. Questions for the orchestrator

1. **Data scope.** Approve narrowing Data to `Data.TelemetryQuery`, with ADR-025's "the dashboard telemetry query engine" reworded in Z2? Or go "nothing in Data" and delete B2?
2. **Process home.** Approve a Reads-owned `Reads.Dashboards.Supervisor` as an Application sibling instead of the plane home DEC-ORCH-11 expected? (No plane can own a cache of frames it cannot depend on.)
3. **Feature name.** `Data.TelemetryQuery` (separate, my recommendation) or fold into D1's `Data.Telemetry` as `Data.Telemetry.Contracts.SeriesQuery`?
4. **Reads writing operational events** from the resolve path (capability posture, selected-clock audit): accept, or have control own those events?
5. **Sealing Reads.** Seal `Management.Dashboards` and `Data.TelemetryQuery` only, and leave `Reads.Dashboards` unsealed (web calls 7 of its screen modules directly)?
6. **Readiness injection.** Accept the readiness check being passed into Management as a function argument (section 4.3), instead of a verdict value computed beforehand? A verdict value would need preview-then-save double replay and a content-fingerprint binding; the function keeps today's atomicity and cost.
7. **Ordering.** B1 ∥ B2 then B3, with B2 after D1, and the baseline tags re-assigned to B1?
8. **D1.** Tell D1 to drop the dashboards source from `RuntimeHealth` (section 5), so B3 does not own those two edges.
