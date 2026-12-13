# Z1-S5c Reads moves and seal
Status: DONE

Design: `planes/nodes/Z1-S5-design.md` section 6 and section 8 commits 8 and 9; DEC-ORCH-18; ruling DEC-Z1-S5c-1.

## Totals (`planes/scripts/Z1/unsealed.exs`)
| | before | after |
|---|---:|---:|
| Surface edges into unsealed-listed features | 216 in 15 features | 192 in 12 features |
| `Management.ContactPlanning` / `ContactRequirements` / `PlanningPolicies` | 13 / 8 / 3 (all from Reads) | 0 / 0 / 0, lines deleted from `planes/unsealed_features.txt` |

The architecture check reports 0 wrong-way, 0 surface, 0 reads-write, 0 schema-internal, 0 stale entries.

## What changed
- **Five no-row helpers are one-module features** (manifest `planes/scripts/Z1-S5c/moves.txt`, 6 rules, 8 modules with tests): `Management.PlanUpdates`, `Management.ApprovedPlans` (with `Contracts.ApprovedContactPlan`), `Management.PlanSupersession`, `Management.SkippedPasses`, `Management.StationConflicts`. Control, Reads and the console call the module itself, so the 11 forwards for them (and the three dead paged-list forwards) are gone from A's top. `Planner.list_*_page` existed only for `planning_result_pages_test`, which now calls `PlanningResults`.
- **Top modules by distinct name (def heads):** A `Management.ContactPlanning` 28 (33), B `ContactRequirements` 28 (34), C `PlanningPolicies` 14 (16). A was 37 (42) before this node. Under 30 by name; the heads include arity variants (`create_plan/3,4`, `reject_plan/6,7`...). A carve of the results port stays rejected (DEC-ORCH-18.2).
- **Reads on the tops:** `list_plans`, `list_plan_versions`, `fetch_plan`, `fetch_plan_version`, `selected_snapshots`, `list_plan_approvals`, `list_planning_snapshots` and `planning_basis` (A); `fetch_requirement`, `fetch_requirement_version`, `list_current_requirements`, `list_requirement_templates`, `preview_template_occurrences`, `resolve_template_targets` (B); `fetch_policy`, `list_policy_approvals` (C). Fourteen Reads modules edited.
- **Moved into Reads, statement unchanged:** `FleetPlanningPolicies.list_versions` (to `Reads.OrganizationAudit.PolicyEvents`) and `ContactRequirements.fetch_versions` (to the new `Reads.RequirementList`), on top of `repairs_for` in S5b. Two more candidates stayed, because tests call them and tests count as callers under DEC-ORCH-18.6: `ContactPlans.list_versions` and `ContactRequirements.list`. `would_supersede` and `preview_occurrences` sit on helpers others use. The design expected about 11 Reads moves; the strict rule gives 3. The rest are top functions or the carved modules.
- Active-policy reads in Reads (`PlanRepairHeader`, `PlanningSetup`) go through `planning_basis/3`.

## Byte-identical authorization tests
`git diff -M c86fdb48e..HEAD` over `apps/cadence/test` and `apps/cadence_web/test`, lines that are not an alias, `defmodule` or `Cadence.` reference, excluding `planning_result_pages_test.exs`: none. `planning_result_pages_test.exs` (a pagination test, not on the section 8 list) changed `Planner.list_*_page` to `PlanningResults.list_*_page`, with the same arguments and assertions; formatter line breaks only otherwise.

## Verification
`planes/gate backend` GREEN (format, compile with warnings as errors, credo --strict, workspace, extensions, architecture, dev scripts, every test-compile step). `mix test.management` 990 passed; `mix test.reads` 1310 passed; `mix test.control` 840 passed; 119 web console tests (plans, grants, requirements, templates, drafts, policy) passed. The first test run found three tests that call `ContactRequirements.list` and `ContactPlans.list_versions` directly; I put both back and moved the rest of the reads to the tops. Postgres had 6 of 200 connections at the start.

## Follow-ups
None for contact planning. The remaining unsealed features are S7 to S9 and Z1c.
