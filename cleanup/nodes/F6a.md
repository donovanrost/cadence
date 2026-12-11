# F6a Endpoint placement
Status: DONE
## What changed
- `git diff --shortstat cleanup/integration...HEAD`: 19 files changed, 292 insertions(+), 124 deletions(-) (before this report).
- Design (DEC-F6a-1, `frontend/apps/console/ARCHITECTURE.md` "Data"):
  - endpoint calls only in a feature's `api.ts` or `api/` folder, or `src/api`; shell code in `shell/api.ts`;
  - one function per endpoint; at about 300 lines make `api/` with `api/<resource>.ts` and a re-export-only `api/index.ts`;
  - readers in `api.ts` or a sibling reader file that never calls `request`;
  - a feature's `index.ts` re-exports endpoint functions from the api entry.
- Guard: ast-grep rule `request-outside-api` (`ast-grep/rules`, test in `ast-grep/tests`), a 65-file shrink-only baseline in its `ignores` and in `migration-baselines.json`; added to the ratchet list in `tools/structural-rules.test.mjs`.
- Pilot now/*: `now/api.ts` gained `fetchActionQueue`, `fetchSettlement`, `retryJob`, `retrySettlement`, `executeContactPlan`; `actionQueueReader.ts`, `jobs.ts`, `useSettlement.ts`, `useQueueCommand.ts` no longer call `request`; importers updated.
- Pilot people: removed the `/organizations/:id/people` copy and `Person` from `alarms/episodes.ts` and the alarms barrel; `EpisodePersonForm.vue`, `commands/groups/usePeopleNames.ts`, `commands/compose/SummaryPanel.vue` import `fetchPeople` from the people barrel.
## Verified not dead (kept)
n/a
## Gate
`cleanup/gate frontend`: GREEN at e8859ae44 (lint, fmt, typecheck, test:structure, lint:structure, test:tools, console tests 397 files / 2105 tests).
## Targeted tests
Covered by the console suite in the gate (`now/settlement.test.ts` retargeted to `./api.ts`).
## Out-of-scope edits
`alarms/index.ts` and the three `fetchPeople` callers above, only to follow the dedupe.
## Bugs logged
None.
## Decisions logged
DEC-F6a-1.
## Follow-ups / notes for downstream nodes
- Offenders left: 65 files.
  - F6b: 25 (contacts 10, scheduling 8, planning 6, replan 1, resolutions 0).
  - F6c: 40 (commands 9, catalog 5, changes 5, people 3, account 2, providers 2, sources 2, spacecraft 2, stations 2, activations 1, alarms 1 (`episodes.ts`), comms 1, dashboards 1, profiles 1, shell 3: `admin-mode.ts`, `admin-org.ts`, `counts.ts`).
- Size watch: `commands/groups/api.ts` is at the 400-line cap, so F6c makes `commands/groups` an `api/` folder (supersedes DEC-B2-2's placement). `contacts/api.ts` is 374 lines and `activations/api.ts` is 391: both need the `api/` folder when they absorb more. Existing `*-api.ts` files (`plans-api.ts`, `passes-api.ts`, ...) fold into the feature's api entry.
- Each move: delete the file from the rule's `ignores` and from `migration-baselines.json`.
- The `api/` folder shape has no user yet; the guard allows it.
