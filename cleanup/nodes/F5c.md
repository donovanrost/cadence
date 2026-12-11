# F5c Remaining debounce timers
Status: PARTIAL
## What changed
- Converted to `useDebounce` (delays kept): catalog/useRolloutDryRun (400), dashboards/directory/DirectoryToolbar (300), plus five more true debounces found by grep: dashboards/library/LibraryPicker (150), investigate/AddPointSearch (150), commands/compose/CatalogSearch (120), telemetry/PointsPanel (120), commands/list/CommandFilters (300). DirectoryToolbar and CommandFilters previously did not clear on unmount; now they do.
- Script: `cleanup/scripts/F5c/debounce.py`.
## Verified not converted
- dashboards/editor/EditSection: has no timer (only a comment mentions "debounced"); nothing to do.
- shell/counts: throttle with trailing refetch (delay computed from last run, not reset per input); not a debounce.
- Others: runtime-banner (delay), route-focus (observer timeout / frame wait), useDashboardLive (coalesce), useDashboardView (coalesce), useFreshFlash (animation), SaveSheet (slow-notice timeout), StuckSheet (copied-notice reset), landFocus (frame wait), useActionQueue (timeout), useComposeDraft (autosave: arguably a debounce, left; own flush logic), useFleet (throttle), FleetPosture (flash), live/coalesce (coalesce).
## Gate
`cleanup/gate frontend`: GREEN (398 files, 2103 tests).
## Targeted tests
Covered by the full console run in the gate; no new tests (existing component tests pass; debounce.ts has its fake-timer test).
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
None.
## Follow-ups
- useComposeDraft autosave could move to createDebouncer if its flush path allows.
