# E6b Ground network app, second half (the `Control.*` and `Reads.*` features)
Status: DONE

## What changed
- Move tool (`areas/scripts/E6b/moves.txt`, from `area_moves.exs ground_network --layer Control --layer Reads`; pure-move commit): 21 rules, 125 modules, 121 files, 221 files rewritten. Follow-up manifests: `moves-2-supervision.txt` (`GroundNetwork.Composition`), `moves-3-tests.txt` (7 off-convention tests renamed), `moves-4-surface.txt` and `moves-5-evidence.txt` (DEC-E6b-3).
- `GroundNetwork.Application` (`mod:`): outbound allowlist check, then `GroundNetwork.Supervisor` (event ingestion, the two maintenance sweepers) from `GroundNetwork.Composition` (DEC-E6b-1). `Control.Supervisor` now starts only Contacts and Commanding; `Control.Application` only `Control.Supervisor`; `drain_order/1` stops the ingestion under the area supervisor. `sgp4` added to the area's deps.
- Config: `provider_event_ingestion`, `pass_prediction_maintenance`, `ephemeris_upload_retries`, `provider_outbound` (incl. web `runtime.exs`, dev), `job_handlers` (`pass_prediction`, `ephemeris_upload`, new `:cadence_ground_network` entry in `job_handler_apps`) and the three listener keys are `:cadence_ground_network`. Listener keys stay in the root block and Control's `test.exs`, pinned by `root_config_environments_test` and `root_composition_test`; the area's `test.exs` names `TestListeners` (DEC-E6b-4).
- Ports: X0 said delete `ephemeris_pairs` and `provider_delivery_generations`; the blocking `read_referenced` role rule forbids it, so both stay as in-area ports registered in the area's `layer.exs`, doubles and root-block lines gone (DEC-E6b-2). Needs your decision.
- Surface fixes (DEC-E6b-3): `ProviderScheduling`, `ProviderClients`, `ProviderCredentialResolver`, `ProviderContact`, `DeliveryPolicyEvaluator`, `FleetOpportunitySearch`, `ProviderEvidenceStore` (+ `EvidenceRow`) are features of their own, mapped.
- Tests (DEC-E6b-5): area has 48 test files, 202 lib files; `FakeProviderClient`, `EphemerisUploadFixtures`, `ContactScheduleFixtures` moved in; `SharedListenerFixtures` stays in Control (uses `Control.Schedule`). Area map rekeyed, `ground_network` added to `strict_areas` (+ `area_map_test`), CLAUDE.md, how-to doc paths.
- `git diff --shortstat areas/integration...HEAD`: 250 files changed, 1062 insertions(+), 860 deletions(-) (before this report).

## Area findings
Before 0 cross-area, 1 role, 0 cycles, 0 unmapped; after 0 / 1 / 0 / 0 (the one role edge is `Data.Telemetry -> DataConnections.SourceWatermarks`, E9). The pure move produced 18 surface, 1 schema-internal and 3 role findings, all fixed as above.

## Behaviour
Moved bodies unchanged. Differences: sweepers start before the Contacts and Commanding supervisors (first check 30 s after start; DEC-E6b-1); same config values under new namespaces. No persisted module name held a moved name (no `term_to_binary` golden; string literals checked).

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN (rerun after the last change).

## Targeted tests
Full suites: ground_network 339 (2 excl.), control 883 (13), reads 1708 (10), management 368, data 467, platform 375, root 127, web 905, simulator 217; `mix test.planes` passes. `check_test_homes`: 0 in ground_network, control, reads, management, data, root.

## Out-of-scope edits
Root `attention_registry_test` app list; Platform `area_map_test`; docs path fixes.

## Bugs logged
None.

## Decisions logged
DEC-E6b-1 to DEC-E6b-5.

## Follow-ups / notes for downstream nodes
- E7/E8/E10: callers of `ProviderScheduling`, `ProviderClients`, etc. already use the new names. `SharedListenerFixtures` and the Control tests under `control/ground_network/` move with Contacts.
- `ContactScheduleFixtures` keeps its name though it lives in the Ground network app.
- E12 can drop `Management.TestPorts` duplication and Management's `layer.exs` lines (E6a note).
