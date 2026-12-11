# F6b Endpoint placement, batch B
Status: DONE
## What changed
- Moved every endpoint call in contacts (10 files), scheduling (8), planning (6) and replan (1) into the feature's api entry; resolutions had 0 offenders. The 25 entries are gone from the `request-outside-api` `ignores` and from `migration-baselines.json` (65 -> 40 left for F6c).
- Shape (DEC-F6b-1): `contacts/api/`, `planning/api/`, `scheduling/api/` (one file per resource, re-export-only `index.ts`); `replan/api.ts`. Old `scheduling/*-api.ts`, `contacts/api.ts`, `contacts/passes-api.ts` and `planning/api.ts` were `git mv`ed into the folders; importers now use the api entry.
- Functions moved whole (same path, method, body, reader, outcome mapping). Readers, types and outcome-word helpers stay in the sibling files, which no longer call `request`.
- Also moved because they reach the server through a helper: `resumeGrant`, `narrowGrant` (with `decide`).
- Script: `cleanup/scripts/F6b/move_endpoints.py` (run once on the F6a base; has a short FIXUPS list).
- Tests: three `vi.mock` / dynamic-import paths retargeted (`review.test.ts`, `day-strip-cell.test.ts`, `coverage.test.ts`, `errors.test.ts`).
## Verified not dead (kept)
n/a
## Gate
`cleanup/gate frontend`: GREEN (lint, fmt, typecheck, test:structure, lint:structure, test:tools, console tests 397 files / 2103 tests).
## Targeted tests
Covered by the console suite in the gate.
## Out-of-scope edits
None (cross-feature test imports of `@/features/contacts/api/index.ts` are the old deep paths, retargeted).
## Bugs logged
None.
## Decisions logged
DEC-F6b-1.
## Follow-ups / notes for downstream nodes
- `scheduling/api/plan-detail.ts` is 310 lines and `contacts/api/passes.ts` 374: split by resource before they grow. `contacts/api/passes.ts` also holds stations and queued-command reads.
- Other features' tests still import `@/features/contacts/api/index.ts` and `contacts/readiness.ts` directly (pre-existing deep imports).
