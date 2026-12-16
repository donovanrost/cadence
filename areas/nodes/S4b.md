# S4b Attention: queue kinds, ActionQueue deletion, console `actions`
Status: DONE

## What changed
- **Characterization first** (own commit, `a7445af14`): `apps/cadence_web/test/cadence_web/console/action_queue_characterization_test.exs`
  with the golden `test/support/golden/action_queue.json`. One seeded mission holds every queue kind (alarm, flight event,
  failed command, approval, stale, never heard, setup, limits not configured, change set, missed pass P1 and P2, station,
  attention). The whole response (items, order, grouping, counts, metadata) is pinned, times as seconds from a base instant,
  generated ids as placeholders. It passed unchanged after the move; only the new per-item `actions` key is dropped before
  comparing. Stable over repeated runs.
- **Seven queue sources** (all `Platform.Attention.Contracts.Source`, `actions/0 == []`, registered in
  `apps/cadence/config/config.exs` and Reads' test config). Each carries its own U11 rank rule; the wire keys of the old item
  are in `Issue.fields`:
  - `Reads.AlarmEpisodes.QueueSource` (telemetry; alarm and flight_event, `lead?`, `acknowledged?`, `meta` `alarms_truncated`,
    episode facts per member in `fields.member_extras`);
  - `Reads.FleetStatus.QueueSource` (telemetry; stale by plane, never_heard, `meta` `stale_after_s`);
  - `Reads.MonitoredParameters.QueueSource` (telemetry; limits_not_configured);
  - `Reads.Commands.QueueSource` (commanding; command_failed, approval, `meta` `failure_lookback_s`);
  - `Reads.Readiness.QueueSource` (workspace; setup);
  - `Reads.ChangeSetViewer.QueueSource` (fleet; change_set_stale);
  - `Reads.ContactStations.QueueSource` (contacts; missed_pass, station, `meta` `missed_pass_horizon_s`).
  Each has a pure `build/…` (or `issues/2`, `failed/4`, `approval/1`) so its rules are tested without a database.
- **Contract** (`Platform.Attention`): `Source.counts/2` and `resolved_since/3` are optional, `Source.meta/1` is new and
  optional; `Directory.members/3` is new. `Attention.load` returns `priorities` (the queue's p1/p2/p3/spacecraft_p1, via
  `Merge.counts/2`), `meta`, `observed_at` and, with `members: true`, the directory's members. `counts` and `/counts` ignore
  sources without `counts/2`, so they are unchanged.
- **Directory:** `Reads.FleetStatus.Members` (telemetry) replaces `Reads.AttentionDirectory`: `names/3`, `members/3` and a
  `ReadMemo`-shared `FleetStatus.load`, so the fleet is read once per load.
- **Deleted:** `Reads.ActionQueue`, `ActionQueue.AlarmItems`, `AttentionIssues`, `ChangeSetItems`, `ContactItems`, `Item`;
  `Reads.AttentionDirectory`; the old pure `action_queue_test.exs` (ported to the source tests, below).
- **Moved** (manifest `areas/scripts/S4b/moves.txt`, own commit): `ContactStartItem` to `ContactStartAttention.StartFields`,
  `ScidMismatchItem` to `ScidMismatchAttention.MismatchFields`, `SourceKeys` to `AttentionObject.SourceKeys`, plus
  `ListenerRefusalItemTest` to `ListenerRefusalObjectTest`. No hand edits after the tool.
- **Web:** `ActionQueueController` is `Attention.load(scope, mission, members: true)` plus the named `resolved` entries;
  `ActionQueueJSON.queue/2` builds the items from issues (envelope from the issue, per-kind keys from `fields`, `null` / `[]`
  for absent ones) and adds `actions` (strings) per item.
- **Console:** `features/now/actionQueueReader.ts` decodes `actions` (optional array of `acknowledge | resolve | retry`, via
  `knownText`); new `actionQueueActions.test.ts`. No screen change; adopting `actions` instead of `attentionVocab.ts`'s table
  is a follow-up.
- **Docs:** `docs/apogee/api/ops.md` (the `actions` field), `docs/authz/domain-call-sites.md`, `docs/authz/web-layer.md`.
- `git diff --shortstat areas/integration...HEAD`: 54 files changed, 3027 insertions(+), 1369 deletions(-) (before the report commit).

## Area findings
`Architecture areas`: before (S4a base) `138 cross-area edges, 7 role edges, 1 cycles, 0 unmapped`; after
`124 cross-area edges, 7 role edges, 1 cycles, 0 unmapped`. The `attention` area (`Reads.ActionQueue`) is gone with its edges
(to telemetry, commanding, fleet, contacts, workspace). The new sources reference only their own area and Platform
(commanding and contacts name craft through the directory behaviour, not through `FleetStatus`), so no edge was added.

## Behaviour
- The characterization test passes unchanged against the new code: same items, same order, same members, same counts and
  metadata. The new queue-source tests (below) restate the old pure `action_queue_test.exs` assertions on the issues.
- Deliberate differences:
  1. Each item has `actions` (additive; `[]` for the queue kinds, the source's actions for attention items).
  2. A failed command or a station issue on a craft that left the fleet (archived) now names it in `spacecraft`; before it was
     dropped from the members. Every other member is as before. (DEC-S4b-2.)
  3. `Attention.load` now includes the queue kinds, so its `issues` are the whole queue; its open/acknowledged `counts` still
     count only the sources that count. Tests that read `Attention.load` filter to `kind: :attention` where they asserted on
     attention issues alone (`booking_resolutions_test`).
  4. The queue's `resolved` lookups (stations, providers) are read only when something resolved.
- Wire: otherwise Option A, identical.

## Query counts (harness: Repo telemetry counter on an empty mission with read models seeded; ceilings in
`attention_query_cost_test.exs`)
| Path | Before S4a | After S4a (S4b before) | After S4b |
|---|---|---|---|
| `GET /action-queue` | 127 | 112 | 112 |
| `Attention.load` | 52 (sources) | 38 (sources) | 103 (the whole queue; +9 for the members the request names) |
| `Attention.counts` | 24 | 24 | 24 |
| `GET /counts` | 50 | 50 | 50 |
The queue request is unchanged: the same reads, now under one memo. It is still above the 50-query budget (BUG-S4-1 updated).

## Gate
`GATE_BASE=areas/integration scripts/gate all`: see the final run recorded below. A first run was red on `format` (one file) and
`credo` (four alias orders), both fixed; every other step (compile with warnings as errors, workspace and extensions checks,
architecture check 0 new, test files compile in every project, frontend lint, fmt, typecheck, test:structure, lint:structure,
test:tools, console tests) was green.

## Targeted tests
- Web: the whole `cadence_web` suite, 905 passed (includes the characterization test, `action_queue_api_test`, the cost test).
- Reads: every attention, action-queue and contact-start/listener/journal/relay test (228 passed), plus the new
  `alarm_episodes/queue_source_test`, `commands/queue_source_test`, `fleet_status/queue_source_test`,
  `readiness/queue_source_test`, `change_set_viewer/queue_source_test` (14 passed).
- Platform: `attention_test` (now with a queue-style source: no counts, a meta, members) and `attention/merge_test`: 12 passed + merge.
- Root: `attention_registry_test`: 4 passed.
- Console: `actionQueue.test.ts` and `actionQueueActions.test.ts`, then the whole console suite through the gate.

## Out-of-scope edits
- `docs/authz/*` rows that named `ChangeSetItems` and `ActionQueue.load`.
- `ListenerRefusalItemTest` moved with the move manifest (it lived under `action_queue/`).

## Bugs logged
BUG-S4-1 updated with the S4b numbers (still open).

## Decisions logged
DEC-S4b-1 (queue kinds are sources; counts, resolutions and meta optional), DEC-S4b-2 (directory members; archived craft are
named), DEC-S4b-3 (helper moves).

## Follow-ups / notes for downstream nodes
- Use `actions` in the console (replace `attentionVocab.ts`'s source-to-action table); Option B (nested `detail`) remains open.
- The `contacts`-mapped `Reads.AttentionIssue` / `AttentionObject` are still referenced by sources of other areas (E2).
- The characterization golden is the net for any later change to the queue: regenerate with `ACTION_QUEUE_GOLDEN=1` only when
  the wire is meant to change.
- The queue request is still 112 queries; the Attention projection (ADR-026 section 5) is the fix, not built.
- `/counts` and the queue share no cache: a per-request `ReadMemo` only.
