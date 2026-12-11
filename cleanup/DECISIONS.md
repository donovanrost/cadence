# Decisions made during the cleanup

## DEC-ORCH-1: A lib module used only by tests is dead
- Context: D2 kept five modules (Projections.ActivationStatus, Projections.DataSourceBindings, Replay.Diff, Reads.Replay, Reads.DerivedTelemetry, plus DispatchDecisionRow) because tests other than their own used them; AGENT_GUIDE rule 2 said that made them live.
- Choice: production use decides. Test-only users are rewritten against the live API, a true test helper moves to test/support, and assertions on the dead thing alone are deleted. AGENT_GUIDE rule 2 updated.
- Consequence: new node D2b finishes D2's kept list and drops the two application_dispatch_* tables.

## DEC-D1-1: Schema-less dashboard document maps read as the current schema; version 0 is rejected
- Context: the v0_to_v1 / legacy-widgets migration was the only user of source version 0. Nothing writes v0 (Document always carries schema_version 1), but raw maps without the key could still be decoded.
- Choice: a missing `schema_version` is treated as the current version (no migration); an explicit version below or above current returns `{:error, {:unsupported_dashboard_document_schema_version, v}}`.
- Consequence: `DocumentMigration` now has no migration steps, so the migration-snapshot branch in `DocumentStore` (snapshot_kind :migration) is unreachable; see D1 follow-ups.

## DEC-K1-1: Keep the Simulator Provider Contract v1 spec; move it to docs/architecture
- Context: `docs/superpowers/` was deleted wholesale, but `specs/2026-07-13-simulator-provider-contract-v1.md` (status: implemented through Stage 5) is the only description of the simulator's external HTTP contract (`/admin/v1`, `/provider/v1`), linked from `docs/ground-network-simulator.md`.
- Choice: moved to `docs/architecture/simulator-provider-contract-v1.md` with the dead parent/plan links removed; README links it. The July contact-scheduling design spec was not kept (README link dropped; `docs/ground-network-simulator.md` and ADR-012 own the topic).
- Consequence for K2: the contract doc may still carry stale stage wording worth a freshness pass.
## DEC-C1-1: Keep Comparison.legacy_baseline/3
- Context: the brief said delete it if it only serves the legacy_activation kind. It does not: it is the default baseline (the active revision) when `Comparison.run/6` gets no `baseline_revision_id:` option. Production passes the option (`reads/mission_model_approvals.ex`), but about 10 tests and `test/support/mission_model_fixtures.ex` rely on the default.
- Choice: kept it. It is not tied to the revision kind. Removing the default means changing those tests; that is a separate cleanup (test-only default).

## DEC-C2-1: Remove the unreachable 409 automation_grant_legacy error and `issued_before_two_person_approval` JSON key entirely
- Context: with `legacy_issue` gone nothing can return `automation_grant_legacy`.
- Choice: removed it from `Problem`, the grant controller's error list, the console's error vocabulary and refusal wording, and the grants API doc. `docs/apogee/ux/decisions.md` (historical log) still describes it and is left as is.

## DEC-D2b-1: Replay.Diff becomes test support `Cadence.ReplayDiff`; its query moves with it
- Context: `Replay.Diff` was used only by `replay_test.exs`, and `Store.telemetry_comparison_samples/1` (`@doc false`) only by the diff.
- Choice: moved the diff to `apps/cadence/test/support/replay_diff.ex` and moved the comparison query into it as a private function, so no lib function is test-only.
- Consequence: none for other nodes.
## DEC-C1b-1: Comparison.run requires baseline_revision_id; tests pass the active revision
- Context: DEC-C1-1 kept `legacy_baseline/3` as the default baseline. Production always passes the option.
- Choice: `Comparison.run/6` takes `opts` without a default and reads `baseline_revision_id:` with `Keyword.fetch!`; `legacy_baseline/3` and `baseline_revision/4` (including the "first other approved revision" fallback) are deleted. Tests and fixtures pass `MissionModelFixtures.active_baseline/3` (the active revision, nil when none or when it is the candidate). All 116 targeted tests passed, so none relied on the approved-revision fallback.
- Consequence: none downstream.

## DEC-F1-1: Time formatters take `Instant` (Date | ISO string | epoch ms); existing ones widened
- Context: call sites hold ISO strings (decoded `timestamp`) and ms numbers; the kit took `Date` only, so each site sliced the string instead.
- Choice: one exported type `Instant`; `formatClock/HourMinute/Absolute/Short/DayTime/Countdown/Relative/Met` now accept it (Date callers unchanged). Strings are parsed and shown in UTC, so an offset (`+02:00`) is converted, where `slice(11, 16)` copied the local digits. A bare `2026-11-15` day reads as 00:00 UTC, so `formatWhen(at, "2026-11-15")` means "that day".
- Null and invalid input: as before, not guarded (an invalid time prints `NaN`). Decoders already guarantee valid timestamps; callers keep their own `x ? fmt(x) : fallback`.
- Consequence for F2a-c: replace `${iso.slice(11, 16)}Z` with `formatHourMinute(iso)` directly, no `new Date(...)`.

