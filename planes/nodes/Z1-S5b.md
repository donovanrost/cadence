# Z1-S5b Re-home and PlanningBasis
Status: DONE

Design: `planes/nodes/Z1-S5-design.md` sections 2, 4, 7 and 8 (commits 4 to 7); DEC-ORCH-18.

## What changed
- **Re-home to `Control.ContactPlanning`** (manifest `planes/scripts/Z1-S5b/moves.txt`, 17 rules, 25 modules and rows, tests moved with them): `FleetPlanningRuns`, `FleetRunLock`, `FleetRunReviews`, `FleetPlanningStarts`, `FleetOptimizer` (+ `Constraints`, `Scoring`, `SelectionIndex`), `RepairLinks`, `FleetPlanningDecision`, `FleetPlanningRunRequirementRef`, `PlanOperations`, `PlanSubmissions`, `PlanResubmission`, and the rows `FleetPlanningRunRow`, `...RequirementRefRow`, `...DecisionRow`, `...ScoreDocumentRow`, `PlanOperationRow`, `PlanSubmissionRow`. `Control.Contacts` calls `FleetRunLock` directly (same layer).
- **B top** (`Management.ContactRequirements`): the seven fleet-start functions (`fleet_start_inputs/3..5`, `fleet_start_estimate/3..4`, `materialize_template/3`, `prepare_template_supersession/4`, `cancel_prepared_template_supersession/4`, `fleet_start_review/2`, `fleet_start_policy/1`), `materialize_active_templates/4..5` and `fleet_run_requirement_limit/0`. The limit now lives in `FleetStartInputs.maximum_requirements/0` (body moved, the control run store calls it), so management no longer calls control.
- **A top** (`Management.ContactPlanning`), all one-line forwards: `planning_basis/3`; plans (`fetch_plan_locked/3`, `create_plan/3..4`, `new_plan_version/5..6`, `submit_plan/5..6`, `selected_snapshots/4`, `fetch_opportunity_snapshot/3`, `start_execution_projection/5`, `update_execution_projection/7`); approvals (`list_plan_approvals/3`, `plan_separation_required?/1`, `fetch_approved_plan/3`, `approve_plan/6..7`); `describe_skipped_passes/5`, `station_conflicts/3`; the results port (11 functions plus the three paged lists); the publishers (`publish_plan_update/3`, `plan_changed/2`, `plan_unconfirmed_at/3`). **C top:** `authorize_automation/5..6`.
- **PlanningBasis** (`Contracts.PlanningBasis` with `Contracts.PlanningBasis.Query`; builder `PlanningBasisBuilder`, internal to A). Control reads policy and requirements only through `planning_basis/3`: `FleetPlanner` (`exact_policy`, `ensure_active_policy`, `exact_requirements`), `FleetPlanningRuns` (create's active policy, the active-window and explicit requirement selection, `optimization_requirements`, `requirements_current?`), `FleetRunReviews.load`, `FleetRepairs`, `FleetRunRepairs` (active, and active locked), `Planner` (one requirement). Drift is data in `basis.drift`; control still decides what it means and returns the same errors.
- **Control top:** `fetch_fleet_run/3`, `maximum_fleet_run_requirements/0` (the draft controller) and `plan_submissions/3` (Reads, because `PlanResubmission` also reads it). `FleetPlanningRuns.repairs_for/3` moved to `Reads.ContactPlanOverview` (only that screen asked; same statement).
- Alias order fixed in the touched control modules. `PlanReads.join_pinned/1` and `version_from_row/1` (S5a's interim) are deleted; `active_in_window/5` stays under the basis.
- `planes/unsealed_features.txt` unchanged: A, B and C still have Reads edges (S5c). Control and web have none left (311 edges to unsealed features in all; the three features: 13 into A, 8 into B, 3 into C, all from Reads).

## Body changes (design section 7)
- The two pinned-requirement statements of the run store (the refs-with-requirements join) are gone: control passes its own refs as pins and the builder reads `fetch_many` in batches of 500. A run of N requirements now costs about N/500 small keyed reads instead of one join; this is the planner's offline path, not a console request. `requirements_current?` and `exact_requirements` were two copies of one predicate and are now one.
- `FleetPlanningRuns.create` takes its requirements from the basis (window or ids) with the same limit check in control.

## Byte-identical authorization tests
Compared with `git diff -M c07df612d..HEAD` over the section 8 files plus the run, start and planner tests. Changed lines that are not an alias, `defmodule`, import or bare module name: 0 (script). The design's literal check (`grep -v 'alias\|defmodule\|Cadence\.'`) over the whole test diff leaves only the member lines of multi-line `alias` groups and one blank line:
```
-    FleetOptimizer,  -    FleetPlanningRuns,  -    FleetPlanningStarts  -  }  +(blank)
-    ContactPlanApprovalRow,  -    PlanOperationRow  +    ContactPlanApprovalRow
```
New tests: `test/cadence/management/contact_planning/planning_basis_test.exs` (7). The lock test from S5a is unchanged.

## Verification
`planes/gate backend` GREEN (format, compile with warnings as errors, credo --strict, workspace, extensions, architecture 0 wrong-way, 0 surface, 0 schema-internal, dev scripts, every test-compile step). `mix test.management` 990 passed; `mix test.control` 840 passed; `test/cadence/reads` 1310 passed; 119 web console tests (plans, grants, requirements, templates, policy, drafts, estimates, supersession) passed. Postgres had 22 of 200 connections at the start.

## Follow-ups
S5c: Reads moves (`Reads` still calls A, B and C internals for list, history and setup screens) and the seal of A; then delete the three lines from `planes/unsealed_features.txt`.
