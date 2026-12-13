# Z1-S5a Split and Contracts
Status: DONE

Design: `planes/nodes/Z1-S5-design.md` sections 3 and 6, commits 1 to 3; DEC-ORCH-18.

## What changed
- `Management.ContactPlanning` is three features. C `Management.PlanningPolicies` (policies, automation grants, their workflows and rows), B `Management.ContactRequirements` (requirements, templates, fleet-start inputs, rows), A `Management.ContactPlanning` (the rest). Manifest `planes/scripts/Z1-S5a/moves.txt` (57 rules, 70 modules, 69 files; tests and nested test module moved with them) and `moves-reads.txt` (`Store.PlanDemandCounts` to `Reads.ContactPlanOverview.PlanDemandCounts`, forced by its requirement-row query).
- Contracts: `ContactRequirement`, `...Version`, `...Template` (B); `AutomationGrant`, `FleetPlanningPolicy`, `...Version`, `...Document`, `...Approval`, `FleetPlanningPolicySchema` (C); `TemplateSchema` (B); `ExpiredPasses`, `RequirementEvaluator`, `ContactGaps`, `FleetOptimizationResult`, `ContactPlanningSearch` (A). `StationConflicts` stays a function module (it calls ground stations).
- Top modules for the web: B (13 workflow forwards), C (12), A (`fetch_plan/3`, `fetch_plan_version/4`, `requirement_uptake/3`, `reject_plan/6..7`, `skipped_passes_for_read/5`). Seven console controllers and `PlanDetail` call them. A is still unsealed (control and Reads still call its internals, S5b and S5c).
- Cross-feature rows (design section 3), fixed with new module `ContactRequirements.PlanReads`:
  - `lock_current/3`: the approval-time `FOR UPDATE` requirement lock, three private functions of `ContactPlanApprovals` moved verbatim (same transaction, same statements).
  - `fetch_referenced_versions/3`: `ContactPlans.fetch_requirements` moved verbatim.
  - `join_pinned/1`, `version_from_row/1`, `active_in_window/5`: the two requirement-row queries of `FleetPlanningRuns`. `active_in_window` takes the limit as an argument (was `maximum_requirements() + 1`); `join_pinned` takes the run's refs query and adds the two joins, so the statement is unchanged and no schema is named from A. S5b replaces both with the basis.
- `planes/unsealed_features.txt`: added `Management.ContactRequirements` and `Management.PlanningPolicies` (control and Reads still reach them: 539 edges into 25 features). `Management.ContactPlanning` stays (S5c).
- New test `test/cadence/management/contact_requirements/plan_reads_test.exs` (real connections, `RuntimeCase`): the lock returns the current version, keeps its three errors, and a second approval cannot take the row while the first holds it (`Task.yield` nil, then completes after release). The sandboxed approval test cannot show this, because inside one connection a row lock never blocks.

## Byte-identical authorization tests
Compared with `git diff -M 36d74a89f..HEAD` on the design section 8 files (grants, grant review, suspension, grant operations, approvals, expired passes, policies, policy narrowing, fleet run reviews, fleet automation, plan executions, contact grant API). Lines that are not an alias, `defmodule`, import or a bare module name: 0 (script). The literal check from the design (`grep -v 'alias\|defmodule\|Cadence\.'`) leaves only the member lines of multi-line `alias` groups:
```
-    ContactPlanApprovals,  -    ContactPlans,  -    ContactRequirements,  -    FleetRunLock  -  }
-    AutomationGrants,  -    ContactPlanApprovals,  -    ContactRequirements,  -    FleetPlanningPolicies  -  }
```
Web console tests in the list other than `contact_grant_api_test` were not touched.

## Verification
`planes/gate backend`: format, compile (warnings as errors), workspace, extensions, architecture (0 wrong-way, 0 surface, 0 schema-internal, 0 stale), dev scripts, all test-compile steps exit 0. Credo failed once on one new finding (quotes in a `@doc`), fixed in the last commit; a full `mix credo --strict` afterwards exits 0 (37 pre-existing design suggestions). `mix test.management` 1027 passed; `test/cadence/control/contact_planning` plus `test/cadence/reads` 1348 passed; 93 web console tests (plan, grant, requirement, template, policy, estimate, supersession) passed. Postgres had 22 of 200 connections.

## Deviations
- Two `FleetPlanningRuns` queries changed shape in S5a (design section 7, planned for S5b), because the split makes their requirement rows another feature's schema and the checker fails on that.
- `PlanDemandCounts` moved to Reads in this node (design S5c), same reason.
- Row moves and fixes are in separate commits; the Reads move is in the fixes commit.

## Follow-ups
S5b: re-home, basis (replaces `join_pinned` and `active_in_window`). S5c: Reads moves, seal A.
