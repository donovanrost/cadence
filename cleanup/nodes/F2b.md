# F2b Time-format codemod, batch B (+ three follow-ups)
Status: DONE
## What changed
- 25 files in alarms, commands, investigate, telemetry, timeline, dashboards converted to the F1 formatters (`formatWhen`, `formatShort`, `formatHourMinute`, `formatAbsolute`, `isSameUtcDay`, `formatIsoDay`, `formatMonthDay`, `formatSpan`, `formatClock`, `formatClockMillis`). Local helpers `hhmm`, `shortAt`, `shortWhen`, `shortTime`, `at`/`t` and `formatUtc` + its `Intl.DateTimeFormat` deleted; callers (`expiry.ts`, `UplinkTab.vue`, `HistoryTab.vue`, `OccurrencesTable.vue`) call the kit directly.
- Template blind spot: `investigate/telemetry/ValuesPanel.vue` converted.
- fleet and mobile had no hits.
- `shownValue` alias removed from `commands/groups/resolved.ts`; importers (`contacts/recordWords.ts`, `commands/request/{ownValues,historyWords}.ts`) use `jsonText` from `@/api`.
- `ValueChanges.vue`, `RequestBrief.vue` use `craftName`.
- `"migration"` removed from `dashboards/editor/contracts.ts` and the `VersionRows.vue` word map.
- 26 entries removed from the rule's `ignores` and `migration-baselines.json` (only batch B lines).
- Script: `cleanup/scripts/F2b/codemod.py` (string-exact replacements for the regular sites). Hand-edited: `dashboards/model/time-range.ts`, `contacts/recordWords.ts`, `commands/request/{ownValues,historyWords,ValueChanges,RequestBrief}`, `commands/groups/resolved.ts`, `dashboards/editor/contracts.ts`, `dashboards/versions/VersionRows.vue`, `commands/compose/useComposeDraft.ts` (unused import), baseline lists.
- Shortstat: see final message.
## Verified not dead (kept)
- Chart axis `HH:MM` tick arithmetic in `chart-plot.ts` untouched (DEC-F1-3).
## Gate
`lint:structure` passes with batch B removed; `vp lint`, `vp fmt --check`, `pnpm typecheck` exit 0; `cleanup/gate frontend`: GREEN (7 steps, 397 console test files, 2106 tests).
## Targeted tests
alarms, commands, investigate, telemetry, timeline, dashboards, fleet, mobile, contacts/recordWords: 98 files, 569 tests passed, none edited.
## Out-of-scope edits
`contacts/recordWords.ts` (alias removal, permitted).
## Bugs logged
None.
## Decisions logged
DEC-F2b-1.
## Follow-ups / notes for downstream nodes
- No test covers the three changed outputs in DEC-F2b-1; none needed updating.
