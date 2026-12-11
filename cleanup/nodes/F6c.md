# F6c Endpoint placement, batch C
Status: DONE
## What changed
- All 40 F6c offender files no longer call `request*`; their endpoint functions (with the readers and types they need) now live in the feature's api entry. 40 entries removed from the `request-outside-api` `ignores` and `migration-baselines.json` (65 -> 25, the 25 left are F6b's).
- Single `api.ts` (under about 300 lines): account, comms, people, profiles, providers (305), stations, shell (`shell/api.ts`), commands (`commands/api.ts`, with compose saved drafts), `commands/request/api.ts` (history), `dashboards/editor/api.ts` (observables; the editor already had one).
- `api/` folders (files per resource, `index.ts` re-export only):
  - activations: `requests`, `configurationChanges`; the pure words moved out to `decisionWords.ts`.
  - alarms: `alarms`, `episodes`.
  - catalog: `catalog`, `artifact`, `importRun`, `revisionSpacecraft`, `rollout`, `upload`.
  - changes: `changes`, `actions`, `compare`, `kindSchema`, `rebase`, `rollback`.
  - sources: `sources`, `bindings`, `writes`.
  - spacecraft: `spacecraft`, `detail`, `routes`.
  - commands/groups: `preflight`, `submit`, `endpoints`, `list`, `pages`, `release`, `series`, `show`, `targetsEvents`, `encoding`, `briefs` (B2's `fetchGroupBriefs` and `fetchGroupEncodings`, DEC-B2-2 superseded).
- Shell: `useAdminOrgSelect` and `enterAdminMode`/`leaveAdminMode` keep their state and call `selectOrganization`, `postAdminMode`, `deleteAdminMode` in `shell/api.ts`.
- Scripts (replayable, in order): `cleanup/scripts/F6c/move.mjs` with `01`..`09` specs, then `fix-api-index-imports.py`, `fix-type-imports.py`, `prune-imports.mjs`/`fix-unused.mjs` (from tsc output), `prune-baseline.mjs`. A few spots were hand-fixed after the codemod (listed in the commit): shell admin files, people `roles` import, profiles merged destructure, comms `deliveryAuths` order, `vi.mock` paths in 4 tests, `release.ts` importing `./api/release.ts` directly (an import cycle through the barrel broke decoding at load).
- No behaviour change: same path, method, body, reader, `ApiResult` handling.
## Verified not dead (kept)
n/a
## Gate
`cleanup/gate frontend`: GREEN (lint, fmt, typecheck, test:structure, lint:structure, test:tools, console tests 397 files).
## Targeted tests
Covered by the console suite in the gate. Tests that mocked a moved module now mock its new file (`invitation-row-role`, `StagedArchive`, `approve-holds`, `KindEditor.suggestion`).
## Out-of-scope edits
- Import paths in other features' files and tests, rewired by the codemod.
- Imports that were `import { type A }` in touched files became `import type { A }` (the former keeps a side-effect import and closed a cycle).
## Bugs logged
None.
## Decisions logged
None new; DEC-B2-2 placement superseded as DEC-F6a-1 said.
## Follow-ups / notes for downstream nodes
- `providers/api.ts` is 305 lines; make it an `api/` folder when it grows.
- `commands/groups/api/show.ts` 157 and `targetsEvents.ts` 210 are fine; the barrel `groups/api/index.ts` is the only import path for outside code, except `groups/release.ts` which imports `./api/release.ts` to avoid a cycle.
- Codemod over-exports a moved declaration when a same-named identifier appears in the code that stays (e.g. `organization`, `PAGE`); harmless, but `export *` barrels would flag a clash.
- F6b: its files may import moved names; the codemod rewired imports across features already, so rebase over this node should only conflict in the two baseline lists.
