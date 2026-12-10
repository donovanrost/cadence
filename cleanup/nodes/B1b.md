# B1b Chart live leftovers
Status: DONE
## What changed
- Deleted `ChartLive.recordLiveActivity`, the heartbeat/arrival timers and `reset`, `publishDashboardLiveState` and the `#ops-dashboard-show-page` reads; `ChartModel.appendSeriesPayload`, `seriesPayloadPointCount`, `seriesPayloadLatestTimestampMs` and the then-unused `mergeEnvelope`.
- SYNC-forever defect fixed: the edge is `following` (LIVE) or `stale` (STALE). New `stale` chart prop, set by `TimeSeriesWidget` from `useConnection()`; CSS for the dead states replaced by one stale rule. See DEC-B1b-1.
- `chart-model.test.ts` window-trimming test no longer appends (the point is in the backfill).
- Shortstat: see final message (`git diff --shortstat cleanup/integration...HEAD`).
## Verified not dead (kept)
- `ChartModel.advanceLiveWindow`, `liveMode`: used by the model and empty-live frame.
## Gate
`cleanup/gate frontend`: all steps exit 0.
## Targeted tests
`chart/chart-live.test.ts` (new: LIVE, STALE, hidden; failed with SYNC before the fix), `chart/chart-model.test.ts`, `widgets/chart-range.test.ts`; whole console suite in the gate.
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
DEC-B1b-1.
## Follow-ups / notes for downstream nodes
- Live ranges with data draw no edge at all, so nothing marks them stale on a lost socket at chart level; check the screen shows it (DashboardScreen already reads `useConnection()`).
