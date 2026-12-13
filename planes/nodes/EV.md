# EV Operational event store into platform
Status: DONE
## What changed
- Moved through `planes/scripts/EV/moves.txt` (ten exact rules): the store to `Cadence.Platform.OperationalEvents` (`Contracts.Event`, `Contracts.EffectiveInterval`, `Contracts.Fields`, `EventQuery`, `EventRow`, `Retention`), `ObservableProjections` to `Cadence.Reads.OperationalIntervals.Observables`, `RuntimeEvents`/`SourceEvents` as the first home of the runtime and data-source builders. `Event.Kind` deleted.
- New in the store: `Registry` (a snapshot of the registered vocabularies; one snapshot per list decode) and `Contracts.Vocabulary` (kinds with their retention, subject kinds, source-record kinds, retention classes). `Event.new/2` validates `kind`, `subject.kind` and `causality.source_record_kind` against it; unknown kinds still raise `ArgumentError`. The module list is `config :cadence, :operational_event_vocabularies` (config.exs); its order is the retention sweeper's class order.
- Twelve plane modules implement the vocabulary and hold the builders (old `from_*` names and arities kept): `Activations`, `Catalog`, `Contacts`, `Dashboards`, `DataSources` (binding events), `DataSources.Contracts.SourceStateEvents`, `GroundNetworks`, `Limits`, `Telemetry`, `Runtime` (transport), `Runtime.Contracts.ManagedOperationalEvents`, `Runtime.Contracts.ObservableOperationalEvents`, each as `<Feature>.Contracts.OperationalEvents` at today's feature name. Callers (14 lib files) point at them.
- The interval and sample projections moved to `Cadence.Reads.OperationalIntervals.{BindingSets, CatalogRevisions, SourceBindings, SourceHealth, Transport, Observables, ObservableMetrics, Filters}`; `Reads.OperationalEvidence`, `OperationalState` and `OperationalState.Snapshots` call them. The store's top module is ~95 lines (was 821).
- `EventQuery` has one query path; `list_binding_set_interval_events` became `select: :envelope`, and `exclude_housekeeping` became `exclude_kinds_like:` (Reads passes `Reads.MissionEvents.housekeeping_kind_patterns/0`). `Retention` builds its classes from the registry.
- Tests: the store, builder and interval tests were split by owner (builder tests next to each `Contracts` module, interval tests under `reads/operational_intervals/`); new `registry_test` and `vocabularies_test` (every vocabulary implementation is listed; every kind has a declared retention class or `:kept`).
- `planes/MAP.tsv`: moved rows updated, 19 rows added (owner node and layer for the plane builders, `EV` for the store and Reads modules); `Platform.OperationalEvents` added to `planes/sealed_features.txt`.
- `git diff --shortstat planes/integration...HEAD`: see the final line of this report in the hand-off.
## Wrong-way edges fixed
22 removed (EV gone from the baseline, 418 tolerated edges remain): `OperationalEvents -> Governance` (projection moved to Reads); 14 `Event -> <plane struct>` and 6 `RuntimeEvents -> Runtime.*` and 1 `SourceEvents -> Dashboards.LifecycleEvent` (builders moved to each plane's `Contracts.OperationalEvents`).
## Re-homed rows
- `ObservableProjections` is `reads` (DEC-EV-1); `Runtime.Contracts.OperationalEvents` is `data` (RN), `DataSources.Contracts.OperationalEvents` is `management` (C7); `RuntimeEvents` and `SourceEvents` dissolved (DEC-EV-2). MAP rows edited.
## Gate
`planes/gate backend`: see the result recorded below.
## Targeted tests
70 test files (every file that references operational events, plus the new and moved ones) pass in `apps/cadence`; `activation_lifecycle_test`, `console/source_telemetry_api_test` and `console/event_api_test` pass in `apps/cadence_web`.
## Out-of-scope edits
Alias and call-site changes in the 14 producer files and ~25 test files; `Reads.MissionTimeline` (translates `exclude_housekeeping` to `exclude_kinds_like`); `Reads.MissionEvents` (exposes the pattern list); `config.exs`.
## Bugs logged
None.
## Decisions logged
DEC-ORCH-7.1 to 7.5 (the orchestrator's answers), DEC-EV-1 to DEC-EV-3.
## Follow-ups / notes for downstream nodes
- Owners (C2, C5, M1, C7, D1, RN, C4, B0) carry their `<Feature>.Contracts.OperationalEvents` module in their prefix move; the config list in `config.exs` is rewritten by the move tool. Do not re-inline builders.
- `EffectiveInterval` is a pure value type; B0 or L2d may re-home it to a library package (DEC-ORCH-7.5).
- `Cadence.Replay` calls `Runtime.Contracts.ManagedOperationalEvents` (control -> data public surface); moot if D2 moves Replay to data.
- Dashboards' `source_capability_*` kinds are registered by the Dashboards vocabulary; `DataSources.Contracts.SourceStateEvents` registers health and watermark kinds and the `settled` class (including kinds no writer emits yet: `caught_up`, `settled`).
- Vocabulary entries with no writer were kept as they were in the old lists (`contact_window_moved` etc. all have writers); `routing_rule_event` was not ported.
