# Z1-S5 ◆ ContactPlanning: design

Status: DESIGN (waiting for the orchestrator). Committed: this file and `planes/nodes/Z1-S5-triage.tsv`.
Nothing else is touched.

Inputs read: AGENT_GUIDE (design nodes), `Z1-design.md` (sections 1 to 3.5, 4.1), DAG (Z1 and S5), DECISIONS
(ORCH-8, ORCH-17.1 to 17.7, C3-1 to 4, C5-2 to 3, C2-3), the checker's `surface` and `schema_internal`
rules, and the code in `management/contact_planning` (about 130 modules), `control/contact_planning` (16),
their callers in Reads, `cadence_web` and `Control.Contacts`. Measured with
`planes/scripts/Z1/unsealed.exs --detail/--functions Management.ContactPlanning` (101 edges, 36 sink
modules), plus a per-function caller table I built from the same text scan (cited below).

## 1. Summary

1. **The hypothesis holds for the run lifecycle and fails for the surface.** Re-homing the run lifecycle to
   control and giving control one `PlanningBasis` removes about 70 of the 109 control function uses. But
   what is left is not about 30 functions. Counted per function it is **about 75** (section 5): 29 are
   console authoring workflows only the web calls, and 11 are the results port. One top module of 75
   forwards is exactly the facade ADR-025 section 4 forbids.
2. **So the feature is three features, plus the re-home.** The management plane's `ContactPlanning`
   splits into three features along the table seams, with only 5 cross-feature schema references to fix
   (section 3). Same-layer calls between management features are not surface edges (the checker's rule is
   `source.layer != sink.layer`, `dependency_boundary.ex:131`), so the split costs no new top-module
   functions between them. Only rows are private.
   - `Management.ContactPlanning` (A): plans, versions, approvals, the approved-plan handoff, planning
     results. Top module about 35.
   - `Management.ContactRequirements` (B): requirements, templates, occurrences, template days and
     supersession, the fleet start's inputs and materialization. Top module about 26.
   - `Management.PlanningPolicies` (C): fleet planning policies, automation grants, their workflows.
     Top module about 14.
3. **Re-home to `Control.ContactPlanning`:** `FleetPlanningRuns` (lifecycle, rows, decisions, refs),
   `FleetRunLock`, `FleetRunReviews`, `FleetPlanningStarts`, `FleetOptimizer` and its three helpers,
   `RepairLinks`, and, reversing DEC-C5-2 for this one module, `PlanResubmission` with `PlanOperations`
   and `PlanSubmissions`. Each is confirmed by who writes its tables (section 2).
4. **`PlanningBasis`** is one Contracts struct plus one query struct, built by A from B and C, handed to
   control by one top function (section 4). It replaces 7 keyed functions and three joins.
5. **Not changed:** who may approve a plan, what a grant permits, the approval statements, the idempotency
   digest. Approval acts are flagged in section 6 and 9. Every function body that moves moves verbatim,
   with the exceptions listed in section 7.
6. **Size:** the DAG says L. With the split this is XL. I recommend three nodes (S5a, S5b, S5c, section 8).

## 2. Re-home list: who writes each table

Rule applied: a module re-homes to control when **every writer of its tables is control after the move**
and **no management module reads its rows or calls it**. A table that management reads cannot move, even if
control writes it (management may not depend on control).

