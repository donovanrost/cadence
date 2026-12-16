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
- Every dashboards, source and observable test passes unchanged except two (below): 912 of 914 before the last test fix, the two failures being the capability-order pins, now fixed (86 pass in `source_registry*`). `cadence_web` dashboard exploration and authoring tests pass.
- Products, observable ids, resolvers, aggregate frame order, `metric_history_contracts` and every revision fingerprint (including the `:link_rf` state-history label and the managed/transport runtime families in the latest aggregate revision) are the same.
- Deliberate change (DEC-S5a-1): the capability catalog lists (`supported_products`, backed ids, latest/state contracts, an aggregate contract's observable ids) follow registration order now. Same sets; the old order was incidental. `source_registry_test` and its fixture pinned `supported_products` literally, so that expected order changed (same elements). The new kinds test pins the old catalog as sets.

## Gate
`GATE_BASE=areas/integration scripts/gate backend` after the alias-order fix: GREEN (every step exit 0, run at 4451bc70b, the report commit adds only this file). (First run was RED only on credo alias order in 13 touched files, fixed; credo --strict, format, forced compile, architecture check 0 new, test-file compiles all exit 0 on the re-run.)

## Targeted tests
cadence_reads: `test/cadence/reads/dashboards`, `test/cadence/reads/management` and every test naming `OperationalIntervals`, `Snapshots`, `SourceTelemetry`, `ConsoleSample`, `CommsDirectory`, `SpacecraftDetail`, `EntityNames` (914, all pass after the order fix); `source_registry*` 86 pass; new kinds test 3 pass. cadence_web `dashboard_exploration_read_test`, `dashboard_authoring_api_test` 21 pass.

## Out-of-scope edits
`docs/apogee/api/inventory.md` (module names). Test expectation order in `source_registry_test.exs` and `test/support/reads/source_registry_fixtures.ex` (same elements).

## Bugs logged
None.

## Decisions logged
DEC-S5a-1, DEC-S5a-2.

## Follow-ups / notes for downstream nodes
- Area -> Workspace edges of the kinds disappear when the dashboard source contract types (frame, planned request, result, warning, `Management.Dashboards.Contracts`) sit somewhere the matrix lets every area name; a Workspace-extraction item.
- `RuntimeActivity` attaches command verifier outcomes (`Control.Commanding`); that column should become a commanding contribution so `RuntimeObservables` names only Platform.
- S5b can rely on `Reads.OperationalIntervals.Snapshots` (workspace) and the kinds' own `Reads.*Observables` features.