## DEC-F1-2: Output changes where a hand-rolled copy broke the rules (tests may change in F2)
- Missing `Z` or local time: `replan/windowMeta.ts` and `investigate/passes/PassesTab.vue` (`short`) print `HH:MM` with no `Z`; `telemetry/window.ts:62` prints `YYYY-MM-DD HH:MM` with no `Z`; `dashboards/model/time-range.ts:formatUtc` prints `YYYY-MM-DD HH:MM:SS` then the caller appends ` UTC`; `dashboards/chart/chart-annotation-tooltip.ts:95` uses `toLocaleString(undefined, ...)`, which is the viewer's local time zone. The formatters print the §4 forms with `Z` (`formatWhen`, `formatAbsolute`; `formatUtc` callers drop the ` UTC` suffix).
- `contacts/singleBookings.ts:expiryWords` prints `T−14:32`; §4 says `T−hh:mm:ss`. Use `formatCountdown(expiresAt, now)` (`T−00:14:32`); keep the `soon` (< 120 s) logic in the caller.
- Day labels: `scheduling/names.ts:dayLabel` and `SubmitSheet.vue` print a 2-digit day (`TUE 05 NOV`, `05 NOV`) where `day-strip.ts`, `supersedes.ts` and `review/DailyPanel.vue` print it unpadded. The kit is unpadded (`5 Nov`); callers that upper-case keep `.toUpperCase()`. They no longer call `toLocaleDateString("en-GB")`, whose comma and spacing vary by ICU build (each call site stripped the comma).
- Day labels are the one place the kit uses fixed English month and weekday words instead of `Intl`, so output cannot vary by runtime.

## DEC-F1-3: What the kit does not replace
- `changes/kindSchema.ts:formatSeconds` (`0h 01m 30s`, always hours) round-trips with that file's `parseDuration`; it differs from `formatDuration` for every value under an hour and for hours with seconds. Stays feature-local; F2c may delete it only together with `parseDuration`'s expectations.
- `dashboards/chart/chart-plot.ts` axis tick labels (`HH:MM`, `HH:MM:SS`, `MM-DD` chosen by tick increment) are deliberately compact and Z-less. F2b: `MM-DD` via `formatMonthDay`, `HH:MM:SS` via `formatClock`; the `HH:MM` tick keeps its `getUTCHours` arithmetic (the rule does not flag it, and a `Z` on every tick would be noise).
- Template-expression hits that ast-grep cannot see (`scheduling/PlanStatePanel.vue:139`, `investigate/telemetry/ValuesPanel.vue:104`) are not in the baseline; F2a/F2b convert them anyway.

## DEC-F1-4: The guard is an ast-grep rule with a per-file ignore baseline
- Rule `hand-rolled-time-format` (frontend/ast-grep/rules) flags `.slice(11, 16|19|13)`, `(5, 10|19)`, `(0, 10|16|19)`, `.slice(5)` on receivers named like days or times, and any `.toLocaleString/DateString/TimeString(...)` in `apps/console/src`. Its `ignores` list is the 98 files that offend today; `ast-grep/migration-baselines.json` lists the same files and `tools/structural-rules.test.mjs` fails if the rule's ignores grow past the baseline. Same ratchet as rules A/B: converting a file means deleting it from both lists. A batch is done when its folders have no entry left; F2c also empties `migration-baselines.json["hand-rolled-time-format"]` to `[]` and removes the ignores block.
- Receivers matching `events|rows|items|list` are exempt from the `slice(0, 10)` pattern (page of an array).

## DEC-ORCH-2: F1's formatter API approved as designed
- `T−00:14:32` follows design-language §4 (`AOS T−00:04:12`). Unpadded day labels (`5 Nov`) are fine; §4 doesn't specify padding. F2a-c update test expectations for these, and for the added `Z`s listed in DEC-F1-2.

## DEC-W1-1: HostContext becomes ConsoleContext; JSONBoundary leaves Applications
- Context: `Applications.HostContext` is the placement (organization, user, admin, mission, spacecraft) the console puts on an application request; `Applications.JSONBoundary` is used by contacts scheduling and data source writes, not applications.
- Choice: `Cadence.Applications.ConsoleContext` (error atom `:unsupported_application_context`), and `Cadence.JSONBoundary` at `lib/cadence/json_boundary.ex`. Architecture path maps and their test follow the move.
- Consequence: downstream nodes use the new names; `cleanup/scripts/W1/rename.py` replays the rename.

