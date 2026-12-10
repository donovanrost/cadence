# FE1 Console dead code
Status: DONE
## What changed
- Shortstat before this report:  67 files changed, 146 insertions(+), 295 deletions(-)
- Removed the eight `*_LIVE = true` constants (ACTIVATIONS, WITHDRAW, M8, PA2, SINGLE_BOOKINGS, ARTIFACT, CONFIGURATION_WORKSPACE, SPACECRAFT_APPS) and all references, keeping the live branch (including the dead `v-else` file-name span in RevisionsPanel and the configuration route's `beforeEnter`).
- Deleted `dashboards/chart/chart-uplot.ts`.
- Fleet fixtures renamed to `fleet/fixtures.test-support.ts`, no longer exported from `fleet/index.ts`; test importers repointed (`cleanup/scripts/FE1/fleet-fixtures.py`).
- Deleted routes `ops.dashboard.edit`, `org.people.invite`, `org.people.services` (records, route-names lists, route maps) and their two a11y sweep URLs. Also removed the now-dead `?invite=1` focus code in `InvitePanel.vue`.
- `contactEnd.ts`: removed the bare-reason-as-code fallback; `reason_code` is now a required nullable field in the decoder (the backend `PassContactFields.ended` always sends it). Test fixtures updated.
- Pruned 95 barrel export names from 14 `features/*/index.ts` that no file outside the feature uses (`cleanup/scripts/FE1/prune-barrels.py`; prints each name).
## Verified not dead (kept)
- `contactEnd.ts` "cancel without an action record" (`at === null`) line: the backend still emits that shape (`pass_contact_fields.ex` `ended/2` second clause, `canceled_at` may be nil).
- Barrel names used by a feature's own tests through `./index.ts` (typecheck caught `Settings`; test now imports from `./api.ts`).
## Gate
`cleanup/gate frontend` on the committed tree: all 7 steps exit 0 (lint, fmt, typecheck, structure, tools, console tests).
## Targeted tests
Whole console suite ran in the gate (touched project): green.
## Out-of-scope edits
- e2e/a11y/sweep.a11y.ts: two URLs for deleted redirects removed. Not run (browser suite is CI's).
## Bugs logged
None.
## Decisions logged
None.
## Follow-ups / notes for downstream nodes
- Backend: `PassContactFields.ended/2`'s no-action-record clause says "legacy only"; check whether a canceled fact can still lack an ending, and if not, delete it and the console's `at === null` / null-cause words.
- Docs still mention the removed redirect URLs (docs/apogee/ux/*, plans); K1.
