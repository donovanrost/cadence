# Realtime: `/socket`

Status: **socket, `mission:<id>` invalidations and the `fleet` push implemented**. Live points
and uplink progress are **designed below and not built yet**; see "Planned".

## Connecting

```ts
import { Socket } from "phoenix";
const socket = new Socket("/socket", { params: { _csrf_token: csrfToken } });
socket.connect();
```

- Session-authenticated. Phoenix exposes the cookie session to the socket only when
  `_csrf_token` is valid, and `check_origin` is on. A bad or missing token means the connect is
  refused (the client sees repeated connection errors).
- Websocket only (no longpoll).
- Sign-out disconnects the socket. When the socket keeps failing to reconnect, call
  `GET /api/v1/session`. A `401` there means the session is gone, so redirect to sign-in.
- **A channel closes when the person's access ends (#1153).** Every channel (`mission`, `command_group`,
  `spacecraft`, `dashboard`, `organization`) re-checks that the person can still operate its mission when their
  membership is removed or their role changes, and (for a platform admin in admin mode) when admin
  mode lapses. If they can't, the server closes that channel (the `phx_close` the client already
  handles), and the client's rejoin goes through the normal join check: `mission_not_found` once the
  access has gone. The `command_group` channel also re-checks before each push. The socket itself stays
  connected for the person's other channels.

## Topic `mission:<mission_id>`

Join authorization is the same as the REST mission routes (operate the mission in its own
organization). A refused join returns `{"reason": "mission_not_found"}` (or `"unauthenticated"`).

Join reply:

```json
{"mission_id": "mission_…", "resources": ["alarms", "catalog", "commanding", "dashboards", "data_sources",
  "events", "limits", "settings", "spacecraft", "telemetry"]}
```

### Event `invalidate` (server to client)

```json
{
  "resources": ["commanding", "telemetry"],
  "scopes": {
    "telemetry": {"spacecraft_ids": ["sc_1", "sc_7"]},
    "commanding": {"command_group_ids": ["cg_9"]}
  }
}
```

This means "data in these areas changed; refetch the REST reads that depend on them". Events are
coalesced: at most one push per 500 ms window per channel, listing every resource that changed in
that window. Treat it as a hint. The client should also refetch after any reconnect, because
pushes are not replayed.

**Scopes (additive).** `scopes` is always present (possibly `{}`); `resources` keeps its meaning,
so a client that ignores `scopes` is correct, only less efficient. The rules, all enforced by the
server:

1. Only `telemetry` (`spacecraft_ids`) and `commanding` (`command_group_ids`) ever carry a scope.
   A resource with no entry in `scopes` is **unscoped**: refetch everything that depends on it.
   Other resources are unscoped until a screen needs more (adding one later is additive).
2. Within the 500 ms window the server merges the scopes of a resource by union (ids sorted).
   If any hint for the resource in the window was unscoped, the resource has no entry. If the
   union names more than 50 ids, the resource has no entry too (the client refetches the
   aggregate, not 50 rows).
3. A client refetches a read for a scoped resource only when the read is about a listed id, or is
   an aggregate over the whole mission (fleet counts, the alarm summary), which always refetches.
4. After a reconnect the client refetches everything. Scopes are hints about this window only.
5. `telemetry` scoped to `spacecraft_ids` says which spacecraft's samples were written. The
   points themselves still arrive through the `spacecraft:` channel, not through `invalidate`.
6. A change to one command group is scoped to it (`command_group_ids`); one that cannot say which
   group it concerns (an activation, the expiry sweep, a verification outcome, cancelling a single
   request) is unscoped.

The server announces a telemetry write once per 250 ms window per source (not once per write),
so telemetry hints add up to 250 ms to the 500 ms window.

The console follows these rules in `useMissionInvalidation` (`live/mission.ts`): a screen names the
spacecraft or command groups it shows (`focus`), a hint scoped to others is ignored, an unscoped hint
and a screen with no focus (an aggregate) refetch, and refetches are coalesced to one per 2 s window.

