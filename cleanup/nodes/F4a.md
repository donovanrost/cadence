# F4a Severity and JSON-value words, once
Status: DONE
## What changed
- Kit `status.ts`: `Severity`, `SEVERITY_STATE` (tone), `SEVERITY_WORD` (word), `SEVERITY_FILL` (strip fill); exported via `@/ui`. Test in `severity.test.ts`.
- Converted: now/actionQueue, telemetry/api, palette/mobile, investigate/points/api (condition words, markState), investigate/eventLog, timeline/{eventDetail,EventLog,DensityStrip,model,index}, alarms/{filters,AlarmFilters}, mobile/MobileAlarmPanel. Removed `timeline severityState` (and its test, covered by the kit test).
- `api/json.ts`: `jsonValue` and `jsonText`, tested. Converted: now/actionQueue `flightValue`, commands/args `display`, commands/groups/resolved `shownValue` (now an alias of `jsonText`, kept because B2/other files import it), needsYou `shown` and providerChange `valueWords` (both use `jsonValue`; their number/boolean/"changed" wording is their own policy).
## Behaviour changes
- `shownValue` (resolved.ts) previously skipped parsing unless the text began with `"`; leading whitespace before a quoted string now unquotes too. Others unchanged. No copy truncates long values.
## Verified not dead (kept)
- `changes/itemLines.ts:shown` takes a parsed value, not JSON text: left. `palette/sources.ts` "Critical" is command significance, not severity. FleetMatrix/ConstellationDots/PlaneRing CELL/FILL use the fleet-state union (adds stale/never_heard): left. readiness severity (blocker): left.
## Gate
`cleanup/gate frontend`: GREEN (all 8 steps exit 0, including console tests).
## Targeted tests
Covered by gate console tests and apogee-ui tests (api/json.test.ts, severity.test.ts, timeline.test.ts).
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
DEC-F4a-1.
## Follow-ups
- `shownValue` alias can go once B2 lands (callers in contacts/recordWords, commands/request/*).
- Fleet-state tone/word/class maps (`fleetOpState`, `fleetStateWord`, CELL, FILL) are a separate vocabulary worth one module.
