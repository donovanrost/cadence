# S5b Audit and event-log projections
Status: DONE (fact-driven refresh and the timeline reads listed below are follow-ups, logged in DEC-S5b-1/2)

## What changed
- `Reads.OrganizationAudit` is one statement over `reads.organization_audit_entries` (migration `20261217000801`; plus `organization_audit_builds`, the per-organization watermark). Page filters, order and paging are SQL.
- **Complete.** The table holds every entry of every source; the per-source caps are gone from what the projection reads: settings history (was 10 per section) `limit: :all`, alarm actions (was min(limit, 1,000)) `:all`, command audit records (200 per query) uncapped, account events 500, provider audit 500, platform events 200, dashboard lifecycle 200, contact actions (last 200), plans (100), data-source events (page 1 only) and revisions (200) all unbounded (revisions and data events are paged).
- **Incremental.** The first read of an organization builds everything. Later refreshes (TTL-bounded by `:organization_audit_ttl_ms`, 5 s) ask each source for entries since the watermark less `:organization_audit_overlap_ms` (60 s) and upsert by a stable key (source, mission, event id, nth of that id), so an entry read twice is one row. Events at one instant keep the old merge order through `mission_pos`, `source_pos`, `seq`.
- **Registered sources.** 15 modules implement `Reads.OrganizationAudit.Contracts.Source` (`entries_since(organization_id, {:mission, id} | :organization, since)`), listed in `config :cadence_reads, :organization_audit_sources` (`config/layer.exs`, merge order). `OrganizationAudit.Sources` runs them; `OrganizationAudit.Event` is the shared event shape. Seven are new modules cut out of the old assembly (Revision, Alarm, Plan, DataSource, DashboardConfig, Access, Platform); eight were existing modules, now behaviours.
- Owner-API changes the lifted caps needed: `Platform.ScopedSettings.history/4` (`limit: :all`, `since:`), `Data.Alarms.list_actions/4` (`limit: :all`), `Reads.CommandGroups.AuditRecords` (no cap).
- `EventLog.Context` and `MissionTimeline` read spacecraft names and endpoint to spacecraft through `Management.FleetDirectory`; areas/integration (S6) merged into the branch for it.
- `git diff --shortstat areas/integration...HEAD`: see the final message.

### Source to owning area
| Source (`kind`) | Reads | Owning area |
| --- | --- | --- |
| RevisionEvents (config) | `Management.Configuration` ledger | Fleet |
| SettingsEvents (config) | `Platform.ScopedSettings` | Platform (sections: Fleet, Contacts, Platform) |
| CommandEvents (commanding) | `Reads.CommandGroups.AuditRecords`, command groups, requests, approvals | Commanding |
| AlarmEvents (alarms) | `Data.Alarms` | Telemetry |
| PlanEvents (contacts) | `Management.ContactPlanning` | Contact planning |
| PolicyEvents (contacts) | `Management.PlanningPolicies` (reads its version rows) | Contact planning |
| ContactEvents (contacts) | `Control.Contacts` actions | Contacts |
| ModelEvents (config) | `Management.MissionModels`, `Catalog` | Models |
| DataSourceEvents (data) | `Reads.DataSources.Inventory` | Data connections |
| DashboardEvents, DashboardConfigEvents (config) | `Management.Dashboards` | Workspace |
| AccessEvents (access) | `Platform.Accounts` | Platform |
| ProviderAccountEvents (provider_accounts) | `Management.ProviderAudit`, `ProviderAccounts` | Ground network |
| AccountEvents (account) | `Platform.Accounts` | Platform |
| PlatformEvents (platform) | `Platform.PlatformAudit` | Platform |

They stay in `Reads.OrganizationAudit` (one mapped feature, Workspace) for now; each extraction node moves its source into its area's feature and the config line follows it. No area-map change.

## Area findings
After: 112 cross-area edges, 1 role edge, 1 cycle, 0 unmapped (gate). The base at the merged tip was not measured. The sources are inside the one `Reads.OrganizationAudit` feature, so its edges are the ones the old merge had; the moves above remove them. `EventLog`/`MissionTimeline` identity edges moved to the sanctioned directory.

## Behaviour
- **Identity (shadow).** With a request-time merge of the same sources reinstated temporarily, every call compared projection and merge and raised on any difference: zero mismatches across 102 cadence_web tests (the 13 audit files and `event_api_test`) and the audit tests in cadence_reads; the only difference was the test that makes the table stale on purpose. The first shadow run (before the sources became modules) also found events with extra fields (platform `organization`, approval-setting `change`); fixed by the `extra` column. The shadow code is removed again.
- **Completeness tests** (new, `organization_audit_projection_test`): 521 account events (cap 500) and an old window gets exactly the 20 old ones, and the full list pages to the end; 14 settings revisions of one section (cap 10) and an old window gets all 12.
- **Incremental tests:** a new entry arrives once, a second refresh adds no row, an entry older than the watermark waits for `rebuild/1`; `Sources.collect/2` since a future time is empty.
- Explicit expectations: ties order, filters (kinds, actor, window, mission), paging, backfill by first read, TTL bound, source registry order.
- Queries for the audit screen (empty org, 2 missions): before 55, after 3 (build check, page, member names).
- Deliberate differences: sentences that bake in names (command spacecraft, approval-setting missions) are those of the build that wrote them (the 60 s overlap re-words recent ones); a deleted source row, or later cancels of a group, appear only after a full `rebuild/1` (DEC-S5b-1). The sources whose area API has no "since" are read in full on every refresh and filtered by the runner; that cost goes away as each source moves into its area.

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN (final run: see the last commit's message in the final report).

## Targeted tests
cadence_reads: organization_audit (3 source tests, names, projection 10), event_log_context_names, event_density, mission_timeline(+paging), fact_consumer_isolation (47). cadence_web: 13 audit files and event_api_test (102). cadence_platform tests naming `history(` (339), cadence_data tests naming `list_actions` (785).

## Out-of-scope edits
`ScopedSettings.history/4`, `Alarms.list_actions` (`:all`) and `AuditRecords` (cap removed), needed to lift the caps. `organization_audit_names_test` (the only-caller test now names `access_events.ex`) and `command_events_test` (calls `entries_since/3`). Test config: `organization_audit_overlap_ms` is ten years so tests that insert old rows still read them; the incremental tests set it back to 1 s.

## Bugs logged
None.

## Decisions logged
DEC-S5b-1, DEC-S5b-2.

## Follow-ups / notes for downstream nodes
- **Fact-driven refresh** (replaces the TTL): each area's writers publish an audit fact, a `FactConsumers` consumer refreshes the organization. About 60 write sites; do it as each source moves into its area.
- **X0 / E11** (timeline and event log, exact): (1) `EventLog.spacecraft_filter` reads `Management.Spacecraft` metadata for `plane`: add `plane` to the directory view; (2) `EventLog.Context` reads `GroundStations.station_ref_index` for `contact_scid_mismatch` titles: carry the station code in the projected entry; (3) `MissionTimeline`, `EventLog.RawKinds`, `EventLog.DensityCounts`, `EventLog.ById` merge `ConfigRevisionEvents` (Fleet) and `OffPlanBookingEvents` (Contacts) at request time: project both into `reads.mission_events` with density and permalinks; (4) `EventLog.Context` reads `Management.Dashboards.list_summaries`: fine once dashboards are Workspace's.
- Push "since" into the area APIs that lack it (plans, policy, contacts, models, dashboards, account, provider, platform) when their sources move.
- Test databases made before this node need dropping and `mix db.setup.test` (the migration changed shape).
