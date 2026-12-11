# F5a ApLoadMore
Status: DONE
## What changed
- Kit: `ApLoadMore.vue` + `ap-load-more.test.ts` (6 tests: count, label, busy, last page keeps focus, always-mounted alert, no count). Exported from apogee-ui.
- Console: `api/PagedMore.vue` binds it to a `usePagedQuery` (exported through `@/ui`). DEC-F5a-1.
- Converted 21 footers: the three named (AlarmsMore, OrbitPagedFooter deleted; RequirementsPager left, see below) and 18 inline ones.
- `admin/AuditScreen.vue` (new `admin/usePlatformAudit.ts` + test; unreadable rows get cursor-unique ids, they repeated per page before) and `dashboards/settings/ActivityTab.vue` now use `usePagedQuery`; request shapes unchanged.
- `cleanup/scripts/F5a/convert.py` (footer replay), `unused-imports.py`. The AuditScreen/ActivityTab rewrites and test edits were by hand.
- `git diff --shortstat cleanup/integration...HEAD`:  41 files changed, 860 insertions(+), 577 deletions(-)
## Verified not dead (kept)
- `planning/RequirementsPager.vue`: a numbered Newer/Older pager, not a load-more footer. Left.
## Gate
`cleanup/gate frontend`: GREEN (8 steps, console 397 files / 2103 tests).
## Targeted tests
Kit ap-load-more; console activations, review, audit, dashboards/settings, admin.
## Out-of-scope edits
None. (Merged cleanup/integration at aec97b5a9 for the formatting fix.)
## Bugs logged
None.
## Decisions logged
DEC-F5a-1.
## Follow-ups
- Test expectation changes (wording unified): ChangesPanel "Showing 100 of 250" -> "100 of 250 shown"; LostPanel "Showing 50 of 1,204" -> "50 of 1,204 passes shown", failure now "Couldn't load more passes.", last page keeps a disabled button instead of removing it; AuditResults failure "Couldn't load more events."; activity-older test button "Load older", failure "Couldn't load more events: offline" (its fake error kind "network" was not a real kind).