| resource | fires on |
| --- | --- |
| `alarms` | a point's limit state **changed** (transitions only, not every evaluation), or any alarm episode changed (raised, escalated, cleared, acknowledged, assigned, noted). Use this for the alarm and episode lists, the action queue and fleet state |
| `commanding` | command requests, approvals, queue, release attempts, verifiers |
| `spacecraft` | spacecraft and profile configuration, packet bindings, app installations |
| `telemetry` | new samples committed (source watermark), backfills, revision-state changes. This fires about every 500 ms on live feeds, so throttle telemetry-driven refetches client-side |
| `contacts` | contact facts (scheduled/realized contacts, contact actions) and, once domain publishes it, reservation, plan and run changes. See contacts.md |
| `stations` | station availability windows (operator, provider or simulator). See contacts.md, S7 |
| `pass_results` | pass results (S9 close-out, provider results). See contacts.md, pass review |
| `attention` | mission "needs acknowledgment" items (DECISIONS #54: pass-resolution conflicts raised, acknowledged or resolved). Refetch the action queue and `/counts` |
| `limits` | limit definition changes |
| `protocol_anomalies` | protocol anomalies written (frame, packet and relay refusals; after the commit of a batch that wrote one). Refetch `…/protocol-anomalies`, its summary and `open-refusals` (a refusal closing follows `telemetry`) |
| `events` | mission event changes |
| `catalog` | catalog revision changes |
| `data_sources` | data-source bindings and health |
| `data_source_runs` | a data-source run (managed provisioning, backend lifecycle) was queued, started, finished, failed, retried or requeued. Unscoped. The source screen re-reads its detail on it instead of polling; Readiness does not follow it (R93). |
| `planning_setup` | the inputs of the planning setup finding changed: a contact requirement or template was written, or the active fleet planning policy was approved or retired. Plan and run changes do not publish it (they are `contact_plans`). Readiness follows it (R113). |
| `dashboards` | dashboard documents and versions |
| `settings` | mission settings |
| `configuration` | mission change sets and revisions (see changes.md, which also covers `change_set_progress` and `config_runtime`) |
| `activations` | activation requests decided or resumed through the console (activations.md) |

Map these to the endpoint docs: each endpoint doc lists the `invalidate` resources that should
trigger its refetch.

## Topic `organization:<organization_id>`

Live notifications for organization-level screens (R108c). Join authorization is the audit read's:
organization admins (`:read_organization`, in the person's own organization, or a platform admin in
admin mode). A refused join returns `{"reason": "organization_not_found"}`. The channel closes when
the person's access ends, like the others.

Join reply: `{"organization_id": "org_…", "resources": ["audit"]}`.

### Event `invalidate` (server to client)

The same push as the mission channel (`{"resources": [...], "scopes": {}}`; no resource here is
scoped). Treat it as a hint, and refetch after any reconnect.

| resource | fires on |
| --- | --- |
| `audit` | a build of the organization's audit log ended (the `audit_built` read update). The audit screen reads `GET /organizations/:id/audit` again. A write to an audited record starts a build about 300 ms later (debounced, at most 1 s), so a new entry shows within about a second of the write. |

The console follows this in `useOrganizationInvalidation` (`live/organization.ts`): refetches are
coalesced to one per 2 s window.

### Event `fleet` (server to client, opt-in; owner api-ops)

Live fleet state for Fleet and Now: the mission's envelope and the compact **layout rows**, never
row bodies (R50a). A full row (worst point, violating points, contact times) is read again with
`GET /fleet`, so the push stays small however large the fleet is.

- Start with `channel.push("fleet:subscribe", {})` (reply `ok`); stop with `fleet:unsubscribe`.
  Subscribe only while a screen shows the fleet. The subscription lasts until unsubscribe, leave
  or reconnect. **After every (re)join, subscribe again**, since a new channel process starts from a full snapshot.
- The first push after subscribing is a **full snapshot**: `full: true`, `seq: 1`, and a layout row
  for every spacecraft. After that, each push has `full: false` and `seq` one higher than the last.
  If you ever see a gap in `seq`, unsubscribe and subscribe again. A `full` snapshot at `seq: 1`
  can also arrive later in a stream (the server's per-mission source restarted, or the channel
  missed a delta): replace every row and carry on from `seq: 1`.

```json
{"seq": 7, "full": false,
 "observed_at": "…", "stale_after_s": 900, "last_received_at": "…",
 "counts": {…}, "commands": {…}, "limits": {"configured": true}, "planes": [1, 2, 3],
 "layout": [<GET /fleet/layout row>, …],
 "heard": {"spacecraft-earendil-312": "2026-11-08T02:41:15Z"},
 "removed": ["spacecraft-…"]}
```

- `counts`, `commands`, `limits`, `planes`, `last_received_at` and `observed_at`: the same fields as
  `GET /fleet`, on **every** push (replace them wholesale). `commands.awaiting_viewer` is for this
  viewer.
- `layout`: the `GET /fleet/layout` row (`id, scid, name, plane, slot, phase_deg, state,
  in_contact, profile_id, last_received_at, worst_point`; R66 added the last three) of every spacecraft that changed **materially** (state, limit state, worst point,
  `stale`, profile, geometry, name), plus new spacecraft; on the snapshot, of every spacecraft.
  Replace your layout row by `id`; `last_received_at` of a row listed here is a receipt too, so a
  client that compares rows to keep them as they were leaves it out of the comparison. A row may be listed with a layout row identical to the one you
  hold when what changed is not in the layout (a point turned worse): that is the cue to read the
  page again. **A table of full rows reads `GET /fleet` again on a push with a non-empty `layout` or
  `removed`, at most once every two seconds**, keyed by its filters; the push is the cue, not the
  data.
- `heard`: `id → last_received_at` for rows whose **only** change is a newer receipt. Set that one
  field. These are batched onto the 10 s tick, so per-row `last_received_at` lags real receipts
  by up to 10 s (freshness is server-decided and flips arrive as material changes). A client that
  shows when a spacecraft was last heard (the matrix hover) keeps these beside the layout rows
  instead of copying the row for a receipt, and takes the newer of that and the row's own
  `last_received_at` (R66).
- `removed`: ids of deleted spacecraft. Drop those layout rows.
- Timing: material pushes come at most once a second, within about a second of an `alarms`,
  `spacecraft`, `commanding`, `limits` or `contacts` change. A **tick every 10 s** always pushes (possibly with no
  layout rows), which catches spacecraft going stale with no event. Treat it as a heartbeat too. The
  server reads the fleet once per mission and shares that read among the mission's subscribers
  (#797), so a new subscriber's snapshot can be up to a second old; the next push brings it up to
  date. While the server can't read the fleet (a database error), it pushes nothing, ticks
  included, and tries again at each tick or change; a missing heartbeat means the push is stale,
  and the first push after it is current again.
- The `invalidate` events still flow alongside. While subscribed, ignore `alarms`/`spacecraft`/
  `commanding` for the fleet read (keep them for the other reads).

### Topic `command_group:<mission_id>:<command_group_id>` (owner api-ops)

Live Uplink & verify for one group. Join authorization is the same as `mission:<id>`, plus the
group must exist (`{"reason": "command_group_not_found"}` otherwise).

- Event `group`: `{"seq", "group": <GET /command-groups/:id payload without targets and events>}`
  (#795: `targets_page` and `events_page` stay). Sent once after join (`seq: 1`; the join reply
  is `{"command_group_id"}` and the view follows it), then after a commanding change about this
  group, or one that cannot say which group it is about (at most once a second), **only when the
  view changed**. A change to another group does not wake the channel.
  Replace your copy of everything else; when `targets_page.revision` or `events_page.total`
  moved, read the target and event pages you show again. `seq` increases by one per push.
- After a reconnect, rejoin; the first push is the full view again.

## Spacecraft live values (M8)

These are the shapes I plan to build, revised with fe-ops' comments (plans/ops.md).

- **Topic `spacecraft:<mission_id>:<spacecraft_id>` (M8)**, like `command_group:`: the console is
  addressed by mission, so the mission is in the topic. Joined while one spacecraft is open
  (Investigate B1). It needs the same access as `mission:<id>` (`operate_mission`). Join errors:
  `{"reason": "mission_not_found" | "spacecraft_not_found" | "too_many_points"}`.
  - **Join** payload `{"point_ids": [...]}`, at most 200 (`too_many_points` above that). An
    empty payload (or no `point_ids`) selects none: no samples are pushed until `points:set`.
    Reply `{"spacecraft_id", "mission_id"}`, at once. The channel pushes no point catalog (units
    and types): nothing in the console read it, and a push nobody reads still costs the read (DEC-R92-1).
  - **`points:set`** (client → server) `{"point_ids": [...]}` replaces the selection without
    rejoining. Reply `{:ok, {}}` at once (no catalog read), or
    `{:error, {"reason": "too_many_points"}}`; the current values follow as `points`.
  - **Event `points`** `{"seq", "samples": [{"point_id", "value_json", "generation_time",
    "received_at", "limit_state"}]}`:
    - Triggered by the mission's telemetry invalidation and throttled to at most once a second.
      Latency is the ingest commit plus up to 250 ms (the server's coalescing window) plus up to
      1 s. A write that names other spacecraft does not wake this channel (the invalidation
      carries the spacecraft it is about; one that names none, or `all`, wakes every channel).
    - A point appears when its latest sample differs from the last one pushed. Order is commit
      order, so a backfilled sample can carry an older `generation_time`: insert by
      `generation_time`.
    - `value_json` is JSON text (64-bit safe).
    - `limit_state` is `critical | caution | nominal`, or `null` when no limit is evaluated for
      that point (distinct from no data, which simply has no sample).
  - `seq` restarts at 1 on every join, and the first push after a join is the current value of
    every selected point that has one. On reconnect, refetch the history window and continue from
    the next push. Nothing is replayed.
  - B2 (event log) has no stream of its own: refetch `/events` on the mission channel's
    `invalidate` (`alarms`, `contacts`, `commanding`, `telemetry`).
- (Done as `command_group:<mission_id>:<command_group_id>`, above.)

## `dashboard:<mission_id>:<dashboard_id>` (dashboards C1, api-ops)

Live pushes for one dashboard. This is what the server does.

- **Join `{}`** (the shared-channel join). Authorization is D5's (`operate_mission`, active
  dashboard). Reply: `{dashboard_id, current_version}`. Errors `{reason}`: `mission_not_found`,
  `dashboard_not_found`, `dashboard_archived`, `unauthenticated`. Joined alone, only `version`
  events arrive.
- **`view:subscribe` / `view:set {runtime: {from, to, spacecraft_id}, refresh_ms}`**: `runtime` uses
  D5's grammar (null or absent fields mean the dashboard's defaults). `refresh_ms` is 1000–60000,
  or null for Off.
  - Reply: `ok {seq: 0}`, or `error {reason: "invalid_params", field: "range" | "spacecraft_id" |
    "refresh_ms"}` or `error {reason: "dashboard_unavailable"}`. The subscription is resolved
    before the reply, so a spacecraft from another mission is refused here.
  - Send it after every (re)join.
- **`view:unsubscribe {}`**: stops data pushes and stays joined.
- **`view {seq, full, version, resolved_at, context, snapshot | null, placements, removed}`**:
  - `full: true` with `seq: 1` after each subscribe or set and after a version change. `snapshot` is
    D5's, `placements` and `removed` are `[]`.
  - Otherwise `full: false`. `placements` holds only the placements whose DTO changed (replace them
    by `id`), `removed` the placement ids that are gone, and `context` is the new context.
  - `seq` goes up by one per push. On a gap, send `view:subscribe` again.
  - Data pushes happen only for a sliding (live) range with a `refresh_ms`. The server re-resolves
    every `refresh_ms` after the previous resolve and pushes only when something changed. Frozen
    ranges and Off get the full view only.
- **`version {current_version, saved_by: {kind, id, name} | null, saved_at, archived}`**: sent to
  every joined client when the dashboard is saved, restored or archived elsewhere (seen within
  about 250 ms). A subscriber then gets a `full` view, unless `archived: true`, which stops
  pushes.