| Module (rows) | Writers today | Management readers | Decision |
|---|---|---|---|
| `FleetPlanningRuns` (`fleet_planning_runs`, `_requirement_refs`, `_decisions`, `_score_documents`) | `FleetPlanningRuns` (lifecycle: control calls 7, create via `FleetPlanningStarts`), `RepairLinks` | none (row modules are referenced by `FleetPlanningRuns` and `RepairLinks` only; `FleetStartInputs` uses the constant `maximum_requirements/0`) | **control.** Reads reads rows (allowed). `maximum_requirements/0` moves with it; `FleetStartInputs` gets the number as an argument. |
| `FleetRunLock` | none (advisory lock, no rows) | none | **control.** `Control.Contacts` calls `key_held?/1`: same layer, no edge. |
| `FleetRunReviews` | none | none | **control.** It authorizes with `:operate_mission`; moves verbatim. |
| `FleetPlanningStarts` (+ `admit/2`, evidence rules) | via `FleetPlanningRuns.create_reviewed` and requirement materialization, one transaction | none (only caller is `Control.ContactPlanning`) | **control**, but it writes requirement rows too, so it composes seven B top functions in one control transaction (below). Flagged: reviewed start. |
| `FleetOptimizer` (+ `Constraints`, `Scoring`, `SelectionIndex`) | none (pure) | none | **control.** Inputs become Contracts (policy version, evaluator). |
| `RepairLinks` | writes `fleet_planning_runs.result_summary_document` | none | **control** with the run rows. |
| `PlanningResults`, `FleetSnapshotReader` (`contact_planning_runs`, `_searches`, `contact_opportunity_snapshots`) | `PlanningResults` (called by control's planner) | **`ContactPlans`** reads all three row kinds (create, `selected_snapshots`, `fetch_opportunity_snapshot`) | **stays in A**. Z1-design guessed "run half to control"; the reader decides, so it cannot. It becomes the results port (11 functions). |
| `PlanOperations`, `PlanSubmissions`, `PlanResubmission` (`contact_plan_operations`, `contact_plan_submissions`) | `PlanApproval` (control), `PlanResubmission` | none after the move (`PlanResubmission` is called only by `Control.ContactPlanning`) | **control.** This reverses DEC-C5-2 for `PlanResubmission` only (it chose management because the module touches only management and platform; the table writers say control). `GrantOperations` is the grants twin and stays in C. |
| `PlanUpdates` | none (publishes) | used by A, B, and the re-homed runs | **stays in A**, three top functions. |
| `PlanSupersession` | none | `ContactPlans.check` (internal) | stays in A. |
| Plans, versions, approvals, requirement refs, grants, policies, requirement rows | A, B, C | | stay (authored intent, approvals) |

The seven B functions `FleetPlanningStarts` composes (all keyed to the start; each is the existing
function, no body edit): `fleet_start_inputs/3..5` (`FleetStartInputs.load`), `fleet_start_estimate/3..4`,
`materialize_template/3` (`FleetStartMaterialization.materialize`), `prepare_template_supersession/4`,
`cancel_prepared_template_supersession/4`, `fleet_start_review/2`, `fleet_start_policy/1`. The transaction,
`SET LOCAL enable_seqscan = off` and the review-evidence compare stay in `FleetPlanningStarts`.

Approval acts among them: none is an approval of a plan or a grant. `FleetRunReviews.authorize/2` and the
reviewed start check `:operate_mission` and a hash of the evidence an operator saw; both move whole.

## 3. The split of Management.ContactPlanning

Partitioned by table owner; module counts from the tree.

- **C `PlanningPolicies`:** `FleetPlanningPolicies`, `FleetPlanningPolicy`, `FleetPlanningPolicyVersion`,
  `_Approval`, `_Document`, `PolicyNarrowing`, `PlanningPolicy`, the `AutomationGrant*` family, `Grant*`,
  `PlanningGrants`, `PlanningGrantDecisions`; rows: policy, version, approval, grant, grant decision,
  grant operation. Depends on nothing outside itself and Platform.
- **B `ContactRequirements`:** `ContactRequirements`, `ContactRequirementTemplates`, `...Occurrence`,
  `...TemplateVersion`, `PlanningRequirements`, `PlanningTemplates`, `PlanningOperations`, `TemplateDays`,
  `TemplateDayReview`, `TemplateDescriptions`, `TemplateSupersession`, `TemplateTargets`,
  `RequirementSchedule`, `RequirementListing`, `FleetStartInputs`, `FleetStartMaterialization`,
  `FleetStartProjection`; rows: requirement, version, occurrence, template, template version, day counts.
- **A `ContactPlanning`:** `ContactPlans`, `ContactPlanApprovals`, `ApprovedPlans`, `PlanSupersession`,
  `PlanUpdates`, `SkippedPasses`, `PlanningResults`, `FleetSnapshotReader`; rows: plan, version, approval,
  opportunity and requirement and run refs, run, search, snapshot.

Cross-feature schema references (`schema_internal`, found by scanning each module's `*Row` names against
the owner of the row), the only ones that exist:

| Module | Row of | Fix |
|---|---|---|
| `ContactPlans.fetch_requirements` (line 768) | B | call B's `fetch_versions/3`-style keyed read; statement moves to B |
| `ContactPlanApprovals.lock_requirement_row` / `fetch_current_requirement_version` (lines 463 to 496) | B | **approval path.** The two statements (`FOR UPDATE` on the requirement row, then the current version) move verbatim into one B function called in the same transaction. `validate_current_requirement` stays. |
| `FleetPlanningRuns` (select active requirements, pinned join) | B | becomes the basis (section 4) |

The other direction (B calls A: `TemplateDays`, `TemplateSupersession`, `TemplateDayReview`,
`FleetStartInputs` ask `ContactPlans` which requirements are taken up; `PlanSupersession` asks B) is a
mutual call between two management features. It is legal and unchecked (no cycle rule in the checker),
and breaking it would mean moving plan-uptake queries into B (a schema violation). I accept it and note
it as a risk.

Rejected:
- **One feature, one top module (73 functions).** Facade. Rejected by ADR-025 section 4 and Z1 summary 2.
- **A `Management.ContactPlanning.Authoring.*` second surface for the web workflows.** Needs an ADR
  amendment (DEC-ORCH-17.1 allows `Queries.*` only for Reads), and it would hide the same 29 functions.
- **Carving `Management.PlanningResults` as a fourth feature** to bring A under 30. `ContactPlans.create`
  joins `contact_plan_opportunity_refs` with snapshot rows in three places, so the carve would turn
  three joins into cross-feature pairs of statements (the DEC-C5 CompositionPins cost, on the plan
  create path). Offered as question 2.
- **Passing snapshots down by value so results rows can leave A.** Changes `ContactPlans.create`'s
  semantics on the approval path; out of scope ("approval must not change").

New feature names read as flight work: plans, requirements, policies. `Management.Governance` already
exists, so C is not named governance. The three are born sealed (not added to
`planes/unsealed_features.txt`); `Management.ContactPlanning` leaves that file in the last commit.

## 4. PlanningBasis

### Contracts

```elixir
# Cadence.Management.ContactPlanning.Contracts.PlanningBasis
defstruct [
  :organization_id,
  :mission_id,
  :policy,           # Contracts.FleetPlanningPolicyVersion (the exact or active version asked for), or nil
  :active_policy,    # %{policy_id, version, content_sha256}: the version in force now, or nil
  requirements: [],  # [{Contracts.ContactRequirement, Contracts.ContactRequirementVersion}], request order
  drift: [],         # [{:policy | {:requirement, id}, :changed | :closed | :missing}]
  :read_at           # DateTime, truncated, for logs
]

# ...Contracts.PlanningBasis.Query
defstruct [
  policy: :active | {:exact, policy_id, version} | :none,
  requirements: :none | {:pinned, [%{contact_requirement_id, contact_requirement_version, input_content_sha256}]}
                | {:window, from, until} | {:ids, [id]},
  lock: false        # true: FOR UPDATE on the active policy, as fetch_active_locked does; caller's transaction
]
```

`FleetPlanningPolicyVersion`, `FleetPlanningPolicy`, `FleetPlanningPolicyDocument` and
`FleetPlanningPolicyApproval` are plain structs and decoders (no Repo, checked by grep), so they move to
Contracts with it. `drift` is data: control keeps deciding what drift means (`:fleet_planning_input_drift`),
the basis only reports it.

### Who builds it, how control gets it

A builds it (`Management.ContactPlanning.PlanningBasisBuilder`, internal) by calling C
(`fetch_active/2`, `fetch_active_locked/2`, `fetch_version/4`, same layer) and B (`fetch_many/3`, and the
two statements that used to be joins in `FleetPlanningRuns`, section 7). Control calls one top function:

`Management.ContactPlanning.planning_basis(organization_id, mission_id, %PlanningBasis.Query{})
:: {:ok, PlanningBasis.t()} | {:error, term()}`

It takes ids and no `Scope`, as every function it replaces does (`FleetPlanningPolicies.fetch_active/2`,
`ContactRequirements.fetch_many/3`). No authorization is added or removed.

It replaces these control uses (all in `fleet_planner.ex`, `fleet_run_repairs.ex`, `fleet_repairs.ex`,
`planner.ex`, and the re-homed `FleetPlanningRuns`): `FleetPlanningPolicies.fetch_active/2`,
`.fetch_active_locked/2`, `.fetch_version/4`, `ContactRequirements.fetch/3`, `.fetch_many/3`,
`FleetPlanningRuns.optimization_requirements/1` and `.requirements_current?/1`, and the private
`exact_requirements`, `ensure_active_policy`, `exact_policy`, `current_version_for_ref` in `FleetPlanner`.
Control's own refs (`fleet_planning_run_requirement_refs`) are control rows; it passes them as the `pinned`
list.

### Why this is not a 40-forward facade

`PlanningBasis` is one function and two structs for seven keyed reads. The remaining control needs are
section 5's A list: each is a keyed use case with a single statement, none is a pass-through of a
store (`PlanningResults` is 11 only because its rows must stay beside `ContactPlans`). The web authoring
group does not touch control at all and sits in B and C.

## 5. The top modules

Arities are measured from the `def` heads (`..` shows a default argument). "R" marks a function Reads also
calls. All are one-line forwards or the existing function renamed; none edits a body.

**A `Management.ContactPlanning` (35)**

| Group | Functions |
|---|---|
| Basis (1) | `planning_basis/3` |
| Plans (11) | `fetch_plan/3`, `fetch_plan_locked/3`, `fetch_plan_version/4` (R), `list_plans/2..3` (R), `create_plan/3..4`, `submit_plan/5..6`, `selected_snapshots/4` (R), `fetch_opportunity_snapshot/3`, `start_execution_projection/5`, `update_execution_projection/7`, `requirement_uptake/3` |
| Approvals (5) | `list_plan_approvals/3` (R), `reject_plan/6..7`, `plan_separation_required?/1`, `fetch_approved_plan/3`, `approve_plan/6..7` |
| Passes (3) | `describe_skipped_passes/5` (R), `skipped_passes_for_read/5`, `station_conflicts/3` (R; `StationConflicts` calls Comms' `StationRefs`/`StationAvailability`, so it cannot be Contracts, and S2 makes those Comms top calls) |
| Results port (11) | `start_planning_run/1`, `complete_planning_run/6`, `fail_planning_run/3`, `fetch_planning_run/3`, `fetch_planning_runs/3`, `list_planning_runs/3`, `list_planning_searches/3`, `list_planning_snapshots/3` (R), `stream_fleet_snapshots/3`, `planning_run_ids_for_fleet_snapshots/3`, `insert_fleet_entries/1` |
| Updates (3) | `publish_plan_update/3`, `plan_changed/2`, `plan_unconfirmed_at/3` |
| Supersession (1) | `plan_supersession/4` (R) |

35 is over the "about 30" trigger. I did the (d) review that trigger asks for: the fix was the split and the
re-home, not more forwards. The remainder is a plan store plus its results port; section 3 says why it is
not split further, and question 2 asks whether to.

**B `Management.ContactRequirements` (26).** Web workflows (13): `list_requirements/3`,
`requirements_by_template/3`, `get_requirement/3`, `save_requirement/4`, `end_requirement/5`,
`requirement_schema/n` (today `PlanningRequirements.schema`), `list_templates/2`, `get_template/3`,
`summarize_templates/2`, `preview_template/5`, `save_template/4`, `transition_template/5`,
`review_template_days/4`. The fleet start's seven (section 2). Control: `materialize_active_templates/4..5`.
Reads (also used inside B): `list_requirement_templates/2..3`, `fetch_requirement/3`,
`fetch_requirement_version/4`, `resolve_template_targets/3`. Plus the one approval-time lock read from
section 3 (`lock_current_requirement/n`, called by A in the same transaction). That is 13 + 7 + 1 + 4 + 1 = 26.

**C `Management.PlanningPolicies` (14).** `policy_permissions/2`, `get_policy/2`, `save_policy/4..5`,
`decide_policy/5`, `fetch_policy/2` (R), `list_policy_approvals/3` (R), `issue_grant/3`, `load_grant/2`,
`revoke_grant/4`, `approve_grant/4`, `narrow_grant/4`, `reject_grant/4`, `resume_grant/4`,
`authorize_automation/5..6`.

**Control top (`Control.ContactPlanning`, already sealed) gains two:** `fetch_fleet_run/3` and
`maximum_fleet_run_requirements/0`, for `ContactDraftController`. Nothing else outside control calls the
re-homed modules.

Sum: 35 + 26 + 14 = 75, in three tops instead of one. The hypothesis' "about 30 + 20" was an underestimate
by the console workflows (29) and the results port (11).

## 6. Contracts moves and Reads moves

**To Contracts** (pure, no Repo, grep-checked): `ContactPlanningSearch`, `FleetPlanningPolicy`,
`...Version`, `...Document`, `...Approval`, `FleetPlanningPolicySchema`, `TemplateSchema`,
`RequirementEvaluator`, `ContactGaps`, `FleetOptimizationResult`, `ExpiredPasses` (digest golden test
moves with it, byte-identical). `StationConflicts` is not pure (it calls Comms), so it is a top function. `PolicyNarrowing` and `RequirementSchedule` stay
internal (A and B use them, no outsider does). `ContentHash` is already there.

**To Reads, each keeping its single statement** (DEC-ORCH-8, DEC-ORCH-17.1; the rule I used: a function moves
only when no module outside Reads calls it, **counting callers in the same layer**; otherwise it becomes the
top function above and Reads calls that). Checked with the caller table:

| Function | Reads module (proposed) |
|---|---|
| `ContactPlans.list_versions/3` | `Reads.ContactPlans.Versions` (next to the plan history) |
| `ContactRequirementTemplates.preview_occurrences/3..4` | `Reads.PlanningSetup` family |
| `ContactRequirements.fetch_versions/3`, `.list/2..3` | `Reads.ContactPlanOverview.Demand`, `Reads.RequirementLabels` families |
| `FleetPlanningPolicies.list_versions/3` | `Reads.PolicyEvents` |
| `PlanSupersession.check_many/3`, `.would_supersede/3` | `Reads.ContactPlanOverview` |
| `FleetPlanningRuns.repairs_for/3` (after the re-home; reads control rows) | `Reads.ContactPlanOverview` |
| `PlanSubmissions.list/3` (after `PlanResubmission` re-homes) | `Reads.PlanHistory` |
| `Store.PlanDemandCounts` (whole module) | `Reads.ContactPlanOverview.PlanDemandCounts` |

That is about 11 of the 30 Reads edges. The other 19 are Contracts (about 7: structs and pure
helpers) and top-module calls (about 12: `fetch_plan`, `list_plan_approvals`, `selected_snapshots`,
`fetch_requirement`, `fetch_policy`, and similar), because control or an internal caller uses the same
function. A Reads module calling a top function is a legal surface edge.

Function names above in `Reads.*` are proposals; the implementer reads the neighbouring Reads module first
(DAG rule: match the most similar existing one).

## 7. Body edits (exceptions to "moves and forwards only")

1. `FleetPlanningRuns.pinned_requirements_query` and `select_active_requirements` (control, after the move)
   joined run refs with requirement rows. The refs are control rows and the requirement rows are B's, so
   each join becomes the basis: control passes the pins, B runs one statement over its own rows (requirement
   ⋈ version for these ids and versions, or for the window). One statement in B replaces one in control, so
   the request cost is unchanged; the semantics (ordering by requirement id and version, the equality on
   the content hash) are pinned by the existing tests.
2. `ContactPlans.fetch_requirements` and the approval-time requirement lock (section 3). Verbatim
   statements, new owner.
3. `FleetStartInputs` takes the 50,000 and requirement-count limits as arguments instead of calling
   `FleetPlanningRuns.maximum_requirements/0` (constant moves with the runs).
4. `FleetPlanningStarts` calls B top functions instead of sibling modules.
5. Alias and module-name changes by the move tool everywhere.

No statement in any approval, grant or policy decision path is rewritten except item 2, and that is a move.

## 8. Commit order and tests

Three nodes, in this order, each gate-green on its own (S5 waits for Z1a and S2 as in the DAG):

**S5a split and Contracts (mechanical, move tool).**
1. Contracts moves (manifest `moves-contracts.txt`); tests move with the modules.
2. Split C, then B, then the A residue (manifests `moves-policies.txt`, `moves-requirements.txt`): modules,
   rows, tests. Two same-layer calls from A to B rows get the fixes of section 3.
3. B and C top modules (forwards), callers in `cadence_web` switched. A top added with the Plans, Approvals,
   Passes groups; web edges to `Management.ContactPlanning` end here.

**S5b re-home and basis.**
4. B's seven fleet-start functions and `materialize_active_templates` exposed (needed before the move).
5. Re-home: `FleetPlanningRuns` (with rows and tests), `FleetRunLock`, `FleetRunReviews`, `FleetOptimizer`,
   `RepairLinks`, `FleetPlanningStarts` (manifest `moves-run.txt`). `PlanResubmission`, `PlanOperations`,
   `PlanSubmissions` in their own commit.
6. `PlanningBasis` structs, builder and the control call sites (section 7 item 1), one commit with its
   tests (`planning_basis_test.exs`: exact, active, locked, pinned drift, window).
7. A's results port and updates groups; control switched off the internal modules.

**S5c Reads and seal.**
8. Reads moves (section 6), one commit per Reads module, tests moved.
9. Delete `Management.ContactPlanning` from `planes/unsealed_features.txt`; run `unsealed.exs` and paste
   the before (101) and after (0) totals in the report.

Tests move with their modules. Counts: 26 management test files and 8 control test files, all of which keep
their assertions; the moves rename modules and paths. Targeted runs per commit:
`cd apps/cadence && mix test test/cadence/management/contact_planning test/cadence/control/contact_planning`
(and the moved paths), plus these `cadence_web` console tests after commits 3 and 7:
`contact_plan_api_test`, `contact_plan_approve_test`, `contact_plan_approve_hardening_test`,
`contact_plan_old_actor_rows_test`, `contact_plan_submit_test`, `contact_plan_review_test`,
`contact_plan_author_membership_test`, `contact_plan_days_api_test`, `contact_plan_notes_test`,
`contact_grant_api_test`, `contact_requirement_api_test`, `contact_requirement_operation_test`,
`contact_template_api_test`, `planning_policy_api_test`, `draft_template_estimate_api_test`,
`template_supersession_test`, `requirement_held_by_api_test`. Full suites only at the milestone (DEC
DAG orchestration). `planes/gate backend` before each final commit, every exit code read.

Authorization and approval tests that must stay byte-identical (only module names in aliases, `describe`
strings and paths may differ; no assertion, fixture or expected error may change). I will verify with
`git diff -M <base>..HEAD -- <files> | grep '^[+-]' | grep -v 'alias\|defmodule\|Cadence\.'` returning nothing:

- `management/contact_planning`: `automation_grants_test`, `automation_grant_review_test`,
  `grant_suspension_test`, `grant_operations_test`, `contact_plan_approvals_test`,
  `expired_passes_test` (digest golden), `fleet_planning_policies_test`, `policy_narrowing_test`,
  `plan_operations_test` (digest golden, moves to control), `fleet_run_reviews_test` (moves to control).
- `control/contact_planning`: `fleet_automation_test`, `contact_plan_executions_test`,
  `plan_confirmation_test`, `projection_race_test`.
- `cadence_web/console`: `contact_grant_api_test`, `contact_plan_approve_test`,
  `contact_plan_approve_hardening_test`, `contact_plan_old_actor_rows_test`, `contact_plan_submit_test`,
  `contact_plan_author_membership_test`, `planning_policy_api_test`.
- `platform/auth/organization_actions_person_only_test` untouched.

## 9. Approval and grant acts (flags)

Unchanged in behaviour; each is listed so a reviewer can find it in the diff. The first four are
forwarded or moved whole; none has its statement edited.

- `ContactPlanApprovals.reject` and `ApprovedPlans.approve`/`fetch` (A, forwarded): the second person, the
  author refusal, the `FOR UPDATE` requirement lock (the one moved statement, section 3).
- `AutomationGrants.authorize` (C, forwarded), `PlanningGrants.issue`/`revoke`,
  `PlanningGrantDecisions.approve`/`narrow`/`reject`/`resume` (C, forwarded). `GrantSeparation`,
  `GrantSuspension` and `AutomationGrantReview` do not move out of C or change.
- `PlanningPolicy.decide` (C, forwarded): policy approval.
- `PlanOperations` (re-homed): idempotency of the approve action. Digest layout 2 and its golden test are
  the byte-identical item.
- `FleetRunReviews.authorize` and the reviewed start (re-homed whole).
- The two-person rule on grants under `independent` (project memory: a service identity's act counts as its
  issuer's) is in `GrantSeparation`, untouched.

## 10. Risks

1. **Three features with calls both ways between A and B.** Unchecked, but reviewers may dislike it. The
   alternative is a schema violation. Mitigation: the calls are keyed (uptake and requirement reads), about 4 each way.
2. **A at 35 functions.** Over the trigger. See question 2.
3. **`FleetPlanningStarts` moves a transaction that writes B's tables.** It does so through B's functions in
   one `Repo.transaction`, as `PlanApproval` already does across `ContactPlanApprovals` and
   `Control.Contacts`. `fleet_planning_starts_test` and the scale test are the guard.
4. **`fleet_planning_runs` has a second writer today (`RepairLinks`).** Both move; no second writer is
   left.
5. **Basis semantics.** `requirements_current?` and `exact_requirements` are two implementations of one
   rule today; the basis has one statement and control compares. Tests for both paths must pass before the
   old paths are deleted.
6. **Rebase noise.** About 125 modules and 34 test files in the two folders move, plus their rows; the manifests replay.
7. **Dependence:** S2 (Comms top, `StationRefs` to Reads) and Z1a (inverted list) must be merged first:
   `StationConflicts` and `SkippedPasses` call `Comms.StationRefs`, and a management module must not call
   Reads, so they call S2's `station_ref_index/2`.

## 11. Decisions to log (DEC-Z1S5-n, on approval)

1. `Management.ContactPlanning` is three features (A, B, C); supersedes the "no sub-feature split" line of
   DEC-C3-1 (the plan and run stores no longer join: runs leave).
2. Run lifecycle, start, optimizer, repair links, run lock and reviews are control's; results stay in A
   because plans read them.
3. `PlanResubmission`, `PlanOperations`, `PlanSubmissions` are control's (reverses DEC-C5-2 for one module).
4. `PlanningBasis` and its query are Contracts; control reads authored inputs only through it.
5. Pure helpers (`RequirementEvaluator`, `ContactGaps`, `ExpiredPasses`, the policy
   structs and decoders, the two form schemas) are Contracts.

## 12. Questions for the orchestrator

1. **Approve the three-feature split** (A, B, C, names as above) instead of the one-feature hypothesis? The
   one-feature design has about 75 forwards; I do not see a way under 30 without a split.
2. **A is 35.** Accept, or carve the 11-function results port as `Management.PlanningResults`? The carve
   puts three joins in `ContactPlans.create` across a feature boundary, which I recommend against.
3. **Reverse DEC-C5-2 for `PlanResubmission`** (and move `PlanOperations`, `PlanSubmissions` with it)?
4. **Size.** S5 is XL as a single node. OK to split into S5a, S5b, S5c, with S7 and S8's dependency staying
   on S5c?
5. **Naming:** `ContactRequirements` and `PlanningPolicies` for B and C acceptable?
6. **Reads moves:** OK to keep the rule "a function moves to Reads only if nothing outside Reads calls it,
   same-layer callers counted"? It is stricter than the Z1 text ("a function only Reads calls") and sends 12
   of the 30 Reads edges to top functions.
