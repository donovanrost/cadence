# Z1r Reads writes nothing
Status: DONE
## What changed
- Moves (`planes/scripts/Z1r/moves.txt`, 7 rules, 13 modules, 0 alias collisions): `Reads.TelemetryLatestValues` to `Data.Telemetry.LatestValues`; `Reads.DerivedTelemetryLatestValues` to `Data.DerivedTelemetry.LatestValues`; `Reads.TelemetryLatestLimitStates` to `Data.Limits.LatestStates` (each with `Run`, `RebuildRunRow`); `Reads.FactConsumers.Telemetry` to `Data.Telemetry.FactConsumer`. Three tests moved to `test/cadence/data/{telemetry,derived_telemetry,limits}/`.
- Supervision: the fact consumer left `Reads.Supervisor` for `Data.Runtime.Supervisor`; `RootComposition` key renamed `telemetry_fact_consumer_opts`. The reads `plane_test` no longer starts it; new `plane_test/data/telemetry_fact_consumer_test.exs`; data boot test asserts it runs, reads boot test asserts it is not a Reads child. `config/job_handlers.exs` points at the data modules.
- Attention split: new `Control.Contacts.AttentionActions` (4 actions + `start_window_state/3`), 7 forwards on `Control.Contacts` (`acknowledge_missed_contact_start`, `contact_start_window_state`, `acknowledge_lost_settlement`, `retry_contact_settlement/3`, `acknowledge_scid_mismatch`, `scid_mismatch_raised?`, `scid_mismatch_lifecycle`, `scid_mismatch_retire_after_s`); `ScidMismatch` gained the open/retire rule. Deleted `Contacts.update_scheduled_contact_lifecycle`, `update_realized_contact_lifecycle`, and the old `retry_contact_settlement/1`. `ContactStartAttention`, `ContactStartAttention.Unrealized`, `ContactSettlementAttention`, `ScidMismatchAttention` now only read and build items.
- Checker: `ReadsWrites.written_calls/3` and `allowed_calls/0`, wired into `DependencyBoundary` as `reads_write` findings; two unit tests.
- `git diff --shortstat planes/integration...HEAD`: see the final message.
## Findings fixed
- 3 projections + consumer were Reads writers of data's current-value stores: now data.
- 3 attention sources wrote contact lifecycle rows from Reads: now control writes (S6/S7 shape).
## Re-homed files
`TelemetryLatestLimitStates` went to `Data.Limits.LatestStates`, not `Data.Telemetry` (it writes limit states). DEC-Z1r-1.
## Sweep of Reads calls to write-verb functions (49 hits before exclusions and allow-list)
Fixed here: ContactStartAttention (+Unrealized), ContactSettlementAttention (acknowledge, retry), ScidMismatchAttention: lifecycle writes moved to control; telemetry/derived/limit projections: moved to data.
Platform audit exception (DEC-ORCH-12.4) / Reads' own state, allow-listed: `Dashboards.LimitSelectedClockAudit` -> `OperationalEvents.persist_event`; `MissionEvents.Projection` -> `Jobs.enqueue` (own rebuild job) and `Repo.delete_all` (own table); `MissionHealthSampler` -> `Observability.record_metric`; `ScopedReadUpdates.publish` (console notification).
Console action wrappers, allow-listed, still a Reads function that calls the owning plane or Platform write and builds the item (DEC-Z1-S6-1, S7-2): `PassResolutionAttention` -> `Contacts.acknowledge_booking_conflict` (and resolve); `ExpiredGroupAttention` -> `CommandGroups.acknowledge_expired`; `ArchiveQuarantineAttention` -> `Quarantine.retry_item`, `discard_item`; `JobOutcomeUnknownAttention` -> `Jobs.decide_outcome_unknown`; `IngressBackpressureAttention` -> `Runtime.Ingress.acknowledge_dropped_frames` (authorization still in Reads); the three fixed contact sources call control through the same shape.
Real write left in Reads, allow-listed, needs a decision: `MissionModelApprovals.approve` -> `Management.MissionModels.approve_revision` (computes `retroactive` from control, then approves).
Genuinely read-only (name matched, excluded or not flagged): `resolve_*` reads (`resolve_request_bases`, `resolve_request_basis`, `resolve_contact_paths_many`, `resolve_path_template`, `resolve_library_placements`), `StationRefs.resolve`, dashboard `Contracts.*.resolve`, `OrganizationScope.put_organization_id`.
## Gate
`planes/gate backend` GREEN (architecture: 0 on every count).
## Targeted tests
Moved projection tests, async fact delivery and isolation, contact settlement/start/scid/realization tests, config_in_use, root composition and lifecycle, jobs tests path unchanged: 308 passed. `mix test.data` 1029 + 49 passed; `mix test.reads` 1301 + 2; `mix test.control` 839 + 2; cadence_web console API tests (ops counts, action queue, scid mismatch, attention, archive quarantine, job outcome unknown, pass contact, mission channel) 38 passed; architecture tests 57 passed.
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
DEC-Z1r-1.
## Follow-ups / notes for downstream nodes
- Z1z: the allow-list in `ReadsWrites.allowed_calls/0` holds eight console action wrappers and `MissionModelApprovals.approve`. Moving the action dispatch into `AttentionController` (control or Platform call, then the Reads item builder) and `approve` into the console would empty everything except the Platform audit entries.
- Z2b: describe the rule (verb list, exclusions, allow-list reasons) in the developer guide. Gaps: `apply/3`, captures and a module in a variable are not seen; verbs not in the list (for example `start`, `release`) are not caught.
- `Control.Contacts` top module grew by 8 forwards.
- `mission_events` projection (`Reads.MissionEvents.Projection`) stays in Reads: its tables are Reads' own, not plane state.
