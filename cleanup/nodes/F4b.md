# F4b Identity labels, once
Status: DONE
## What changed
- Kit `packages/apogee-ui/src/lib/identity.ts` (+ test): `UNKNOWN_SPACECRAFT`, `craftName`, `scidLabel`, `craftLabel(sc, "row" | "sentence")`, `planeCode`, `planeWord`, `planeSlotLabel`; exported through `@/ui` (DEC-F4b-1).
- About 70 console files converted by `cleanup/scripts/F4b/convert.mjs` (the `.name ?? "Unknown spacecraft"` pattern, 25 files) and `convert2.py` (hand-listed label sites).
- Removed wrappers: scheduling `craftLabel` (+ its test), activations and catalog `craftName`, profiles `overrideCraft`; protocol `craftName` became `anomalyCraft`.
- `git diff --shortstat cleanup/integration...HEAD`: see the orchestrator report.
## Behaviour changes (rule 5)
- Missing name with an id fallback now reads "Unknown spacecraft": scheduling BookingIssues, replan ChangesPanel (they showed the raw id).
- SCID-only: alarms filters unchanged in output; protocol anomalies "SCID 9" became "Unknown spacecraft (SCID 9)"; telemetry PointsPanel fallback `SCID n` became "Unknown spacecraft · SCID n" and a named craft there is unchanged.
- Nameless craft with an SCID in the command request approve/compose labels now "Unknown spacecraft (SCID n)" (was "Unknown spacecraft", SCID dropped).
- Fleet table/list plane+slot "P02 · 03" became "P02 · slot 03" (design-language §8).
- `craftName` now trims for all callers (a few compared only for null).
## Verified not dead (kept)
- Prose SCID mentions (now/scidMismatch, now/listener, contacts/scidMismatch, spacecraft/add/batch, commands/groups/checks, alarms `craftInSentence`) are sentences, not identity labels: left. Ordinal/time paddings left. contacts/gantt.ts SCID pad(3) is a compact bar label: left. FleetTable keeps "—" for a craft with no plane (orbit data, not identity).
## Gate
`cleanup/gate frontend`: see below (green at final commit).
## Targeted tests
Console suite 394 files / 2093 tests pass; kit identity.test.ts.
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
DEC-F4b-1.
## Follow-ups
- Not converted (B2 owns them): commands/request/ValueChanges.vue:52 and RequestBrief.vue:96 still hand-write "Unknown spacecraft"; use `craftName(...)`.
- An ast-grep rule against `"Unknown spacecraft"` literals outside the kit would hold the line.
