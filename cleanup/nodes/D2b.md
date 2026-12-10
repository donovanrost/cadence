# D2b Finish D2: test-only modules and dispatch tables
Status: DONE
## What changed
- Deleted lib modules: `Projections.ActivationStatus`, `Projections.DataSourceBindings`, `Reads.Replay`, `Reads.DerivedTelemetry`, `Runtime.DispatchRecords.DispatchDecisionRow`, `Replay.Diff` (moved, see below).
- `Replay.Diff` -> `apps/cadence/test/support/replay_diff.ex` as `Cadence.ReplayDiff`; `Store.telemetry_comparison_samples/1` removed from lib and inlined (private) in that helper (DEC-D2b-1).
- New migration `20261209000001_drop_application_dispatch_tables.exs` drops `application_dispatch_work_items` then `application_dispatch_decisions` (reversible `down`). Checked: only `priv/repo/baseline.sql` (not edited) and the deleted schema named them; no views, seeds, dev scripts, QuestDB jobs. Migrate/rollback/migrate tested on the test DB.
- ADR 015: removed the `Projections.{Activation,Contact,Command}Status` lines; points to `Projections` / `Reads` generally.
- Shortstat vs cleanup/integration: 19 files changed, 144 insertions(+), 452 deletions(-) (before this report).
## Test rewrites (before -> after)
- `activation_vertical_slice_test`: asserted `ActivationStatus.fetch` maps (requested state :approved, operational generation 1, applied generation 1 / nil, observed alignment :converged/:not_applied/:executed) after execute and after `Runtime.stop_mission`. Now asserts the same three bases directly from the live sources the projection read: `ManagementActivations.latest_request` state :approved, `ControlActivations.fetch_active_basis` generation 1, `RuntimeMissions.applied_summary` generation 1, then `{:error, :mission_runtime_not_running}` after stop. Dropped: the derived `observed` alignment atoms (only the dead projection computed them).
- `data_sources_binding_history_test` (2 tests: source-wide unavailable health skip; strict readiness policy): called `DataSourceBindings.resolve`, which = `DataSourceRegistry.resolve` fed `DataSources.list_*` + `Health.list_source_health_statuses`. Now a private `resolve_current/2` helper in the test does exactly that, same assertions.
- `data_sources_cache_policy_test`: the trailing `DataSourceBindings.resolve(...)` assertion repeated the preceding `DataSourceRegistry.resolve(persisted?: true)` assertions on the same binding; deleted (it asserted only the dead wrapper).
- `replay_test`: `ReplayReads.*` -> `Control.Replay.Store.*` (same functions, delegates); `ReplayDiff` -> test-support module. Assertions unchanged.
- `derived_telemetry_test`, `limits_test`, `derived_telemetry_latest_values_test`: `Reads.DerivedTelemetry.{latest_value,sample_history,latest_values_for_mission}` -> `DerivedTelemetry.Store.{latest_value(nil,..),list_samples(point_id:),list_latest_values}`; assertions unchanged.
- `persist_telemetry_ingress{,_archive,_runtime}_test`: removed `count_dispatch_decisions_for_evidence(...) == 0` assertions and helper (counted a table nothing writes). The `result.dispatch_decisions` assertions stay.
## Verified not dead (kept)
- `Cadence.Replay` replay dispatch rows (`ReplayDispatchDecisionRow`/`WorkItemRow`, tables `replay_dispatch_*`): lib writes them; untouched.
- `CadenceWeb.Console.DataSourceBindingsController`: unrelated name, live.
## Gate
`cleanup/gate backend`: every step green except credo (4 alias-order readability findings in the four tests I edited). Fixed; re-ran `mix format --check-formatted` (clean) and `mix credo --strict` on those files (no issues). Did not re-run the whole gate after the alias-only fix.
## Targeted tests
All green (52 passed in the first run, 14 re-run after alias fix): persist_telemetry_ingress{,_archive,_runtime}_test, replay_test, derived_telemetry_test, limits_test, projections/derived_telemetry_latest_values_test, activation_vertical_slice_test, dashboards/data_sources_binding_history_test, data_sources_cache_policy_test.
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
DEC-D2b-1.
## Follow-ups / notes for downstream nodes
- `baseline.sql` still creates the two tables; the new migration drops them.
- Migration version `20261209000001`: orchestrator re-checks collisions with C1 / D4.