## DEC-F4a-1: Severity words live in the kit's status.ts; JSON-text helpers in api/json.ts
- Context: severity was mapped by hand in about 10 files (short tone `"crit"`, long word `"Critical"`, SVG fill).
- Choice: `packages/apogee-ui/src/status.ts` (which already owns `OpState` and `stateWord`) exports `Severity` (critical | caution | nominal | info), `SEVERITY_STATE` (tone), `SEVERITY_WORD` (long word) and `SEVERITY_FILL` (strip fill); all keyed by the union, re-exported through `@/ui`. Short and long forms are separate maps; no copy disagreed beyond that. Narrower vocabularies (alarm, limit state, condition) index the same maps; `no_data` and the action queue's `stale`/`off` stay as local tones on top.
- Left alone on purpose: fleet state (`FleetMatrix` CELL, `ConstellationDots`, `PlaneRing`: background classes and a different union with stale/never_heard), readiness severity (blocker/optional), command significance (`palette/sources.ts`).
- JSON text: `jsonValue` (parse or `undefined`) and `jsonText` (strings unquoted, else as written) in `apps/console/src/api/json.ts`, via `@/api`.
## DEC-B2-1: group-level endpoints replace the per-request brief and encoding reads
- Context: the console fetched `GET /command-requests/:id/brief` once per member (up to 40 targets x positions) and `.../encoding` once per stack position.
- Choice: `GET /command-groups/:id/briefs` (paged by target: `limit` default 40, max 100, `cursor`, `positions`) and `GET /command-groups/:id/encodings` (one entry per stack position, from the first target's requests). The per-request endpoints, route entries and controller actions are removed: nothing else used them (console, docs, tests, e2e grepped).
- Consequence: `CommandBrief.brief/3` and `CommandEncodingPreview.preview/3` are gone; `CommandBrief.describe/3` stays. Docs (`commanding.md`, `docs/authz/*`) updated.

## DEC-B2-2: the new fetchers stay beside their readers, not in `groups/api.ts`
- Context: the brief asks for one function per endpoint in the commands `api.ts`; `groups/api.ts` is exactly 400 lines (the file cap) and the readers for these two endpoints already live in `request/brief.ts` and `groups/encoding.ts`, as `groups/series.ts` holds `fetchVerifierSeries`.
- Choice: `fetchGroupBriefs` in `request/brief.ts`, `fetchGroupEncodings` in `groups/encoding.ts`.

## DEC-B2-3: the aggregate does what the per-member read did, with the same rules, and reads bases once per revision and command
- Context: the per-member brief resolved the command basis per request. `RequestValidation.resolve_keyed/3` (used by the group show read) reads it once per distinct (revision, command).
- Choice: use `resolve_keyed`; current values come from one `CurrentValueStore.latest_values_for_mission(point_ids:, spacecraft_ids:)` read reduced to the newest sample per spacecraft and point (`LatestProjectionOrder`, the store's own order); prior requests from one window query (`RequestStore.newest_by_pair/5`); `reached_target` from one release-attempt read, one realized-contact read and one endpoint-owner read (`ReleaseTargetGuard.contact_owned/3` is the same rule as `contact/4`, which now delegates to it).

## DEC-F4b-1: Identity words live in the kit's lib/identity.ts
- Context: craft name, SCID and plane/slot words were assembled by hand in about 60 files, with drift (parens vs dot, "P02 · 03" vs "P02 · slot 03", an id or bare "SCID n" standing in for a missing name).
- Choice: `packages/apogee-ui/src/lib/identity.ts`, re-exported through `@/ui`: `UNKNOWN_SPACECRAFT`, `craftName(name)`, `scidLabel(scid)`, `craftLabel({name, scid}, form?)` ("row" `NAME · SCID n`, "sentence" `NAME (SCID n)`), `planeCode` (`P02`), `planeWord` (`Plane 02`), `planeSlotLabel` (`P02 · slot 03`; plane null gives null). A missing name is "Unknown spacecraft", with its SCID when known; an id never stands in for a name (U25).
- Consequence: the per-feature wrappers (`scheduling craftLabel`, `activations/catalog craftName`, `profiles overrideCraft`) are gone; `protocol craftName` is now `anomalyCraft` on top of `craftLabel`. Prose that merely mentions an SCID inside a sentence (scidMismatch, listener, batch problems, checks) is left as is. Time-only/ordinal paddings are not identity and are left.
## DEC-B1-1: Chart actions: only the range drag is wired; links, evidence and append are removed
- Context: `chart-runtime.ts` was the port of the deleted LiveView host (#1171). Nothing in the console provided it, so every action did nothing.
- `set_chart_time_range`: wired. A drag on the plot emits `range` (UTC ISO from/to) from `TelemetryChart`; `TimeSeriesWidget` passes it to the viewer through `PICK_CHART_RANGE` (provide/inject, `model/chart-range.ts`), and `DashboardScreen` turns it into an absolute selection (`absoluteSelection`, the 31-day and end-after-start checks, said politely on failure) and sets `from`/`to` in the URL like the header's range picker. Chosen over emits through `DashboardGrid > WidgetPanel > WidgetBody > TimeSeriesWidget` because Present and shared views host the same grid and own no range; without a provider the chart sets `selectable` false and its plot offers no drag.
- `open_data_link`: removed. Console snapshots carry no point metadata (`snapshotSeries` points are `[t, v]`), so point clicks never had a link; the limit, limit-definition and mission-event marks carry only a self-made `link_id` ("the console's chart port treats evidence links as no-ops", overlay-markers.ts) and no console screen shows a data link. Those marks were focusable buttons that did nothing; they are now non-interactive `role="img"` marks with the same label (hover title kept, no pointer cursor). The mission-event label no longer says "Inspect". Click-to-inspect on a sample (`chart-selection.ts`) is deleted with its payload builders.
- `open_evidence`: no producer anywhere in the chart code (only the port's test pushed it). Removed.
- `append`: removed with `handleAppend`. The console's charts stream through `@/live` (`useDashboardLive`) as whole snapshots into `updateSnapshot`; TimeSeriesWidget already sends `time_mode` "snapshot" for a live range, so append would duplicate that path.
- Consequence: `ChartLive.recordLiveActivity`, `ChartModel.appendSeriesPayload` and friends now have no caller outside tests (D5 / follow-up).

## DEC-B4-1: Playlists: Present is the Name link, Edit…/Delete… stay in the row menu
- Context: `PlaylistsScreen` had a Present button beside the row menu, two controls in one cell. A
  playlist's only page is its present screen, so Present is the row's primary action, not a
  secondary one.
- Options: (a) keep Present as the one visible action next to a menu; (b) Present into the menu;
  (c) the Name cell links to the present route.
- Choice: (c). Per rule 9 the Name cell is the link to the row's page; the Actions column and its
  menu show only when the viewer can edit. `data-present` moved to the Name link, so the focus
  return from Present still lands on it.
- Consequence: the word "Present" no longer appears on the row; the link's accessible name is the
  playlist name.

## DEC-B4-2: Row menus carry the actions; Edit is a menu link
- Context: `RoutingRulesPanel` had Edit (a query-route link) and Remove… in one cell; both sources
  bindings tables had Switch and History columns.
- Choice: one `ApMenuButton` per row labelled `Actions for <name>`; Edit is an `ApMenuItem` with
  `to`. Binding rows have no page of their own (the Reads-from cell already links to the source),
  so their first cell stays text. The two bindings tables stay separate (F5b). SourceBindings' a11y
  A5 fallback now targets `[data-binding-actions] button` instead of the old Switch button.
## DEC-B1b-1: A live chart's edge is LIVE or STALE; the socket decides
- Context: the edge had six states fed by append heartbeats (deleted in B1) and a deleted LiveView page's data attributes, so an empty live chart sat on SYNC forever.
- Choice: two states. The chart exists because a snapshot arrived, so it reads LIVE; `TimeSeriesWidget` passes `stale` from `useConnection() !== "live"` and the edge reads STALE (stale colour, filled beacon, aria text). The heartbeat/arrival timers, `recordLiveActivity`, `appendSeriesPayload` and friends, and the cross-chart `#ops-dashboard-show-page` summary are deleted.
- Consequence: only an empty live range draws the edge (live ranges with data are re-sent whole as time_mode "snapshot" and draw none), so STALE shows only there. A stale indicator for charts with data is left to the screen's own link banner.
## DEC-D5-1: Public functions with no reference anywhere are dead; the sweep removes them with their orphaned helpers
- Context: the xref scan lists modules only; the same rule (DEC-ORCH-1) applies to functions. A public function whose name appears nowhere in apps, packages, config, dev, scripts, docs or .github outside its own definition and spec is dead.
- Choice: `cleanup/scripts/D5/remove_functions.exs` removes such functions (92 listed, 55 files) and the private helpers and aliases the compiler then reports unused. Excluded: Phoenix/Ecto/Mix generated or callback functions (`Repo`, `Endpoint`, `Router`, `Mailer`, `ConsoleSocket.drainer_spec/1`), the limits lane (tier 4, PLAN.md), the `ccsds` package surface, `CadenceSimulator.Provider` (called through `apply/3` in the coordinator), and public functions their own module still calls (`?`-ending names where the check saw a local use).
- Consequence: none for downstream nodes; the function list is in the D5 report.

## DEC-D5-2: `Credentials.SecretBackend` behaviour deleted
- Context: it had one implementer (`EnvSecretBackend`); resolvers call a `{module, :fetch_material}` tuple or a function, never the behaviour, and the tests' doubles are anonymous functions.
- Choice: delete the behaviour module and the `@behaviour`/`@impl` in `EnvSecretBackend`; reword the dashboards design doc sentence. `Secrets.ExternalBackend` stays: `provider_credentials.ex:285` returns it for `:external`.

## DEC-ORCH-3: packages/* public API is library surface
- Context: D5 found eight `packages/ccsds` modules used only by that package's tests (CFDP class 2 sender/receiver, UserOperation.Codec, EncapsulationPacket.Idle/Stream, Time.CDS/CUC codecs, Time.Correlation).
- Choice: keep. `packages/*` are standalone protocol libraries; a standard's codec with tests isn't dead because the app doesn't call it yet. DEC-ORCH-1 applies to the apps. The user may overrule.

## DEC-E3-1: One shared ProcessNamespace module, thin per-plane structs, no macro
- Context: `Control`, `Runtime` and `Commanding` each had a `ProcessNamespace` struct with identical `new!/1` validation and `via/2`. They differed in field lists, `default/0`, Control's optional `pass_results_close_out`, and Commanding allowing `{:global, _}`/`{:via, _, _}` server names (except `registry`).
- Choice: `Cadence.Platform.ProcessNamespace` (Platform is usable by all planes per the dependency policy) holds `new!(module, attrs, opts)` and `via(registry, key)`; `registered_names: true` enables Commanding's rule. Each plane keeps its struct, `default/0`, type and public `new!/1`, `via/2`, so no caller changes. Error messages are unchanged. No `use` macro: a plain function over `struct!/2` suffices.
- Consequence: `Platform.ProcessNamespacesTest` pins every plane's default names, via-tuples and validation messages.

## DEC-E2-1: Facade removed outright; no caller needed to keep a facade surface
- Context: the 33 `Cadence.Dashboards` delegates were retargeted to `DocumentCodec`, `Documents`, `Contracts`, `Diagnostics`, `Personalization` and `Lifecycle` (map in `cleanup/scripts/E2/retarget.py`). Callers in `cadence_web` and `dev/` already reached other `Cadence.Dashboards.*` modules, and the architecture check reports no new edges, so no minimal facade surface was kept.
- The facade supplied `opts \\ []` defaults the services lack; callers now pass `[]` explicitly (`cleanup/scripts/E2/add_default_opts.py`).
- Renames on the way: `DocumentCodec.migrate_map/1` is now `decode_map/1` and returns `{:ok, Document.t()}`.

## DEC-E2-2: `DocumentMigration` folded into `DocumentCodec`; `:migration` snapshot kind removed
- The migration-snapshot path in `DocumentStore` (Result handling, `snapshot_kind: :migration`, `migration_change_summary`, the `:migrated` invalidation) was unreachable after D1 and is deleted, together with `DocumentMigration` and its `Result` struct. `DocumentCodec.decode_map/1` keeps the DEC-D1-1 behaviour: a missing `schema_version` is current, any other version is refused.
- `:migration` is also gone from `Version.snapshot_kind`, the `VersionRow` Ecto.Enum and the `StatelessAuthoring` version kind. The console's `contracts.ts` vocabulary still lists `"migration"`; harmless, left for a frontend node.
- Deleted the dashboard_settings test "legacy document migration cannot silently replace the version a command observed": it asserted only the removed migration bump.

## DEC-ORCH-4: M1 runs the local gate only (user, 2026-12-10)
- The user chose to skip M1's full suites. They run once, at M2. M1 is closed on the full local gate (`GATE_ALL_TESTS=1 cleanup/gate all`, 22/22 green at 752060d10) and the per-node targeted tests. Nodes that depend on M1 (F2a-c, E1, E4) proceed.

## DEC-ORCH-5: B3b design approved, without B3b2
- Approved: B3b steps 0-7 as designed in `cleanup/nodes/B3b.md` (platform/segment_archive, plain modules, `file_system/`, the unprefixed `archive_segment_*` error tags, and ingress empty-day-directory pruning as its own commit).
- Added: fix B3b's bug 10. The ingress writer takes a new segment id on every flush attempt, so a flush that stores the object but fails to index it leaves an orphan file that retention never sweeps. Retain the segment id across retries, as record does, and add a failing-first test.
- Not now: B3b2 (moving ingress onto record's per-mission group-commit writer). `Runtime.Ingress` is live (`DevIngestController` -> `Control.Ingress` -> `Runtime.Ingress.process_and_persist`), and the change reshapes the ingest path's concurrency, which needs full suites and a scale check. Logged in LANDING.md as a proposal for the platform Head.

## DEC-F2b-1: Output changes in batch B, and two hand choices
- Visible changes (DEC-F1-2): `dashboards/chart/chart-annotation-tooltip.ts` annotation times print `2026-11-14 02:00:00Z` (was the viewer's locale and zone); `telemetry/window.ts:windowLabel` custom windows print `2026-11-14 02:00:00Z – 2026-11-14 04:00:00Z` (was `YYYY-MM-DD HH:MM – ...Z`, seconds added); `dashboards/model/time-range.ts:selectionLabel` absolute ranges print `2026-11-14 02:00:00Z → 2026-11-14 04:00:00Z` (was `... UTC`; `formatUtc` deleted, an unparsable bound still reads "Invalid time"). `investigate/passes/PassesTab.vue` `short` already carried `Z`; no change. No test expectation changed.
- `timeline/model.ts` hour-group label stays `YYYY-MM-DD HH:00Z` via `formatIsoDay` + the hour of `formatHourMinute` (no kit formatter for an hour).
- `RequestBrief.vue` uses `craftName` and keeps its explicit `SCID not set` span (a missing SCID is a state there, `craftLabel` would drop it).
## DEC-B3b-1: one segment error vocabulary; `archive_backend/1` stays per archive
- Both filesystem archives return the ingress tags from the shared store: `{:archive_segment_identity_collision, path}`, `{:archive_segment_write_failed, path, reason}`, `{:archive_segment_read_failed, path, reason}`, `{:archive_segment_decode_failed, path}`. The record archive lost its `protocol_` prefix; nothing in production matched the tags, and two tests were updated.
- `archive_backend/1` is not merged: the two archives resolve overrides, instance suffixes and the base_path default differently, and the result is a persisted key. Only the suffix encoding is shared (`Identity`).
- The ingress writer retains its segment id across a failed flush only while the buffered batch is unchanged; a grown batch takes a fresh id and removes the failed attempt's never-indexed object (it has no backpressure to freeze the batch, unlike record's writer).
- Ingress retention now removes emptied day directories, as record's already did.
## DEC-F2a-1: Conversion choices where the kit forms differ slightly
- `shortWhen` (scheduling/unconfirmed.ts, exported through the feature index) is deleted; its callers use `formatWhen(iso, today)` (a bare day is accepted as `now`). Its own unit test went with it; `formatWhen` is tested in the kit.
- `contacts/singleBookings.ts:expiryWords` uses `formatCountdown` unclamped: an offer already past its expiry reads `T+00:00:05` where it used to read a clamped `T−00:00`.
- `replan/windowMeta.ts` window text: one `Z` for a same-day window (`02:45–10:45Z`), date prefix when not today, `formatSpan` across midnight (`11-14 02:45–11-15 02:45Z`; before, the first end had no date when it was today's).
- `scheduling/plan-history.ts:gapWindow`: off-plan-day gaps keep their `MM-DD` prefix; the second date is shown only when the gap crosses midnight.
- `contacts/passWindow.ts` holds the Window fact's text (moved out of `SelectedPassPanel.vue`, which sat at the 400-line cap); `replan/windowMeta.ts:proposedLine` does the same for `ReplanScreen.vue`.

## DEC-F2c-1: The identity-label guard is a rule with a permanent prose ignore list
- Context: F4b left sentences that mention an SCID (not labels) in place; the guard must not flag them.
- Choice: ast-grep rule `hand-built-identity-label` flags the "Unknown spacecraft" literal and template strings with `· SCID ${…}` or `(SCID ${…})`. Its `ignores` hold three prose sites, each with its reason in the rule: `contacts/scidMismatch.ts`, `alarms/filters.ts`, `commands/groups/checks.ts`. Not a migration baseline: nothing ratchets it. Plain "SCID ${n}" in a sentence is not flagged at all.
- Consequence: `spacecraft/SpacecraftDetailScreen.vue`'s title (`${name} · SCID ${…}`, missed by F4b) now uses `craftLabel(sc)`; same output.

## DEC-F6a-1: Endpoint calls live in `api.ts` or an `api/` folder; a rule guards it
- Context: rule 3 says one function per endpoint in `features/<area>/api.ts`, but 65 other console files called `request()` directly, many to keep `api.ts` under the 400-line cap (DEC-B2-2).
- Choice:
  - `request`, `requestPage`, `requestPageMeta` and `requestWithMeta` are called only from a feature's `api.ts` or `api/` folder (or `src/api`). Shell code uses `shell/api.ts`.
  - One `api.ts` until about 300 lines; then an `api/` folder with `api/<resource>.ts` per resource and an `api/index.ts` that only re-exports. Siblings import `./api/index.ts`, so a split changes no import path.
  - Readers stay in `api.ts`, or in a sibling reader file that never calls `request`.
  - A feature's `index.ts` re-exports endpoint functions from the api entry; no second reader for the same endpoint in another feature.
  - Rejected: `api-<resource>.ts` siblings (several entry paths, a bigger glob, no single import for the feature).
- Guard: ast-grep rule `request-outside-api`, with a shrink-only baseline of offender files in its `ignores`, mirrored in `migration-baselines.json` and ratcheted by `tools/structural-rules.test.mjs`. Limit: `.vue` scripts are not scanned.
- Consequence: F6b and F6c move the 65 offenders in and delete them from the baseline.

## DEC-ORCH-6: F6a endpoint placement approved
- The `api.ts` / `api/` folder shape, the `request-outside-api` rule with its shrink-only baseline, and the people dedupe are approved as designed (DEC-F6a-1). F6b and F6c fold the remaining 65 offenders into that shape. F6c also turns `commands/groups` into an `api/` folder.
## DEC-F5a-1: ApLoadMore takes plain props; the console binds it to usePagedQuery through PagedMore
- Context: the kit cannot import console code, and `usePagedQuery` lives in the console.
- Choice: `ApLoadMore` (apogee-ui) takes `shown`, `total`, `noun`, `note`, `label`, `hasMore`, `busy`, `error` (reason text, "" for none known, null for no failure) and `endReason`, and emits `more`. `PagedMore` (console `api/`, exported through `@/ui`) takes the query (`more`, `moreBusy`, `moreError`), `describeApiError`s the failure, and takes optional `load` (a focus-moving wrapper) and `waiting` (`pending`).
- The button stays in the tree, disabled with its reason, while loading and on the last page (a11y A5); the alert is always mounted (B6). Screens that already hid the footer on the last page keep their `v-if` and move focus to the first new row themselves. `shown` is optional for screens that print the count above the list (alarms, spacecraft, commands).
- Wording unified: count "40 of 312 {noun} shown[ · note]" (was also "Showing N of M …" and "N shown"); failure "Couldn't load more[ {noun}][: reason]" (was five sentences); label "Load more" (log lists keep "Load older"; admin audit and dashboard activity "Older" became "Load older").
- `planning/RequirementsPager.vue` is not a load-more footer: it is a numbered Newer/Older page pager (offset pages, not `usePagedQuery`). Left as is.

## DEC-E1-1: the root `Cadence` facade is gone, with its architecture enforcement
- Deleted `lib/cadence.ex` entirely (no docs-only `Cadence` module: nothing needs the bare namespace; `mod:` is `Cadence.Application`).
- `processing_result()` moved to `Cadence.Runtime`, which returns it; users retargeted.
- Test calls retargeted by `cleanup/scripts/E1/retarget.py`: to `Jobs`, `Dashboards.Diagnostics`, `Ops.PointCatalog` and `Runtime`. The facade's organisation-scoped forms (extra leading `organization_id`, checked the mission against the org then called the runtime) lost that argument; no test asserted the mismatch error.
- `process_telemetry_ingress` and `process_and_persist_telemetry_ingress` (resolve evidence, then runtime or binding-set dispatch, then persist; incl. the profiled /1 form) are only reachable from tests, so they live in `apps/cadence/test/support/ingress_test_support.ex` (`Cadence.IngressTestSupport`). The binding-set decode+dispatch path in it is test-only; whether `Dispatcher` and that path should be deleted is a follow-up.
- Removed the facade's enforcement: the `:compatibility` plane, `DependencyBoundary`'s `:root_facade` finding and its line in `mix cadence.architecture.check` output, with their test cases.
- `CLAUDE.md` domain-layering line named the "`Cadence` facade"; it now says callers use the owning context.

## DEC-F6b-1: contacts, planning and scheduling become `api/` folders; replan gets `api.ts`
- Context: F6a left 25 offenders in these features. `contacts/api.ts` (374 lines) and the scheduling `*-api.ts` siblings (about 940 lines together) are past the 300-line mark.
- Choice:
  - `contacts/api/`, `planning/api/` and `scheduling/api/` each hold one file per resource plus a re-export-only `index.ts`. `replan/api.ts` is one file (two endpoints). `resolutions/api.ts` was already compliant (0 offenders).
  - Endpoint functions moved whole (path, method, body, reader and outcome mapping unchanged). Readers, types and outcome-word helpers stay in the old sibling files, which no longer call `request`.
  - `planning/lifecycle.ts`'s `transitionTemplate` joined `api/templates.ts`; `resumeGrant` and `narrowGrant` (via `decide`) joined `api/grants.ts` because they are endpoint functions that reached the server through a helper.
  - Moves are scripted: `cleanup/scripts/F6b/move_endpoints.py` (symbol moves, file moves, importer retargeting, index files, a short FIXUPS list).

## DEC-F5b-1: the shared CSV cell guards against formula injection
- Context: the four copies (audit, review, dashboards inspect, investigate telemetry) quoted commas, quotes and line breaks (telemetry quoted nothing; inspect missed `\r`). None guarded a leading `=`, `+`, `-`, `@`; audit reasons, actor names and point names are user text a spreadsheet would run as a formula.
- Choice: `api/csv.ts` `csvCell` prefixes `'` to a string starting with `=`, `+`, `-`, `@`, tab or CR, unless the whole string is a plain number (`-5`, `1e3`); real numbers and null are never touched. It then quotes per RFC 4180. `csvText(rows, eol)` joins; audit/review keep CRLF and a trailing break, inspect/telemetry keep LF and none.
- Consequence: an exported cell that began with one of those characters now has a leading `'`. Intended.

## DEC-F5b-2: ApActionMenu (kit) replaces dashboards MoreMenu; the two binding tables are one BindingsTable
- `ApActionMenu` takes `label`, `items` (`{id, label, disabled?}`) and emits `select`; `label` is now required (the old default "More dashboard actions" moved to the viewer). Five dashboards screens use it. Menus with link items, conditional items or other children (GrantActions, RoutingRulesPanel, StagedArchive, DeliveryCredentialsPanel, both binding tables) stay on `ApMenuButton`/`ApMenuItem`: their items aren't a plain id list.
- `sources/BindingsTable.vue` is generic over the row; each screen passes `canSwitch` and `reads` (link or text). MissionBindings and SourceBindings keep their own panel, sheets and focus handling.
- `useDebounce` / `createDebouncer` in `src/debounce.ts`: `createDebouncer` for non-component owners (BoardGrid).
## DEC-D6-1: Binding-set ingress path deleted; `Dispatcher.dispatch` stays, `Dispatcher.execute` goes
- Context: the brief assumed live dispatch happens elsewhere. It does for execution only: `PartitionOwner.execute_dispatches` calls `Dispatcher.dispatch/3` to match rules, then runs the work items itself (semantic handlers with resolved packet definitions, managed applications). `Dispatcher.execute/3`, `Runtime.Ingress.process/1,2` and `process_and_persist/2` (binding set) and the matching copy in `IngressTestSupport` were reached only by tests.
- Choice: delete `Dispatcher.execute` (and its private helpers), the binding-set and `process/1` functions of `Runtime.Ingress` (and its decode/dispatch helpers), and the binding-set arities of `IngressTestSupport`. Tests that fed a binding set directly now persist and activate it and process through the mission runtime (`IngressTestSupport.process_telemetry_ingress_under/2`, or the fixture activates and the test uses the 1-arg form). A test asserting only that a binding set of another mission is refused was deleted.
- Consequence: those tests are now `RuntimeCase`, sync. An activation writes a `binding_set_activated` mission event and makes the unit/point catalog read from the active binding set; `mission_events_runtime_test`, `alarm_api_test` and `one_api_telemetry_test` were adjusted to that (the dev ingest route test now expects the 200 success path, because the seeded mission has an active binding set).

## DEC-D6-2: `Cadence.Dashboards.Diagnostics` deleted
- Context: three delegating functions with no production caller since the facade (E1) went; only two tests used it. `record_source_capability_postures/2` has no production caller at all.
- Choice: delete; `source_execution_semantics_test` calls `SourceExecutionSemantics.summarize/1`; `operational_events_test` keeps the record/list composition as two private helpers (the test persists posture events through `OperationalEvents` itself).

## DEC-T1-1: mission_events FK noise fixed in the fixtures, not lib
- Context: tests that activated a binding set for a mission with no mission row logged a `mission_events_org_mission_fk` error from `DomainFactConsumer` (it restarted). Production activations always name an organization (the org-scoped `record_binding_set_activation/5`, which fetches the mission row first), and mission events reference that row; the org-less 4-arg path is reached in lib only with a nil organization, which production callers do not pass.
- Choice: `ActivationFixtures.ensure_mission_org/1` creates the mission row (org "org-alpha") before an org-less activation; `IngressTestSupport` then persists and activates the set org-scoped. No lib change.
- Note: `Missions.organization_id_for_mission/1` memoizes hits per process, and the long-lived `DomainFactConsumer` keeps a mission-to-org answer across tests (sandbox rolled back), so the fixture uses one org id ("org-alpha", what the other mission-alpha tests use). A test that gives `mission-alpha` another org can still trip it.

## DEC-E4-1: Shared param helpers live in `Cadence.Platform.Params`; call sites import them
- Context: about 40 private copies of `blank_to_nil`, `optional_string` and a map `maybe_put` in apps/cadence and apps/cadence_web.
- Choice: one module in `Cadence.Platform` (web already depends on it, architecture check 0 new). Callers `import ... only: [...]`, so call sites are unchanged. `blank_to_nil` copies that only mapped `""`/`nil` to nil and passed other values through (a different behaviour) became `empty_string_to_nil/1`, with their call sites renamed. `optional_string` copies raised with different messages; each keeps a one-line local `optional_string` wrapper that passes its own message to `optional_string!/2`.
- Left alone: `maybe_put` copies that are keyword/`put_new`/sanitizing/4-arity/empty-skipping, the simulator and ccsds copies (other apps), `Validation.optional_string` (returns tuples), `writes.ex` `blank_to_nil` (trims), `optional_text` variants (tuple results, key lookups).

## DEC-ORCH-7: M2 replaced by a local merge into develop (user, 2026-12-11)
- The user chose to merge `cleanup/integration` into the local `develop` without the full suites or a push. M2 closes on the full local gate (`GATE_ALL_TESTS=1 cleanup/gate all`, 22/22 green at 0e7caab14). The full suites will run on CI when develop is next pushed.
