# G1a Data connections inbound fixes
Status: DONE

## What changed
- Move (`areas/scripts/G1a/moves.txt`): `Control.DataSources.Probes.*` (Telemetry, QuestDB) -> `Control.TelemetryProbes.*`, new feature mapped `{:telemetry, :orchestration, "Telemetry.Probes"}`; targets tsv and the E9 manifest updated. The probe stays registered through the telemetry adapter's `probe_module` (already the Probe seam).
- `SourceWatermarks.Retention` takes the horizon from its `settings` (`Platform.Retention.operational_event_days(settings, :watermark)`); `Data.Retention.watermark_event_days/1` deleted.
- New `Control.DataSourceWrites.Contracts.SwitchGuard` (`shared?/1`, `check_switch/2`, `source_ref/1`, `payload/4`, `audit/5`); `PlatformBindings` implements it; `DataSourceWrites` reads `config :cadence_control, :switch_guard`.
- New `Control.DataSources.Contracts.QuestDBSchema` (`migrations_path/0`, `apply_migrations/1`), implemented by `Control.TelemetryProbes.QuestDBSchema`; `ManagedQuestDBProvisioning` reads `:questdb_schema` (needed to clear the second `Data.Telemetry` file).
- Both keys registered in `apps/cadence_control/config/layer.exs`; root config test lists them.
- `git diff --shortstat areas/integration...HEAD`: see the final message.

## Area findings
Cross-area edges 45 -> 42 (role edge 1, cycle 1, unmapped 0, unchanged). Removed: `DataSourceWrites -> PlatformBindings`, `DataSources -> Data.Telemetry`, `SourceWatermarks -> Data.Retention`.

## Behaviour
Same probe results (modules moved, bodies unchanged), same blast-radius refusal (PlatformBindings bodies unchanged), same watermark cutoff in a running node (the Data tree passes `observation_days` to every rule). Verified by the tests below.

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN.

## Targeted tests
cadence_data (source_watermarks, retention, platform retention): 15; cadence_control (managed QuestDB provisioning and jobs): 15; cadence_reads (data source writes, probe, credentials, source watermarks, platform binding audit, operational events retention): 51; cadence_web (data source bindings and writes API): 15; root config environments: 5. All passed.

## Out-of-scope edits
None beyond the root config test listing the two registrations.

## Bugs logged
None.

## Decisions logged
DEC-G1a-1 to DEC-G1a-3.

## Follow-ups / notes for downstream nodes
- The `ManagedQuestDBProvisioningJobs` / `TSDBBackendLifecycleJobs` policy capture is still in `Cadence.Application`; it needs a DataConnections `job_handlers/1` mechanism, so it is left to E5 (not a fit for this node).
- A direct `sweep_chunk/3` call without `:observation_days` in settings now defaults to 30 days (DEC-G1a-3).
