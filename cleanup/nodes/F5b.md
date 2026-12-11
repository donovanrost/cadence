# F5b CSV export, debounce, menu, binding tables
Status: DONE
## What changed
- CSV: `api/csv.ts` (`csvCell`, `csvText`, `downloadCsv`, `useCsvExport`) + test. Audit, review, dashboards inspect and investigate telemetry use it; `useAuditExport`/`useReviewExport` are thin wrappers (same filenames, columns, notes). Review's failure now reads from `exporter.note`. DEC-F5b-1 (formula-injection guard added; none of the copies had one).
- Debounce: `src/debounce.ts` (`useDebounce`, `createDebouncer`) + fake-timer test. Replaced the timers in palette/use{Alarm,Source,Point}Search, spacecraft/useSpacecraftDirectory, commands/compose/usePreflight and dashboards/editor/board-grid.
- Menu: kit `ApActionMenu` (+ test moved from `more-menu.test.ts`); dashboards MoreMenu deleted, five screens converted (`cleanup/scripts/F5b/more-menu.py`).
- `sources/BindingsTable.vue` replaces MissionBindingsTable; SourceBindings and MissionBindings use it (B4's menu, `data-binding-actions` focus hook and both permission rules kept).
- Shortstat: see `git diff --shortstat cleanup/integration...HEAD`.
## Verified not dead (kept)
- Other menus stay on ApMenuButton (DEC-F5b-2).
## Gate
`cleanup/gate frontend`: GREEN.
## Targeted tests
api/csv, debounce, audit, review, investigate, dashboards, palette, spacecraft, commands, sources, kit ap-action-menu.
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
DEC-F5b-1, DEC-F5b-2.
## Follow-ups
- Other debounce timers not in the brief: catalog/useRolloutDryRun, dashboards/directory/DirectoryToolbar, dashboards/editor/EditSection, shell/counts.
