# F6d Break the api-barrel import cycles
Status: DONE
## What changed
- New `frontend/tools/import-cycles.ts` (Tarjan over the runtime import graph of `apps/console/src`; type-only imports are not edges; no new dependency, madge is not installed). `node tools/import-cycles.ts [--all]` lists cycles. `tools/import-cycles.test.mjs` fails `test:tools` on any cycle through an `api.ts` or `api/` file.
- Cycles through api entries found (3 groups, 17 files) and broken:
  - scheduling (5 files: `api/day-strip`, `api/names`, `api/index`, `day-strip`, `names`): `day-strip.ts` imports `planStates` from `./api/plans.ts`; `namesPage`/`nameRow`/`NameRow` moved into `api/names.ts`, and `names.ts` imports `fetchNames` from `./api/names.ts`.
  - contacts (9 files: `api/findings`, `hand-started`, `release`, `single-bookings`, `api/index` and their non-api readers): `handStarted`, `release`, `singleBookings` import from `./api/passes.ts`. For findings, the kinds, finding reader, page constants, `tooManyPages`, `Findings`/`Finding`/`FindingKind` moved into `api/findings.ts`; `findings.ts`, `findingRows.ts`, `FindingsPanel.vue` and two tests import them from there.
  - planning (3 files): `requirements.ts` imports `templateStates` from `./api/summary.ts`.
- ARCHITECTURE.md "Data": api code never imports its own feature's barrel; the rule and how to run the check.
- After the fix: 0 cycle groups through api entries.
## Verified not dead (kept)
n/a
## Gate
`cleanup/gate frontend`: GREEN (lint, fmt, typecheck, test:structure, lint:structure, test:tools, console tests 398 files).
## Targeted tests
Contacts, scheduling and planning tests run in the console suite in the gate.
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
None.
## Follow-ups / notes for downstream nodes
- One cycle remains that passes through no api entry: `features/now/{relayRefusal,resolved,scidMismatch}.ts`. Not in scope; `node tools/import-cycles.ts --all` shows it.
