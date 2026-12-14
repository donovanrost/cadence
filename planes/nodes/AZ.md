# AZ Root app, checker trim, docs
Status: DONE
## What changed
- Scale selection (DEC-AZ-1, required by DEC-ORCH-29): `scripts/ci/run_scale_tests.py` finds every app under `apps/` with a test carrying the tag and runs `mix test --only <tag>` in each (`cadence_control`, `cadence_data`, `cadence_reads` today; 10 files). `scale-tests.yml` drops its root-only database step; `docs/ci/plan.md` follows. `scale-scorecard.yml` selects no test (it runs `mix cadence.scale.run` against a live node): unchanged.
- Checker trim (DEC-AZ-2): `:direction` and `:composition_reference` deleted (Mix covers both). Summary line keeps its shape with two fewer counts.
- Contracts purity (DEC-AZ-3, DEC-ORCH-26): new `Architecture.ContractsEnvironment` flags `Application.*`/`System.*` environment reads in `Contracts` modules; the four known reads moved to their top modules (`Accounts.deliver_invitation/3`, `ContactPlanning.confirmation_window_ms/0` + `confirmation_overdue?/2` + `sign_opportunity/2` + `verify_opportunity/2`, `Commanding.fleet_reach_threshold/0`). Callers in Platform, Control, Reads tests and web changed.
- Root app (DEC-AZ-4): tagged `{:layer, :composition}`; `generators` deleted; `semantic_algorithm_implementations` stays `:cadence`; `dashboard_document.schema.json` (linked by a how-to) moved to `apps/cadence_management/priv`; stale `:cadence` Repo put_env in `dev/ingress-benchmark` fixed.
- Docs: ADR-025 (Accepted, stages 1 and 2 complete, "Stage 2 as built"), ADR-021 (layout, apps, config, deps), developer architecture guide, context dependency policy, plane target doc (completion table), configuration reference, archive-backend how-to links, `CLAUDE.md`, `planes/AGENT_GUIDE.md`, and the `config :cadence, :<key>` prose in 8 docs (key tables under `planes/scripts/A?/config_keys.tsv`).
- `git diff --shortstat planes/integration...HEAD`: see the final message.
## Findings fixed
- Four Contracts modules read application config: moved to the owning top modules (above).
## Re-homed files
- `ConfirmationWindow` (Contracts) -> `Management.ContactPlanning` top module; `opportunity_capability_test.exs` moved out of `contracts/` with it. Both are DEC-AZ-3.
## Gate
`planes/gate backend`: GREEN on the final tree (format, compile --force -W, credo --strict, workspace.check, extensions, architecture `0` on every count, dev scripts, test files compile in every project). `planes/gate frontend` not run: this worktree has no `frontend/node_modules`, and no frontend file changed.
## Targeted tests
- `apps/cadence` (root): 137 passed. `cadence_platform` architecture tests 50 passed (new ones for the environment rule). `cadence_management` commanding, contact_planning, plan_updates: 53 passed. `cadence_control` plan_confirmation, single_bookings_overlap, command_request_group, provider_reservations: 22. `cadence_platform` invitation/notification: 11. `cadence_reads` provider_scheduling, organization_invitations, contact_plan_executions: 40. `cadence_web` single_bookings, command_group_api: 20.
- Scale selection: `run_scale_tests.py --validate` lists control, data, reads; each of the 10 tagged files lists its tests under `mix test <file> --include scale --dry-run --trace` in its app. The scale tests were not run. (`mix test --only scale --dry-run` reports "0 tests" in every app because a dry run excludes everything, so it cannot list by tag.)
## Out-of-scope edits
- Callers of the four moved reads in Control (`contacts`, `booking_resolutions`, `schedule_commands`, `plan_confirmation`, `command_groups/validation`), web (`command_group_controller`) and three tests. Doc path fixes in `add-an-archive-backend.md` and `configuration-reference.md`.
## Bugs logged
None.
## Decisions logged
DEC-AZ-1 to DEC-AZ-4.
## Follow-ups / notes for downstream nodes
- MS3 must run the scale selection once on the hosted workflow (`gh workflow run scale-tests.yml ... -f 'filter=--only scale'`) to prove the multi-app run end to end; it was only validated and listed locally.
- `PlanConfirmation` (Control) reads `:provider_confirmation_window_ms` through Management's top module now; the key stays `:cadence_management`.
- Still true after AZ: same-layer cross-feature internals are not a rule (S0 8.4). `docs/apogee` prose has other old `apps/cadence/lib` paths that no node rewrote.
- X1 removes `planes/`; `planes/AGENT_GUIDE.md` was updated only for the checker rules.
