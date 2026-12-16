# F1a Models independent of Fleet
Status: DONE

## What changed
- `Catalog.SpacecraftModelBindings` -> `Management.ModelBindings` (Fleet feature; caller `FleetSnapshot`).
- `MissionModels.RevisionDecisions` -> `Management.ModelRevisionDecisions` (Fleet). The `MissionModels` entry points `approve_revision`, `reject_revision`, `withdraw_revision`, `revision_withdrawal(s)`, `revision_separation` and the `withdrawal` type are deleted; callers (web `MissionModelRevisionController`, `Reads.MissionModelApprovals`, `Control.ModelPromotion.{Withdrawal,WithdrawnPins}`, tests) call `ModelRevisionDecisions.approve/reject/withdraw/withdrawal/withdrawals/separation`.
- `Governance.PacketDefinition{Versions,Content}`, `GovernedPacketDefinitionRow`, `PacketDefinitionFieldRow` -> `Management.PacketDefinitions` (top module, was `PacketDefinitionVersions`), `.Content`, `.DefinitionRow`, `.FieldRow` (Models). The write and read code for the rows moved out of `Governance` and `Governance.Persistence` into it (`resolve_versions/4`, `persist/2`, `persist_all/2`, `fetch/1`, `fetch_all/1`); `Governance.resolve_packet_definition_versions/4` deleted; `TelemetryProjection` calls `PacketDefinitions.resolve_versions/4`.
- Found at implementation (DEC-F1a-1): the decisions module used three `MissionModels` schemas, which the checker's schema-internal rule forbids. `MissionModels` now exposes `with_locked_revision/4`, `transition_revision/4`, `runtime_plans_ready?/3`, `withdrawn_revision_ids/3` and keeps `list_model_decisions/2`; new `MissionModels.Contracts.LockedRevision`. `DecisionRow` moved to `ModelRevisionDecisions.DecisionRow`.
- Area map: `Management.ModelBindings`, `ModelRevisionDecisions` (Fleet), `PacketDefinitions` (Models).
- `RevisionDecisionsTest` (off-convention path) moved by hand with `git mv` to `apps/cadence_reads/test/cadence/reads/management/model_revision_decisions_test.exs`, module `Cadence.Management.ModelRevisionDecisionsTest`; `packet_definition_versions_test.exs` moved by the tool to `packet_definitions_test.exs`.
- Merged `areas/integration` (G1a, G1b) cleanly.
- `git diff --shortstat areas/integration...HEAD`: 38 files changed, 789 insertions(+), 588 deletions(-) (before the report).

## Area findings
Before 29 cross-area edges, 1 role edge, 1 cycle; after 25, 1, 1 (Models no longer has an edge to Fleet).
Removed: `Catalog -> Spacecraft`, `MissionModels -> ActivationPolicy`, `MissionModels -> Governance`, `TelemetryProjection -> Governance`. No new edge (Fleet -> Models is allowed). Blocking counts all 0, 0 unmapped.

## Behaviour
- Moved bodies verbatim (`git diff -M --color-moved`); the decision flow, error atoms, evidence documents and the FOR UPDATE transaction (now `MissionModels.with_locked_revision/4`, same query and order) are unchanged. The only code that changed shape: `withdrawals/3` filters on a subquery of withdrawn revision ids instead of an inner join (one statement, same predicate); `list_model_decisions/2` body moved back to `MissionModels`.
- Test assertions are unchanged; only module names and calls changed.
- Telemetry event `[:cadence, :governance, :packet_definitions, :resolved]` keeps its name.

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN (every step exit 0).

## Targeted tests
- cadence_management: packet_definitions, packet_bindings, fleet_snapshot, governance: 42 passed.
- cadence_control: governance, model_promotion, activation refusals, monitoring apply, change-set refusals, composition pins, revision history, authored layer/head: 100 passed.
- cadence_reads: mission_models/*, model_revision_decisions, governance, composition reads, withdrawn groups, organization audit, catalog_generation: 146 passed (management dir) and 100 passed (rest).
- cadence_web: mission model console tests: 16 passed.

## Out-of-scope edits
None beyond docs prose rewritten by the tool (`docs/apogee/domain/approval-sweep.md`) and `scripts/db/schema_map.tsv` rows.

## Bugs logged
None.

## Decisions logged
DEC-F1a-1 (locked-revision operations, `DecisionRow` move, `list_model_decisions` stays in Models), DEC-F1a-2 (packet-definition rows private).

## Follow-ups / notes for downstream nodes
- `docs/authz/domain-call-sites.md` still names the old `MissionModels.approve_revision` path in a history table.
- F1b edits `Governance` next; it is 127 lines smaller.
- E3 keeps `with_locked_revision/4` and friends in `Models.MissionModels`; E4a moves `ModelRevisionDecisions` and its `DecisionRow`.
- `X0-targets.tsv` was not updated with the three new features.
