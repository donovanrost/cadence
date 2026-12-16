# S5a Observable kinds and OperationalState
Status: DONE

## What changed
- `Reads.OperationalState` is deleted (no replacement). Its 17 callers (`console_sample`, `spacecraft_detail`, `entity_names`, `comms_directory`, `source_telemetry/{names,scope}`, `dashboards/{exploration,data_link_resolver/operational_resource_targets,sources/telemetry/query_options,sources/events/contact_intervals}` and the kinds) call `Management.Comms|GroundStations|SourceEndpoints|Spacecraft|Contacts`, `Control.Contacts|Commanding`, `Platform.OperationalEvents`, `Data.Telemetry` and `Reads.OperationalIntervals.Transport` directly. `OperationalState.Snapshots` became `Reads.OperationalIntervals.Snapshots`.
- New observable-kind registry below the `operational_observables` source: behaviour `Sources.OperationalObservables.Kind` (`products/0`, `revision_families/0`) and registry `Kinds`, fed by `config :cadence_reads, :operational_observable_kinds` (`apps/cadence_reads/config/layer.exs`). `OperationalObservables`, `ProductPolicy`, `RevisionPolicy` and `AggregateProducts` are generic and name no kind (about 700 lines of per-kind tables and 25 `resolve_supported_product` clauses gone).
- The kinds moved to the area that owns their data (move tool; manifests `areas/scripts/S5a/moves.txt` and `moves-2.txt`, replay in that order; one pure-move commit each): `Reads.ContactObservables` (ContactPhase), `Reads.GroundNetworkObservables` (Connection, AntennaPointing, LinkRf, TransportBitrate, TransportExecutionState and their rows/frames), `Reads.CommandObservables` (CommandQueueDepth), `Reads.TelemetryObservables` (ConstellationHealth, IngressProcessingLatency), `Reads.RuntimeObservables` (RuntimeActivity). Area map: five new entries, `Reads.OperationalState` removed.
- New test `operational_observables_kinds_test.exs` (registered kinds produce the pre-change catalog; behaviour implemented; dropping a kind from the list drops its observable). `docs/apogee/api/inventory.md` updated.
- `git diff --shortstat areas/integration...HEAD`: 48 files changed, 1365 insertions(+), 1404 deletions(-) (before this edit).

## Area findings
Before 101 cross-area edges, 1 role edge, 1 cycle, 0 unmapped. After 111, 1, 1, 0. Removed: `CommsDirectory`, `EntityNames`, `SpacecraftDetail` -> `OperationalState` (3). Added (13): the new kind features name Workspace types (`Reads.Dashboards` `Frame`/`PlannedSourceRequest`/..., `Management.Dashboards.Contracts`, `OperationalIntervals`): CommandObservables 2, ContactObservables 2, GroundNetworkObservables 3, TelemetryObservables 2 (plus its telemetry-internal ones are same-area), RuntimeObservables 3, and `RuntimeActivity` -> `Control.Commanding` (verifier outcomes). This is the price of putting the kinds in their areas while the dashboard source contract still lives in Workspace; DEC-S5a-2 says what removes them. Blocking counts all 0.

## Behaviour
- Every dashboards, source and observable test passes unchanged. `cadence_web` dashboard exploration and authoring tests pass.
- Products, observable ids, resolvers, aggregate frame order, `metric_history_contracts` and every revision fingerprint (including the `:link_rf` state-history label and the managed/transport runtime families in the latest aggregate revision) are the same.
- Catalog order is exactly the old one: each kind product carries an `order` map (DEC-S5a-1) and `Kinds` sorts by it; `supported_products`, backed ids, the latest/state/raw contracts and the aggregate contracts' observable ids were dumped before and after and are byte-identical. `source_registry_test` and its fixture are untouched; the new kinds test pins the old catalog as ordered lists.

## Gate
`GATE_BASE=areas/integration scripts/gate backend` after the alias-order fix: GREEN (every step exit 0, run at 81a1786a0, the order change; the report edit after it adds only docs). (First run was RED only on credo alias order in 13 touched files, fixed; credo --strict, format, forced compile, architecture check 0 new, test-file compiles all exit 0 on the re-run.)

## Targeted tests
cadence_reads: `test/cadence/reads/dashboards`, `test/cadence/reads/management` and every test naming `OperationalIntervals`, `Snapshots`, `SourceTelemetry`, `ConsoleSample`, `CommsDirectory`, `SpacecraftDetail`, `EntityNames` (914, all pass after the order fix); `dashboards/sources`, `source_registry*`, `management` and the kinds test (409) re-run after the order change. cadence_web `dashboard_exploration_read_test`, `dashboard_authoring_api_test` 21 pass.

## Out-of-scope edits
`docs/apogee/api/inventory.md` (module names). None in tests.

## Bugs logged
None.

## Decisions logged
DEC-S5a-1, DEC-S5a-2.

## Follow-ups / notes for downstream nodes
- X0 owns the 13 area -> Workspace edges of the kinds and the `RuntimeActivity` -> `Control.Commanding` edge (left in place, listed under Area findings).
- Area -> Workspace edges of the kinds disappear when the dashboard source contract types (frame, planned request, result, warning, `Management.Dashboards.Contracts`) sit somewhere the matrix lets every area name; a Workspace-extraction item.
- `RuntimeActivity` attaches command verifier outcomes (`Control.Commanding`); that column should become a commanding contribution so `RuntimeObservables` names only Platform.
- S5b can rely on `Reads.OperationalIntervals.Snapshots` (workspace) and the kinds' own `Reads.*Observables` features.
