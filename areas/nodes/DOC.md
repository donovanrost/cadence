# DOC Docs
Status: DONE (gate result at the foot)

## What changed
- `CLAUDE.md`: the architecture quick reference is rewritten for areas (areas table, direction matrix with the two amendments, roles, per-area schema/baseline/test DB/config, where things go incl. the fleet directory and registered contributions); the test bullet names `mix test.<area>`, `test.root`, `test.planes`. Everything else is intact.
- `docs/architecture/context-dependency-policy.md` rewritten for areas (namespace table, area map and roles, matrix, sealing, schemas and the directory views, config inversion, enforcement list). `docs/developer-architecture-guide.md`: section 1 intro and rules, direction note, 1.2 "Where a new thing goes", provider wording and section 9 "Where Code Lives" rewritten. `docs/architecture/management-control-data-plane-target.md` carries a "superseded by ADR-026" banner. `docs/multi-node-runtime-plan.md` banner updated.
- ADR-026: status Accepted (built 2026-12-17) and an "As built" section. ADR-025: "Accepted; amended by ADR-026". `docs/decisions/_index.md` moves ADR-026 to Accepted.
- Twelve `apps/cadence_<area>/README.md` (the 11 areas and Platform), generated from the area map, `mix.exs` deps, the baselines and the resolved prod config (what is registered where), then tidied.
- `docs/TEAM.md`: an empty "Area owners" table (before "Headcount"); nothing else changed.
- `docs/ci/plan.md`: `test-core` row describes the per-area steps.
- Scrub: about 100 lib and test moduledoc/comment lines that cited `Cadence.(Management|Control|Data|Reads).*` names now cite the area modules; config comments (`config.exs`, `layer.exs`, `test.exs`), two `mix.exs` comments, and live `docs/apogee`, `docs/authz*`, design docs were mapped with the X0 target table (names only).

## Remaining old-name matches, and why they stay
- `Cadence.Control.Activations.ExecutionLock` (`fleet/.../execution_lock.ex`) and `Cadence.Control.Contacts` (`workspace/.../runtime_invalidation.ex`): the two deliberate identities (advisory lock key, fact-producer label).
- `scripts/refactor/*` (move tool, its tests, MOVES.md) and `layer_test.exs`: synthetic old-layer names that the tool and the checker's unit tests exercise.
- `docs/architecture/management-control-data-plane-target.md`, `docs/decisions/*`, `docs/architecture/plane-split-decisions.md`, `areas/`: historical, left on purpose (the target doc has a banner).
- A few docs name modules with no single new home or that were deleted, and keep the old name (`Control.Contacts.*` splits into four features, `Control.Scheduling`, `Reads.StationRefs`, `Reads.LimitAlarmConditions`, `Reads.CommandReview`, `Management.PassReviewSettingsSection`, `Control.PlanApproval`, `Control.MissionRuntime(mission)`): `docs/apogee/{api,domain,plans,qa,ux}`, `docs/authz*.md`, `docs/dashboards-visualization-engine-design.md`, `docs/multi-node-runtime-plan.md`. They are point-in-time audits and design notes.
- Prose that says "Control's boundary", "Control-plane", "data plane" in module docs (several hundred lines) describes the role, which ADR-026 keeps; not rewritten.

## Gate
See below.

## Bugs logged
None.

## Decisions logged
None.

## Follow-ups / notes
- `docs/architecture/area-split-decisions.md` is cited as a plain path in the guide; X2 creates it.
- The "As built" claim of 482 sibling file edges in 200 pairs is AZ's end-of-node number.
- The role prose in module docs ("Control's ...", "Management-plane ...") could be reworded to `orchestration`/`authoring` in a later pass.
