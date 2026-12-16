# S5b Audit and event-log projections
Status: PARTIAL (audit on a Workspace table: done; area-published audit facts and two timeline conversions: deferred, see DEC-S5b-1/2)

## What changed
- `Reads.OrganizationAudit` is now one statement over `reads.organization_audit_entries` (migration `20261217000801`, plus `organization_audit_builds`). `OrganizationAudit.Sources` is the old 14-source merge, moved unchanged (same order); `OrganizationAudit.Projection` builds an organization's entries from it in one transaction (each event keeps its merge position as `ordinal`) and pages in SQL (window, actor, kinds, mission, order, offset/limit+1).
- Backfill: an organization with no build row is built by its first read, so the migration has no data step. Freshness: entries older than `:organization_audit_ttl_ms` (5000; 0 in `cadence_reads` test config) are rebuilt by the next read.
- Events carrying extra fields (platform `organization`, approval-setting `change`) are stored as a term in `extra`, so pages are the same.
- Mission names are read live (one Platform read, only when the page has mission events); actors are named per page as before.
- `EventLog.Context` and `MissionTimeline` read spacecraft names and endpoint to spacecraft through `Management.FleetDirectory` (S6) instead of `Management.Spacecraft` / `SourceEndpoints`.
- Merged `areas/integration` (S6) into this branch to use `FleetDirectory`.
- `git diff --shortstat areas/integration...HEAD`: 11 files changed, 741 insertions(+), 310 deletions(-) (before this report).

## Area findings
After: 112 cross-area edges, 1 role edge, 1 cycle, 0 unmapped (checker output in the gate). Not measured at the merged base; the edge set of the audit feature is unchanged (the sources moved inside the same feature), and the `EventLog`/`MissionTimeline` edges to `Management.Spacecraft` and `SourceEndpoints` are replaced by the sanctioned directory.

## Behaviour
- Pinned: while the merge still existed, `list` and the merge were compared (a) in shadow mode (every call computed both and raised on any difference) across 91 cadence_web tests that touch the audit (account, admin, audit, command groups, dashboards, data sources, model revisions, providers, reservations, people, planning policy, settings approval): zero mismatches; (b) by a test over a seeded organization for 9 filters x 3 offsets x 3 limits: equal. That shadow run found the `extra` fields; fixed. Then the merge was deleted and the test turned into explicit expectations (order and ties, filters, mission filter, paging, backfill, bound).
- Queries for the audit screen (empty org, 2 missions): before 55, after 3 (build check, page, member names); a populated page adds the mission-name read and the service-name read. The 55 grows with missions and with data in the sources.
- Deliberate differences: sources run unbounded by `from`/`to` at build time (the old merge bounded commands and alarms by the request's window), so per-source caps (200/500) apply to the newest rows, not the window; sentences that bake in names (spacecraft in command lines, missions in approval-setting lines) reflect the last build (at most the bound old).

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN at d7b13088b (every step exit 0). Frontend untouched; the API shape is unchanged.

## Targeted tests
cadence_reads: organization_audit (names, projection, 3 source tests), event_log_context_names, event_density, mission_timeline(+paging), mission_events(+runtime), config_revision_events, off_plan_booking_events, alarm_events, event_sentences, scid_mismatch*, fact_consumer_isolation: all pass (19 + 41 + 41 + 1). cadence_web: the 13 audit files (91) and event_api_test (11).

## Out-of-scope edits
`organization_audit_names_test.exs`: the test that only `Reads.OrganizationAudit` calls `Accounts.ever_member_names/2` now lists the sources file too (the call moved with the access source).

## Bugs logged
None.

## Decisions logged
DEC-S5b-1, DEC-S5b-2.

## Follow-ups / notes for downstream nodes
- Publications: each area's writers publish an `AuditChanged`-style fact, a `FactConsumers` consumer refreshes the organization, and the TTL goes. About 60 write sites across accounts, settings, configuration, commanding, alarms, contact planning/actions, planning policies, models, data sources, dashboards, provider accounts and platform audit. Not done here: too many sites for identical results in one node, and several tests insert rows directly.
- Timeline: `ConfigRevisionEvents` (fleet) and `OffPlanBookingEvents` (contacts) are still merged in at request time; the plane filter reads `Management.Spacecraft` metadata (not in the directory view); `contact_scid_mismatch` titles read `GroundStations.station_ref_index`. `EventDensity` reads only the `reads` schema.
- Test databases made before the S6 merge need `mix db.setup.test` after dropping them (new views and my migration).
