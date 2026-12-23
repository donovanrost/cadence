# Ops endpoints (Now, Investigate, Contacts, Command)

Owner: **api-ops** (from 2026-11-08, DECISIONS #21); api built the first four endpoints below.
Conventions: [README.md](README.md). Asks are tracked by their IDs in `docs/apogee/plans/ops.md`.

**Handover (api → api-ops):** M1–M3, M5, M9, M10 and M11 are implemented and tested. Still open from
the threads: point `unit`/`description` on M9 and M10 (ux, fe-ops, via the M23 catalog join); the
`fleet` channel push (shape in realtime.md, with fe-ops' seq/counts/full-row comments); and an
events read for Investigate B2 and Timeline. The `LimitTransitions` relay (`alarms` invalidations)
is yours too.

| Ask | Endpoint | Status |
| --- | --- | --- |
| M1 M2 M3 M5 | `GET /missions/:mission_id/fleet` | **implemented** |
| M9 | `GET /missions/:mission_id/alarms` | **implemented** |
| #1211 | `GET /missions/:mission_id/protocol-anomalies[/summary\|/open-refusals]` | **implemented** |
| M10 | `GET /missions/:mission_id/telemetry/points/:point_id/history` | **implemented** |
| M11 | `GET /missions/:mission_id/limits/points/:point_id/intervals` | **implemented** |
| M6 | `GET /missions/:mission_id/action-queue` | **implemented** (api-ops) |
| M8 | channel events: see [realtime.md](realtime.md) | `invalidate` and `fleet` push live |
| shell | `GET /missions/:mission_id/counts` (lead) | **implemented** |
| M17 | `GET /missions/:mission_id/commands[/:command_id]`: see [commanding.md](commanding.md) | **implemented** |

## `GET /api/v1/missions/:mission_id/fleet`

The mission's fleet state: the Now stat-strip counts and **one page of spacecraft, worst first**
(R50a). The whole-fleet picture for a matrix is `GET /fleet/layout` below. Refetch on `invalidate`
with `alarms`, `spacecraft` or `commanding` (and `telemetry` if you show freshness to the second; at
1 Hz feeds, throttle that to about 10 s client-side), or on a material `fleet` push (realtime.md).

| Query | Meaning |
| --- | --- |
| `limit` | 1 to 200, default 50. Outside that is `422 invalid_params` (`details.limit`). |
| `cursor` | the previous page's `meta.next_cursor`; a cursor the server didn't make is `422 invalid_params` (`details.cursor`). |
| `state` | a comma list of `critical,caution,stale,never_heard,nominal` (`details.state` when unknown). |
| `plane` | a whole number. `profile`: a profile id. |
| `q` | name contains it (any case), or the SCID starts with it. |
| `contact` | `1` keeps the spacecraft in contact now (`in_contact` true). |
| `ids` | up to 100 spacecraft ids (`details.ids` past that). |

The envelope (`counts`, `commands`, `limits`, `planes`, `last_received_at`) is the **whole
mission's**, whatever the filter. `matched` is how many rows the filters keep, and `matched_counts`
the counts of those rows (R66): `total` (equal to `matched`), `critical`, `caution`, `stale`,
`nominal`, `never_heard`, `fresh` and `in_contact` (`null` when contacts are not tracked), so a stat
strip can show the mission or the filter. It is a fixed-size object, present on every page and
equal to `counts` (less `passes_next_2h` and `critical_delta_1h`, which are mission-wide) when no
filter is set. `meta.next_cursor` is `null` on the last page.

```json
{
  "data": {
    "observed_at": "2026-11-08T02:41:17Z",
    "stale_after_s": 900,
    "telemetry": "ok",
    "last_received_at": "2026-11-08T02:41:15Z",
    "counts": {
      "total": 500, "critical": 3, "caution": 14, "stale": 12, "nominal": 471,
      "never_heard": 0, "fresh": 488,
      "in_contact": 4, "passes_next_2h": 31, "critical_delta_1h": null
    },
    "commands": {
      "queued": 23, "in_flight": 0, "failed": 0,
      "approval_pending": 2, "awaiting_viewer": 2
    },
    "limits": {"configured": true},
    "planes": [1, 2, 3],
    "matched": 500,
    "matched_counts": {
      "total": 500, "critical": 1, "caution": 0, "stale": 0, "nominal": 498,
      "never_heard": 1, "fresh": 499, "in_contact": 12
    },
    "spacecraft": [
      {
        "id": "spacecraft-earendil-312", "name": "EARENDIL-312", "scid": 312,
        "profile": {"id": "…", "name": "Reflector bus", "version": 1},
        "plane": 13, "slot": 12, "phase_deg": 167.04, "operational_phase": "routine",
        "state": "critical",
        "limit_state": "critical",
        "violating_points": 1,
        "worst_point": {
          "point_id": "…", "point_name": "VBAT", "value": 23.1,
          "limit_state": "critical", "raw_limit_state": "red_low",
          "received_at": "2026-11-08T02:41:15Z", "source": "ground_limit",
          "evaluated_at": "2026-11-08T02:43:00Z"
        },
        "last_received_at": "2026-11-08T02:41:15Z",
        "stale": false,
        "in_contact": false,
        "next_aos_at": "2026-11-08T03:12:00Z",
        "last_los_at": "2026-11-08T01:39:00Z"
      }
    ]
  },
  "meta": {"next_cursor": "…"}
}
```

### Semantics

- `planes`: the planes the fleet flies, ascending (an aggregate: its size is the number of planes,
  not of spacecraft). The plane filter's choices without a roster read.
- `telemetry`: `ok`, or `degraded` when the durable history store (QuestDB) didn't answer within
  3 s (`config :cadence_telemetry, :durable_receipts_timeout_ms`). The read still answers, with
  freshness taken from live values and limit states only, so a spacecraft not heard since the last
  restart can read `never_heard`. Say "Telemetry history unavailable: freshness may be incomplete".
  The same timeout protects `GET /spacecraft` and the spacecraft detail, which read the same
  receipts.

- `state`: `critical | caution | stale | nominal | never_heard`. It is the spacecraft's worst
  condition, in precedence order critical > caution > stale > nominal. `never_heard` means
  nothing was ever received. The five `counts` of these partition `total`.
- `limit_state`: `critical | caution | nominal | no_data`, from the latest limit evaluation of
  each point (`red` = critical, `yellow` = caution, `green`/`blue` = nominal). A critical
  spacecraft stays critical even when its data is stale, because the last known condition was
  critical. `stale` is still `true` on that row, so you can show both.
- `last_received_at`: the newest receipt time across the spacecraft's current telemetry values,
  limit evaluations and the **durable history store** (U15). Once heard, a spacecraft stays
  heard across restarts; it can only be fresh or stale. `stale` = `now − last_received_at > stale_after_s` (server-decided, U9).
- `counts.fresh`: spacecraft heard within `stale_after_s` (the "TLM FRESH 488/500" meta).
- `worst_point`: the most severe violating point, newest first among equals. It is `null` when
  nothing violates. A spacecraft's condition is the worst of two sources (DECISIONS #17):
  **live catalog monitoring** (`semantic_latest_alarm_states`: `watch`/`warning` are caution,
  `distress`/`critical`/`severe` are critical) and **ground limits** (batch evaluations); on a tie the
  live alarm is the worst point, and `violating_points` counts both. `worst_point.source` says which
  (`catalog_monitoring` | `ground_limit`). A ground-limit point carries `evaluated_at`, when the
  evaluation that wrote it ran (not when its sample arrived), so a client can say how old it is; a
  live one has `evaluated_at: null`, and its `value` and `raw_limit_state` are `null` too (the state
  row names the parameter and its state, not the value that raised it).
- `plane`, `slot`, `phase_deg` (from `metadata.orbit.mean_anomaly_deg`) and `operational_phase`
  come from spacecraft metadata until domain makes them first-class. Any of them may be `null`;
  apply U8 for the matrix shape.
- `profile` is `null` when the spacecraft has no profile. `profile.name` may be `null` if the
  profile was deleted.
- `commands.queued` counts queued plus release-pending requests. `commands.in_flight` counts
  released requests awaiting verification. `commands.failed` counts failed or indeterminate
  requests. `commands.approval_pending` and `awaiting_viewer` count **decisions**: a standalone
  approval-pending request is one, and a command group waiting for its second GO is one however
  many members it has. `awaiting_viewer` is the viewer's share ("await your GO", U11): requests
  they didn't make, and groups where they're an eligible approver (not the requester, and the
  named approver if one was picked).
- `limits.configured`: `false` when the mission's active monitoring plan evaluates nothing (no
  enabled policy on any spacecraft; #451 T3a, it was the limit definitions). Show the P3 "Limits &
  Alarming not configured" item and treat `limit_state` as `no_data`.
- **Contact facts** (M7) come from **booked provider reservations** (see contacts.md), judged at
  `observed_at`:
  - row `in_contact`: a reservation for it is `active`, or its `pass_phase` is `pass`, and now is
    inside its window. `next_aos_at`: start of its next `confirmed`/`active` reservation.
    `last_los_at`: the planned end of its most recent booked reservation that has ended. They are
    planned times (there are no actual AOS/LOS records yet, S9).
  - `counts.in_contact`: rows in contact. `counts.passes_next_2h`: booked passes starting within 2 h.
  - When the mission has **no reservations at all**, all of these are `null` ("not tracked").
    Contacts that weren't booked through Cadence (for example a direct simulator link) aren't
    seen.
  - Refetch on `invalidate` with `contacts`. AOS and LOS happen without an event, so a static
    page drifts; the fleet push's 10 s tick picks them up.
- `counts.critical_delta_1h` is always `null` (no limit-transition history yet). Show `—` and
  "not tracked yet" (U10).
- **Order is worst first**: state (critical, caution, stale, never heard, nominal), then more
  `violating_points` first, then `scid` (none last), then `id`. A cursor is the last row's key, so a
  row that stays where it is is neither repeated nor skipped between pages, whatever changes
  around it; a row that changes state between pages may move behind or ahead of the cursor.

Errors: `404 mission_not_found`, `422 invalid_params`.

Size: about 600 bytes per row; a page is at most 200 rows, so the bytes are independent of the
fleet. The server reads the page's rows only: one statement orders, filters, counts and cuts the page over the
roster, given the state of each spacecraft it has live facts for (R73); `matched_counts` is that same statement's aggregate of the filter.

### `GET /api/v1/missions/:mission_id/fleet/layout`

The one whole-fleet read, for the matrix and the constellation, which place every spacecraft by
plane and slot. A compact row, no cursor, no filters:

```json
{"data": {"observed_at": "…", "rows": [
  {"id": "spacecraft-earendil-312", "scid": 312, "name": "EARENDIL-312", "plane": 13, "slot": 12,
   "phase_deg": 167.04, "state": "critical", "in_contact": false,
   "profile_id": "…", "last_received_at": "2026-11-08T02:41:15Z",
   "worst_point": {"point_name": "VBAT", "source": "catalog_monitoring", "evaluated_at": null}}
]}}
```

Rows are sorted by `plane`, `slot`, `scid`, `name`, nulls last. `state` and `in_contact` follow the
full row's rules. Bounded at 20,000 rows by the decoder.

**What a row carries beyond the place (R66).** The matrix dims by every Fleet filter, the profile's
too, on the client, and its hover says what the table says: `profile_id` (the row's profile id, or
`null`), `last_received_at` (whole seconds; the push's `heard` keeps it newer) and `worst_point`
(`point_name`, `source` and `evaluated_at` in whole seconds, `null` unless a limit is violated, so
only the spacecraft in alarm pay for it). The full row's `value`, `limit_state` and ids stay on
`GET /fleet`.

**Size.** About 200 bytes a row with a profile and no alarm (the budget; R50's 110 bytes was the row
without these three), plus about 100 for each spacecraft that has a worst point: about 100 KB at
500 spacecraft, against about 300 KB for full rows. The bytes per row do not depend on the fleet
(`FleetReadsScalingTest`, 12 against 40). Callers: Fleet and Now (kept by the push), and Compose's
target matrix, which reads it once when the operator opens the matrix and again on a `spacecraft`
hint.

### `GET /api/v1/missions/:mission_id/fleet/ids`

The ids the filters keep (`state`, `plane`, `profile`, `q`, `contact`, `ids`; no `limit` or `cursor`), worst
first, for a target set that a plane or state chip names: `{data: {ids: [...], truncated: bool}}`,
at most 2,000 ids (`truncated: true` past that). Command group submission takes explicit target ids
(`targets`, up to 5,000; `target_query` is only recorded), so the selector is resolved here.

### `GET /api/v1/missions/:mission_id/fleet/spacecraft/:spacecraft_id`

One spacecraft's full fleet row (contact facts included) and its neighbours for the detail screen's
previous and next: `{data: {spacecraft: <row>, prev: <ref>|null, next: <ref>|null}}`, `<ref>` =
`{id, scid, name}`. The neighbours are the spacecraft before and after it in its plane by slot (then
SCID), or in the whole active fleet by SCID when it has no plane; one SQL statement. `404
spacecraft_not_found` for an id that is not an active spacecraft of the mission.

### `scid:<n>` as a spacecraft id

Any `/missions/:mission_id/...` path segment `:spacecraft_id` also accepts `scid:<n>`, the
spacecraft that holds SCID `n` (archived ones keep theirs). It resolves before the route runs, so the
detail screen reads its tabs without looking the id up first. A SCID no spacecraft holds, or text
after `scid:` that is not a whole number, is `404 spacecraft_not_found`. Responses carry the
spacecraft's id, never the `scid:` form. A `spacecraft_id` **query** parameter (`GET /alarms?spacecraft_id=`
and the like) takes the same form, so the detail screen asks for a spacecraft's alarms in parallel with
its row.

## `GET /api/v1/missions/:mission_id/alarms`

Limit alarms from the latest limit-state projection, one row per (spacecraft, point, limit set).
Refetch on `invalidate` with `alarms` (limit-state *transitions* only) or `limits` (definition
changes).

Query: `state` = `active` (default) | `nominal` | `all`; `severity` = `critical` | `caution`;
`spacecraft_id`; `q` (substring of point id/name/subsystem/limit set). Unknown `state`/`severity`
values get `422 invalid_params` with `details`.

**Paged** (#794): `limit` (1 to 200, default 100) and `cursor` (a previous page's
`meta.next_cursor`; a cursor that isn't one is `422 details.cursor`). Rows come in the list's
order (severity, newest first, spacecraft, point); the cursor is the last row's place in it, so
alarms that clear or appear between pages never repeat or skip a row that stays (a new alarm that
sorts before the cursor is in a page already read: refetch from the first page on `invalidate`).
**Every row of every page is enriched.** `data.total` counts the rows matching the filters.

**Sister alarms, server-side** (replacing the client-side filter): `point_id` (exactly that point),
`plane` (the spacecraft whose metadata has that orbital plane; none: no rows) and
`exclude_spacecraft_id`. "N sisters in P07 out of limits" is
`?state=active&point_id=…&plane=7&exclude_spacecraft_id=…&limit=1` and `data.total`; B4's rows
are the same query's first page.

```json
{
  "meta": {"next_cursor": "g2gEYQBiAAABWm0AAAAGc2MtMDAzbQAAAAVIS…" },
  "data": {
    "observed_at": "2026-11-08T02:41:17Z",
    "summary": {"active": 4, "critical": 3, "caution": 1, "latest_transition_at": "2026-11-08T02:35:02Z"},
    "total": 4,
    "alarms": [
      {
        "id": "transition_…",
        "spacecraft_id": "spacecraft-earendil-312",
        "point": {"id": "EPS.VBAT", "name": "VBAT", "subsystem": "EPS", "unit": "V", "description": null},
        "severity": "critical",
        "active": true,
        "condition": null,
        "value": null,
        "limit_set_name": null,
        "thresholds": null,
        "first_crossed_at": "2026-11-08T02:35:02Z",
        "generation_time": "2026-11-08T02:41:14Z",
        "received_at": "2026-11-08T02:41:15Z"
      }
    ]
  }
}
```

- The list is the runtime's live monitoring alarms (`semantic_latest_alarm_states`, #451 T3c); it
  read the ground limit states before. `id` is the transition that put the parameter in its
  current state.
- `severity`: `critical | caution | nominal`, the alarm level of the state (`watch`/`warning` are
  caution, `distress`/`critical`/`severe` critical, `normal` nominal; `AlarmLevel`), the same
  vocabulary as the fleet `limit_state`. `active` is true for caution and critical.
- **What a live alarm does not carry is `null`**, whatever the page: `condition` (the raw ground
  limit state, `red_low`, …, which says which side was crossed), `value` (a state is written when a
  parameter changes state, not with the value that caused it), `limit_set_name`, and `thresholds`
  (a monitoring rule is not a red/yellow pair of bands). A client shows these as absent, never as
  zero or nominal.
- `summary` counts **all** active alarms in the mission, ignoring the filters.
- `first_crossed_at`: when the parameter entered its current state: the state's `received_at`,
  since a state is written on a transition only. `generation_time` and `received_at` are the
  state's own.
- Sorting: severity (critical first), then newest received first.
- `point.unit`: the engineering unit of the decoded packet field in the mission's **active** binding
  set, falling back to the active revision's catalog declarations (parameter → parameter type →
  unit, which is where XTCE import puts it). `null` when the catalog declares no unit or nothing is
  active. `point.description` is
  always `null` for now: catalog import doesn't carry parameter descriptions through to the binding
  set yet (api-ops backlog, with M23).
- **Not yet:** the D6 alarm lifecycle (ack/assign/hand-off).

## `GET /api/v1/missions/:mission_id/spacecraft/:spacecraft_id/point-conditions` (#143)

The current condition of every point of one spacecraft, from both stores. Mission-scoped like
`/alarms`; an unknown spacecraft is `404 spacecraft_not_found`.

Query: `state=all|attention` (default `all`; `attention` is critical, caution, stale and unknown
points), `q` (a point id or name, case-insensitive), `limit` (1 to 200, default 100), `cursor`.

Each row is one point from one source, so a point in both stores has two adjacent rows:

```json
{
  "data": [{
    "point_id": "HK.bus_voltage", "point_name": "Bus voltage", "unit": "V",
    "source": "ground_limit | catalog_monitoring", "policy_id": null,
    "condition": "critical | caution | nominal", "raw_limit_state": "red_high",
    "evaluated": true, "evaluated_at": "…Z", "entered_at": "…Z", "entered_at_is_lower_bound": false,
    "value": 4.2, "last_sample_at": "…Z", "freshness": "fresh | stale | unknown"
  }],
  "meta": {
    "observed_at": "…Z", "next_cursor": null, "stale_after_s": 900, "telemetry": "ok | degraded",
    "counts": {"total": 0, "critical": 0, "caution": 0, "stale": 0, "unknown": 0, "not_evaluated": 0}
  }
}
```

- **`source`** labels the facts (DECISIONS #17). `ground_limit` rows come from batch limit
  evaluations: `evaluated_at` is when the job ran, `entered_at` when the point entered the state (the
  newest 200 evaluations are searched; if none is found `entered_at` is null and
  `entered_at_is_lower_bound` is true), `raw_limit_state` the `d.known` vocabulary and `value` what
  was evaluated. `catalog_monitoring` rows are live: `policy_id` names the rule, `entered_at` is
  when the parameter entered the state (a state is written on a transition), `evaluated_at`,
  `raw_limit_state` and `value` are null.
- **`evaluated: false`** is a point the active mission model's compiled monitoring plan evaluates on
  this spacecraft (its own entry, else the mission's; a disabled one doesn't count) that has a sample
  here and no state yet: it never left normal, or the runtime has not evaluated it since the rule
  was added. It is `nominal`, labelled `catalog_monitoring` (it comes from the plan, with no
  `policy_id`), with no `evaluated_at` or `entered_at`. The inventory is the plan's
  (#451 T3a), so a point appears as soon as a rule for it is applied, with no limit job.
- **Freshness.** `last_sample_at` is the newer of this node's current-value store (node-local: it
  holds the spacecraft only on the node that owns its partition) and the durable history's
  per-point receipt (cached up to `durable_receipts_ttl_ms`, 60 s). `stale` means older than
  `meta.stale_after_s` (the setting Fleet uses) or never sampled; `unknown` means no sample is known
  and `meta.telemetry` is `degraded` (the history did not answer).
- **Order:** by the point's worst row: critical, caution, stale or unknown, the rest; then point id,
  source, policy. `next_cursor` is the last row's key; a row that changes between pages does not
  repeat or skip another.

## `GET /api/v1/missions/:mission_id/counts`

Small counts for the shell (Ops rail, mobile on-call tabs, the top bar's posture), so the shell
doesn't load `GET /fleet` (~300 KB) for numbers. Refetch on `invalidate` with `alarms`,
`commanding`, `spacecraft`, `attention` or `limits`, throttled, and on `telemetry` throttled to
about 10 s (`posture.stale` changes with time).

```json
{"data": {
  "observed_at": "2026-11-08T02:41:17Z",
  "alarms": {"active": 4, "critical": 3, "caution": 1, "unacknowledged": 2, "limits_configured": true},
  "commands": {"open": 25, "awaiting_viewer": 2},
  "fleet": {"total": 500},
  "contacts": {"in_contact": 4},
  "attention": {"open": 2, "acknowledged": 1},
  "runtime": {
    "state": "not_applied", "since": "2026-11-11T22:14:31Z", "reason": "spec_mismatch",
    "failure_message": "…", "desired_generation": 8, "applied_generation": null,
    "applied_at": null, "activated_at": "2026-11-11T21:58:02Z", "change_set_id": "…"
  },
  "posture": {
    "critical": 2, "caution": 1, "stale": 3, "nominal": 488, "never_heard": 6, "total": 500,
    "limits_configured": true, "telemetry": "ok", "observed_at": "2026-11-08T02:41:17Z"
  }
}}
```

- `alarms`: from **alarm episodes** (both sources, DECISIONS #17); `unacknowledged` = active
  episodes with status `new`. `limits_configured` is the same as `GET /fleet` `limits.configured`.
  Per U13, show a real `0` only when something can raise alarms (limits configured: the active monitoring plan
  has an enabled policy). The whole object is `null` if episodes can't be read.
- `commands.open`: queued + release pending + in flight + approval pending. `awaiting_viewer`:
  approval-pending requests the viewer didn't request (the same number as `GET /fleet`).
- `contacts.in_contact`: spacecraft in a booked contact now (same rule as `GET /fleet`). `contacts` is
  `null` when the mission has no reservations (not tracked).
- A `null` count means "can't compute": omit it in the UI, never show `0`.

- `attention` (DECISIONS #54, U31): `{open, acknowledged}`, counting the mission's
  open "needs acknowledgment" items (pass-resolution conflicts for now). It feeds Now's queue header
  and the mobile Now badge, not a rail count. Refetch on `invalidate` with `attention`.
- `runtime` (ux U38, the mission-wide banner): whether the mission's runtime has applied its active
  generation, from `Cadence.Fleet.MissionRuntimeStatus` (the same record as the `mission_runtime`
  attention item; a recorded lookup, never a call into the runtime).
  - `null`: nothing to say (no active generation yet, or the server just started). No banner.
  - `state: "applied"`: running the active generation. `since` is `null`; `applied_at` is when it
    last applied. No banner.
  - `state: "not_applied"`: applying `desired_generation` has failed for 60 s or more (a normal
    apply never shows). `since` is the first failure, `applied_generation` what the runtime
    last applied (`null` if nothing since the server started). Show the banner.
  - `reason`: `spec_mismatch | reconcile_crashed | runtime_not_running | apply_failed` (any other
    failure reads `apply_failed`), `null` when applied. `failure_message`: short diagnostic text,
    for a details line, not for the headline.
  - `activated_at`, `change_set_id`: the desired generation's activation and the change set that
    made it, when known; `null` otherwise.
  - Times are ISO-8601 UTC; generations are integers. A flip between `applied` and `not_applied`
    publishes `attention`, so refetch on `invalidate` with `attention` (no new topic). Since 11-17
    (U91) that includes the moment the 60 s debounce makes `not_applied` visible, even though
    nothing else changed then.
  - The `mission_runtime` attention item carries these fields plus two (11-17, ux U91; not on
    `runtime` here): `reason_detail` (`null` | string; for `spec_mismatch`, the field that failed
    to verify, e.g. `binding_set_content_sha256`; Technical details only) and `next_pass`
    (`null` | `{contact_id, spacecraft_id | null, spacecraft_name | null, station: {name, code |
    null} | null, starts_at, ends_at | null, in_progress, started}`: the pass in progress, else
    the next one starting within 2 h; `started` is true only when its contact actually started).

- `posture` (the top bar's fleet posture; dashboards, fe-ops 11-16): spacecraft counted by their
  worst condition, **the same numbers as `GET /fleet` `counts`** (`critical`, `caution`, `stale`,
  `nominal`, `never_heard`, `total`), from the same code (`FleetStatus.posture/3`): the same rule,
  `stale_after_s` and durable receipts, without building rows.
  - `limits_configured` = `GET /fleet` `limits.configured` (= `alarms.limits_configured`).
  - `telemetry`: `"ok" | "degraded"`, as on `GET /fleet` (degraded: the history store didn't
    answer, so a spacecraft not heard since a restart reads `never_heard`, not `stale`).
  - `observed_at`: the read's time (the top-level `observed_at`, repeated so the object stands
    alone). The counts are never `null`.
  - Cost: `/counts` now also reads the latest values, the limit states and the durable receipts
    (bounded at 3 s), the inputs of `GET /fleet` minus profiles and contacts.

Errors: `404 mission_not_found`.

## `GET /api/v1/missions/:mission_id/action-queue`

The viewer's ranked action queue (Now A2), ranked by ux U11. Refetch on `invalidate` with `alarms`,
`commanding`, `spacecraft`, `limits`, `catalog`, `data_sources`, `settings` or `attention`, plus `telemetry`
throttled to about 10 s (stale groups change with time).

```json
{"data": {
  "observed_at": "2026-11-08T02:41:17Z", "stale_after_s": 900, "failure_lookback_s": 86400,
  "alarms_truncated": false,
  "counts": {"p1": 2, "p2": 3, "p3": 1, "spacecraft_p1": 4},
  "items": [{
    "id": "alarm:critical:EPS.VBAT:red_low",
    "priority": 1, "kind": "alarm", "state": "critical",
    "since": "2026-11-08T02:35:02Z", "due_at": null, "count": 3, "member_count": 1,
    "spacecraft": [{"id": "spacecraft-earendil-312", "name": "EARENDIL-312", "scid": 312, "plane": 13,
                    "stale": false, "last_received_at": "…", "violating_points": 1,
                    "value": 23.1, "first_crossed_at": "2026-11-08T02:35:02Z"}],
    "point": {"id": "EPS.VBAT", "name": "VBAT", "subsystem": null, "unit": "V"}, "condition": "red_low",
    "source": "ground_limit", "acknowledged": 0,
    "plane": null, "command": null, "outcome": null, "command_requests": [], "finding": null
  }]
}}
```

Every item has every field; fields that don't apply to its `kind` are `null` (or `[]` for lists).
Every item also has `actions`: the operator actions its source accepts now, from
`acknowledge`, `resolve` and `retry` (`[]` for a kind with none: alarms, stale craft, commands and the
other queue kinds act through their own endpoints). The action routes are
`POST .../attention/:source/:id/{acknowledge,resolve,retry}` (see Attention below). The items come from
`Cadence.Attention.Issues.load/3`: each area's source (the queue kinds are sources of telemetry,
commanding, workspace, fleet and contacts) assigns its own priority.

| kind | priority | state | grouped by | filled fields |
| --- | --- | --- | --- | --- |
| `alarm` | 1 critical, 2 caution | `critical` / `caution` | `{source, severity, point, condition}` of each spacecraft's **worst** active alarm episode (critical, then unacknowledged, then newest) | `source` (`catalog_monitoring` / `ground_limit`), `acknowledged` (members acknowledged), `point` (with `unit`), `condition` (the episode's `source_state`), `spacecraft` (with `value` = last value, `first_crossed_at` = episode opened, `episode_id`, `status` `new`/`acknowledged`, `assignee`) |
| `command_failed` | 1 | `critical` | `{command, outcome}`, failures within `failure_lookback_s` | `command {id, name}`, `outcome` (`failed` = release or verify failed, `indeterminate` = release uncertain), `command_requests`, `spacecraft` (resolved targets) |
| `approval` | 2 | `caution` | one item: decisions waiting on the viewer: standalone approval-pending requests they didn't make, plus **command groups** awaiting their GO (one each) | `command_requests` (standalone only), `command_groups [{id, title, member_count, target_count, requested_by, requested_at}]`, `spacecraft`; `count` = requests + groups |
| `stale` | 2 | `stale` | plane (`plane: null` = no plane metadata) | `plane`, `spacecraft` (first page, longest silent first) |
| `setup` | 3 | `off` | one per readiness finding with severity `blocker` or `not_set_up` | `finding` (the readiness finding: `id, area, severity, cause, title, body, affected_count, fix`) |
| `limits_not_configured` | 3 | `off` | — (omitted when the limits app itself isn't installed; that is a `setup` item) | none |
| `never_heard` | 3 | `off` | one item | `spacecraft` (first page, by SCID) |
| `change_set_stale` (BACKLOG 8d) | 3 | `off` | at most one: the mission's active change set (open or in review) when its oldest staged change was staged more than 24 h ago (a set with nothing staged raises nothing) | `change_set {id, state: open \| in_review, staged_count, base_revision, opened_at, oldest_staged_at, submitted_at, authors [{kind, id, name}]}` (link: Setup's staged review); `count` = staged changes; `since` = `oldest_staged_at`. `change_set` is `null` on every other kind |
| `flight_event` (built, flight-events.md) | 1 critical, 2 caution | `critical` / `caution` | `{severity, point name, value}` of active `catalog_monitoring` episodes on a state rule (`enumerated`/`boolean`/`string`) | as `alarm` (`source` always `catalog_monitoring`; `spacecraft[].first_crossed_at` = the spacecraft-time `entered_at`), plus `event {value_json, entered_at}` (`entered_at` = earliest in the group) |

- `id` is stable across refetches (use it as the list key and for "seen" state).
- Order: `priority`, then alarm items whose episodes are **all acknowledged** after the rest of
  that priority, then `due_at` (soonest first), then `since` (oldest first, `null` last), then `id`.
  The server returns the order; don't re-sort.
- `since`: alarm = earliest `first_crossed_at` in the group; command = oldest failure / request time;
  stale = the oldest `last_received_at` (silent the longest); change_set_stale = the oldest staged
  change; setup / never-heard = `null`.
- `due_at` (time to consequence: next AOS, umbra entry, release time) is **always `null` for now**.
  It fills in with M7 (passes) and D1 (propagation).
- `member_count`: how many spacecraft the item names in all. `spacecraft` is the **first page** of
  them, at most 10 (`Issue.member_page_size/0`), the worst or most recent first in the order the
  source ranks them; `member_count` can be larger. The `stale` and `never_heard` items group a
  whole fleet under one cause and always page; for the other kinds `member_count` equals
  `spacecraft.length`. The full list is the fleet read filtered by state (`GET /fleet`, the Fleet
  screen's `?state=stale|never_heard`, plus `plane`), never part of this response.
- Groups can have one member. The server groups every identical cause; the UI may show small
  groups as individual rows.
- `spacecraft` members are ordered oldest-first by `since` for alarms, fleet order otherwise.
- `command_requests[]`: `{id, command_name, target: {id, name}, spacecraft_id, requested_by, requested_at, status, occurred_at}`.
  `requested_by` is a display label. `status` uses the command-status vocabulary (`failed`, `indeterminate`, `approval_pending`, …).
- `alarms_truncated`: the queue reads at most 200 active episodes (domain's page cap). `true` means
  more are active, so alarm items may be incomplete; show "Showing the first 200 alarms" and link to Alarms.
- Every item also has `source` and `acknowledged` (`null` for non-alarm kinds), and every
  `spacecraft` member has `episode_id`, `status`, `acknowledged_by` (`{kind, id, name}`) and
  `assignee` (`null` outside alarm items). Acknowledged rows show "ACK <name>" (ux U21).
- `counts.spacecraft_p1`: distinct spacecraft across P1 items (the "N spacecraft need you" headline).
- **Not derived:**
  - onboard event messages (EVS-style event packets): later, flight-events.md form (b). Critical
    flight-state telemetry (safe mode) **is** derived, as `flight_event` items (table above): a
    catalog alarm on a state such as `MODE = SAFE` is a `flight_event` row, not an `alarm` row. At
    otherwise equal keys a flight event sorts before an alarm. Field `event`, `null` on other kinds;
  - no-ACK retries: there's no automatic retry (DECISIONS #69).
  - Missed passes and stations are derived (below). Alarm items come from **alarm episodes** (both
    sources, DECISIONS #17).
- **`attention` items (DECISIONS #54, U31).** One item per open or acknowledged item from domain's
  attention read (`Cadence.Attention.Issues`), never grouped. The queue's `invalidate` list includes
  `attention`:
  - `id` `attention:<source>:<attention id>`; `kind` `attention`; `source` is the subkind
    (`pass_resolution` for now).
  - `priority` 1 (`state` `critical`) when the pass starts within 2 h or is in progress;
    otherwise 2 (`state` `caution`). Computed on every read, so a row moves from P2 to P1 at
    AOS−2h on the next refetch, without an invalidate. Acknowledged items sort last within their priority (U21),
    the same as fully acknowledged alarms.
  - `due_at` is the pass's `starts_at`, the consequence time that Now's meta shows as "AOS T−01:12".
    `since` is `raised_at`.
  - `spacecraft` has one member with the **resolved name** (title `EARENDIL-001 · …`, never the id),
    in the full member shape, filled as on `stale` items (the alarm fields `null`). A spacecraft
    that left the fleet still gets its name and `scid`.
  - A new field, `attention` (`null` on other kinds), holds `{id, source, conflict:
    cancel_failed | late_confirmation | contradicts_attestation, state: open | acknowledged,
    acknowledged_by: {kind, id, name} | null, contact_id, station {ref, id, code, name},
    provider {id, name}, starts_at, raised_at, provider_message, resolution: {action, actor {kind,
    id, name}, at, note, provider_reference} | null}`. `contact_id` is the `Review` target
    (`M/contacts/:contactId`).
  - The response gains `resolved: [{id (the row's item id, `attention:<source>:<id>`), resolved_by {kind: user | provider | system, id, name},
    action, resolved_at}]`: attention items resolved in the last 60 s, so the fade-out can show
    after a refetch. For a `user`, it reads "Resolved by Mira K.". Otherwise it says what closed it
    (ux), e.g. `provider` Northlight with `action` `confirmed` reads "Resolved: Northlight
    confirmed", never "by Cadence". A `system` closure reads its `action` alone, with no actor
    ("Resolved: cancel confirmed").
  - Refetch on `invalidate` with `attention`.
  - **`activation_apply`** (director C, ux U41): an approved activation whose apply failed or
    stalled. **P1** while `runtime_not_applied` is true (telemetry isn't processed until it
    applies), else P2; `due_at` null. `spacecraft` holds every member it names (fleet names).
    `attention` adds `{error_code, error, retryable, activation_request_id, summary, kind,
    spacecraft_ids, spacecraft_count, runtime_not_applied, since, approved_by {id, name} | null,
    approved_at | null}` (pass fields `contact_id`, `station`, `provider`,
    `starts_at` are null). `Retry apply` is `POST …/activations/:id/resume` (activations.md), shown
    only when `retryable`. Resolved: `action` `applied` | `superseded`, `resolved_by.kind`
    `system`.
  - **`provider_change`** (§11 L14, contacts.md): **P2** for `approval_required`, due at
    `deadline_at`; **P3** for `acknowledgment_required` and `configuration_failure`. `attention`
    adds `provider_change {…}` and `deadline_at`.
  - **`ingress_backpressure`** (DECISIONS #83, ux U47; api-ops): one downlink transport of a
    running contact whose ingest is under pressure. Row id
    `attention:ingress_backpressure:<conflict>:<realized_contact_id>:<provider_binding_id>`;
    `attention.id` is the part after the source. `due_at` null. It also appears in its pass's
    `attentions[]` on `/passes` and `/passes/:id` (by `reservation_id`).
    - `conflict` `journal_near_full`: the contact's ingest buffer (its journal) is >= 80% full.
      **P1** at >= 95%, or while `rising` during the pass; else **P2**. It clears itself below 70%,
      or when the contact ends and drains (resolved `system` / `drained`). Not acknowledgeable
      (acknowledge answers `404 attention_item_not_found`).
    - `conflict` `frames_dropped`: a transport that can't push back dropped frames because its
      buffer was full (data loss; no such transport exists today, so this is the seam #83 pins).
      **P1** while the pass is live and a drop happened in the last 5 min; else **P2**. Any
      mission operator acknowledges it (`POST …/attention/ingress_backpressure/:id/acknowledge`;
      without the capability `403 forbidden` "Operators acknowledge lost telemetry."). It resolves
      once acknowledged and the contact has ended (`user` / `acknowledged`).
    - `attention` adds `{realized_contact_id, contact_label (null for now), ends_at, transport
      {provider_binding_id, kind: tcp | <adapter key> | null}, journal_usage {used_bytes,
      capacity_bytes, ratio, threshold (0.8), backlog_bytes, observed_at, rising} | null,
      drops {count, bytes, first_at, last_at, buffer: journal | executor} | null, diagnostics
      {stream_id, last_error}}`, with the shared `station`, `provider`, `starts_at`,
      `reservation_id`, `provider_message` (null) and `resolution` (null). `journal_usage` is null
      on `frames_dropped` and `drops` null on `journal_near_full`. Visible text says "buffer";
      `diagnostics` is for Technical details only (U47).
    - `conflict` `journal_disk` (ux U66): the DISK every journal shares is filling (each stream's
      own cap is `journal_near_full`; nothing caps their sum, and a full disk stops telemetry from
      every pass). One item, row id `attention:ingress_backpressure:journal_disk`, shown in every
      mission's queue. **P2** (caution) from 70%; **P1** (critical) from 90% or while `refusing`;
      it clears itself below 60% (`system` / `drained`; the resolved entry's `refused {from, to}`
      says when telemetry was refused, else null). Not acknowledgeable. `attention` adds
      `journal_disk {percent, used_bytes, size_bytes, rate_bytes_per_hour (signed; null until two
      readings), eta_full_s (only while growing, else null), holders [{realized_contact_id,
      contact_id, spacecraft_id, spacecraft {id, name, scid} | null, ground_station_ref,
      station {ref, id, code, name} (the shared station shape), provider_id, starts_at, ends_at,
      bytes, state: storing | kept, kept_until (kept only, else null)}] (this mission's contacts,
      largest first, at most 3), more_count, other_missions_bytes (never named), refusing,
      refused_since | null}`; the per-contact keys above are absent. `kept` = already all in the
      ingress archive and on disk only for the review window; above 80% those are removed early,
      oldest first (`JournalReclaim`, marked `reclaimed_early`). The only action is Open pass on a
      holder; the disk's size is deployment config. Read every minute from the OS (disksup);
      `refusing` is checked every 5 s from the journals' own append errors (`enospc`). The
      thresholds are deployment config under `:cadence_mission_runtime, :ingress_journal` (ratios: `disk_caution`
      0.70, `disk_critical` 0.90, `disk_clear` 0.60, `early_reclaim_at` 0.80, `early_reclaim_to`
      0.70) plus `disk_emergency_free_bytes` (nil): with a floor set, critical and early reclaim
      also need free space below it. Dev (the host's shared disk): 0.95 / 0.97 / 0.93, reclaim
      0.97 -> 0.95, floor 10 GiB. The row always carries the shared keys (`contact_id`, `station`,
      `provider`, `starts_at`, `provider_message`, `acknowledged_by`), null here.
    - The state is in the node's memory (`Cadence.MissionRuntime.Engine.IngressBackpressureMonitor`, sampled every
      5 s): a node restart clears it, along with the backlog itself. Opening and clearing
      publish `invalidate` with `attention`.
  - **`provider_ephemeris`** (#972, pass prediction #732): a provider that can't use some
    spacecraft's current orbit, grouped by cause. One item per group, never per spacecraft.
    - `attention.conflict` is the cause:
      - `norad_id_missing`: a lookup provider, whose current element set has no NORAD id. One
        group per provider.
      - `failed`: an upload provider, whose latest upload is failing and being retried. One
        group per provider and failure `reason` code.
      - `not_ready`: a routing rule binds the spacecraft to the provider, but no route to it is
        ready. One group per provider and refusal `reason` code.
      - The `reason` codes are closed lists in setup.md (provider ephemeris spacecraft). A
        provider's own text is never stored or shown.
    - `id`: `attention:provider_ephemeris:<provider_id>:norad_id_missing`,
      `attention:provider_ephemeris:<provider_id>:failed:<reason>` or
      `attention:provider_ephemeris:<provider_id>:not_ready:<reason>`.
    - **P2** (`caution`), `due_at` null, `count` 1.
    - `since` is when the group's earliest member **entered** this outcome. A re-check or retry
      that finds the same outcome keeps it, so a provider stuck for three days reads three days.
    - `spacecraft`: a sample of up to 10 members, by id.
    - `attention.provider` names the provider. `attention` adds:
      - `spacecraft_count`, the whole group;
      - `reason`, the closed code for `failed` and `not_ready`, else `null`;
      - `next_retry_at`, the earliest retry or re-check, `null` for `norad_id_missing`.
    - The whole list, with each spacecraft's code, fixed sentence and retry, is
      `GET /providers/:provider_id/ephemeris/spacecraft?cause=<conflict>[&reason=]` (setup.md).
    - Derived on every read, from the same recorded outcomes as the providers read's
      `ephemeris` buckets. There's nothing to acknowledge, and an item leaves when its group is
      empty, so it never appears in `resolved`. An archived provider raises none.
    - Refetch on `invalidate` with `attention`. An ephemeris upload run publishes it, with
      `providers`, when anything these items show changed (retries included). Archiving a
      provider publishes both too.
  - **`relay_refusal`** (#1211, relay hand-off #1078 E1b): origin craft whose packets a relay
    carried and Cadence is refusing (`relay_origin_unavailable`), grouped by relay and cause. One
    item per (relay endpoint, cause), never per spacecraft: 40 craft refused for one reason through
    one relay are one item with `spacecraft_count: 40`.
    - `attention.conflict` and `attention.reason` are the cause key: `circuit_open`,
      `partition_not_running`, `partition_outcome_unknown`, `relay_handoff_expired`, `unknown` (an
      open set: word the known ones, show any other as "its partition is not responding"). See
      "Protocol anomalies" below.
    - `id`: `attention:relay_refusal:<relay_source_endpoint_id>:<cause>`.
    - **P2** (`caution`), `due_at` null, `count` 1. `since`: the earliest refusal in the group's
      open window.
    - `spacecraft`: a sample of up to 10 members (name + SCID as for the other sources), by id.
    - `attention.relay` is `{id, label}`, the endpoint the packets arrived on. `attention` adds
      `spacecraft_count` (the whole group), `refusals`, `last_refused_at`, `receipts` (`ok`, or
      `degraded` when the durable history couldn't be read: "heard since" then counts only live
      receipts, so show it as possibly out of date) and `truncated` (the open-refusals read's 200-pair
      cap was hit: "200+ pairs").
    - The whole list of a group's craft is `GET …/protocol-anomalies/open-refusals` (filter by the
      relay); the history is `…/protocol-anomalies`.
    - Derived on every read from the same rows as `open-refusals` (the item is open while its
      latest refusal is within the window and the craft hasn't been heard since), so there is
      nothing to acknowledge and an item leaves when its group is empty: it never appears in
      `resolved`.
    - Refetch on `invalidate` with `attention`. A refusal written publishes it (after commit); a
      refusal **closing** is the craft's telemetry arriving, so it follows `telemetry`: refetch on
      that too (throttled) if you want a closed item gone within seconds, otherwise on the next
      attention refetch.
- **`missed_pass` and `station` items** (§8; U11 amended by U35).
  - `missed_pass`: one row per spacecraft with a pass result `missed` or `failed` (S9) whose
    planned AOS falls within `failure_lookback_s`.
    - `id` is `missed_pass:<spacecraft_id>`, `count` the number of missed passes, `since` the
      latest missed AOS, and `due_at` the AOS of the spacecraft's next booked pass (or `null`).
    - **P1** (`critical`) when the spacecraft has no booked contact within
      `missed_pass_horizon_s` (6 h, a named constant until a contact requirement's maximum gap
      replaces it), or the next contact is unknown. **P2** (`caution`) otherwise (U35).
    - The response carries `missed_pass_horizon_s` for the evidence line ("Next contact SVB-1 in
      1h 12m" / "No contact booked in the next 6 h").
    - `missed_passes: [{reservation_id, station {ref, id, code, name}, planned_aos, outcome:
      missed | failed, cause, owner}]`, newest first.
      - `cause` is a key: `no_acquisition`, `station_unavailable`, `provider_canceled`,
        `provider_rejected`, `not_ingested`, or the provider's own failure reason (free text).
        Word known keys, sentence-case anything else.
      - `owner`: `provider | us | weather | unknown`.
    - `next_contact: {reservation_id, station, aos} | null`.
    - fe-ops may group rows client-side (three or more with the same station and cause).
  - `station`: one row per ground station with an outage, maintenance or degraded window (S7)
    that overlaps booked passes in the next 24 h.
    - `id` is `station:<ground_station_id>`, `count` the affected passes, `since` the window
      start, `due_at` the first affected AOS.
    - **P1** (`critical`) when an affected pass starts within 2 h or is in progress (the U31/U33
      clock), else **P2** (`caution`).
    - `spacecraft` holds the affected spacecraft.
    - `station_issue: {station {ref, id, code, name}, window {id, kind: outage | maintenance |
      degraded, starts_at, ends_at, source}, affected: [{reservation_id, spacecraft_id, aos}]}`.
      `ends_at` is `null` for an open-ended window. The `Station` action routes to Re-plan with
      the station id; the window is there if Re-plan wants it.
  - `spacecraft` members on both kinds use the full member shape, alarm fields `null` (as for
    `attention`). `missed_passes`, `next_contact` and `station_issue` are `null` on other kinds.
  - Station identity on `missed_passes[]` is resolved by id, code or provider ref, as on `/passes`.
  - Refetch on `invalidate` `contacts`, `stations` and `pass_results`.
- `failure_lookback_s` is `config :cadence_attention, :action_queue_failure_lookback_s` (default 24 h).
  Failures older than that drop off the queue; they stay on the commands pages.

Errors: `404 mission_not_found`.

## `GET /api/v1/missions/:mission_id/spacecraft/:spacecraft_id/passes` (Investigate Passes tab, owner: api): built

This endpoint covers P1 and the queued counts for P3 (ux Investigate.md 24a160b8; fe-ops agreed the
shape). The passes come from existing reads, so the row logic isn't copied:

- P2 Gantt and P3 Upcoming: `GET /passes?spacecraft_id=&from=now-24h&to=now+24h`. P3 is the rows
  with `ends_at > now`.
- P4 Recent: `GET /pass-review/rows?spacecraft_id=&from=now-7d&to=now`, grouped by day on the client.

```json
{"observed_at": "…",
 "coverage": {
   "last_contact": {"pass_id": "…", "station": {"ref", "id", "code", "name"}, "los_at": "…"} | null,
   "next_contact": {"pass_id": "…", "station": {…}, "aos_at": "…"} | null,
   "passes_next_24h": 9,
   "longest_gap": {"seconds": 19860, "from": "…", "to": "…"} | null,
   "none_within_6h": false,
   "contact_rule": {"state": "met" | "short" | "none", "have": 2, "need": 3,
                    "rules": [{"requirement_id": "…", "version": 1, "text": "3 downlink contacts",
                               "window": {"from": "…", "to": "…"}, "have": 2, "need": 3, "met": false}]}},
 "queued": {"<pass id>": 2}}
```

- **Booked** means `confirmed` or `active`, as in Now's queue. It's what `next_contact`,
  `passes_next_24h`, `longest_gap` and `none_within_6h` count. The upcoming list (from `/passes`)
  shows every live state.
- `last_contact` is the most recent pass that has ended and flew (`active` or `completed`), within
  7 days.
- `next_contact` looks 7 days ahead. The 24-hour figures (`passes_next_24h`, `longest_gap`,
  `none_within_6h`) don't, so a next contact two days out can sit beside `passes_next_24h: 0`.
- Pass rows' `source.synthetic` and `uplink_capable` are null when the provider didn't say. Read
  null as unknown, never as false.
- `longest_gap` is the longest stretch of `[now, now+24h]` with no booked pass, edges included. It
  is null only when booked passes cover the whole day.
- `none_within_6h` is U35's caution: no booked pass starts within 6 h.
- `contact_rule` covers the spacecraft's active contact requirements whose window overlaps today
  (UTC):
  - each window's `have` counts the booked or flown passes inside it, capped at its `need`;
  - `short` means at least one window is short of its `need`;
  - `none` means no requirement covers today, so the UI shows `—` with a link to Contact planning.
- `queued` maps each `/passes` row id to the queued, unfinished command groups bound to it. Only
  counts above 0 appear.
- `uplink_capable` null on a `/passes` row means the provider didn't say. Show it blank, not
  `Down only`.

Errors: `404 spacecraft_not_found`.

## `GET /api/v1/missions/:mission_id/spacecraft/:spacecraft_id/uplink` (Investigate Uplink tab): built

"Can I command this spacecraft now, and what's going up?" (Investigate.md, Tab · Uplink.)

```json
{"data": {
  "spacecraft": {"id": "…", "name": "EARENDIL-001", "scid": 1},
  "route": {"routing_rule_id": "…", "name": "BLOCK 1 · ALL STATIONS", "transport_id": "…", "transport_name": "S-band TC", "gateway_scid": 1},
  "now": {"in_contact": true, "pass": {"reservation_id": "…", "contact_id": "…", "station": {…}, "provider": {"id", "name"}, "starts_at": "…", "ends_at": "…"},
          "readiness": {"state": "ready", "reason": null, "since": "…", "command_groups_queued": null}},
  "next_passes": [{"reservation_id": "…", "contact_id": "…", "station": {…}, "provider": {…}, "starts_at": "…", "ends_at": "…", "uplink_evidence": "booked",
                   "uplink_confirmed": true, "attested_by": null}],
  "queue": [{"position": 1, "request_id": "…", "command_id": "…", "command_name": "SET_MODE", "arguments_json": "{\"mode\":3}",
             "group": {"id": "…", "title": "…"}, "not_before": null, "expires_at": "…", "queued_at": "…"}],
  "waits_for": {"pass": {…}, "readiness": {…} | null},
  "released": [{"request_id": "…", "command_name": "NOOP", "group": {"id", "title"} | null, "released_at": "…",
                "contact_id": "…", "status": "released", "verification_state": "verified"}]
}}
```

- **U1 `now`:**
  - `in_contact: true` when the spacecraft is inside a live commandable pass, which is then `pass`
    with its readiness (U33 words).
  - Otherwise `pass` is the next commandable pass, with readiness when its session is already up.
  - `now: null` means no commandable pass is booked.
  - `readiness` is the same object as a `/passes` row's `uplink_readiness` (`command_groups_queued`
    is known only when `blocked`), or `null` when the pass has no live uplink session yet.
- **U2 `next_passes`:** up to 3 commandable passes (with a command window) in the next 24 h after
  `now.pass`. `uplink_evidence` is `booked` (the provider confirmed the uplink leg) or `attested`
  (operator-attested, uplink unconfirmed, U32/#46); `uplink_confirmed` and `attested_by` are the
  `/passes` row's.
- **U3 `queue`:** this spacecraft's lane in release order (priority, then queue order), pending or
  releasing.
  - Release rule: `not_before` (null = at the next AOS); expiry: `expires_at`.
  - `waits_for` is the pass the lane's head will release on (the same for every entry; a lane
    releases in order), with its readiness for the U33 blocked line.
- **U4 `released`:** releases in the last 24 h, newest first. `status` is the command status
  (`released | in_flight | failed | indeterminate | release_pending`) and `verification_state`
  is the group member `stage` vocabulary (`radiating | executed | verified | no_verifier |
  verify_failed | release_failed | indeterminate`), so C3's words map one to one.
- **`route`:** the primary active uplink routing rule, or `null` (header meta). `name` is the
  rule's display name; `transport_name` is `null` if the transport is archived.
- Errors: `404 spacecraft_not_found`, `404 mission_not_found`. Refetch on `invalidate`
  `commanding`, `contacts` and `attention`.

## `GET /api/v1/missions/:mission_id/spacecraft/:spacecraft_id/configuration` (Investigate Configuration tab): built

"What is this spacecraft running, and what changed?" (Investigate.md, Tab · Configuration). Read-only.

```json
{"data": {
  "spacecraft": {"id": "…", "name": "EARENDIL-312", "scid": 312, "norad_id": null, "plane": 7, "slot": 12,
                 "archived": null},
  "profile": {"id": "…", "name": "Earendil Block 1 — Demo", "version": 6, "latest_version": 6},
  "catalog": {"running": {"id": "…", "revision_number": 14},
              "profile": {"id": "…", "revision_number": 15}},
  "overrides": [{"section": "Framing", "path": "frame_parameters.frame_size", "label": "TM frame length",
                 "unit": "bytes", "profile_value_json": "1115", "spacecraft_value_json": "892",
                 "reason": "…", "set_at": "…", "actor": {"kind": "user", "id": "…", "name": "Mira K."}}],
  "routing_rules": [{"id": "…", "name": "Primary downlink", "purpose": "TM", "direction": "inbound",
                     "role": "primary", "enabled": true, "active": true,
                     "transport": {"id": "…", "name": "Svalbard X-band", "version": 2},
                     "station": {"id": "…", "code": "SVB", "name": "Svalbard"} | null}],
  "pending": [{"change_set_id": "…", "state": "in_review", "base_revision": 8,
               "changes": [{<change, as /config/change-sets/:id>, "via": "spacecraft_override"}]}],
  "recent_revisions": [{<revision_summary + labelled entries, as /config/revisions/:n>,
                        "via": ["spacecraft_override"]}]
}}
```

- **G1:** `spacecraft` as `/spacecraft/:id` (identity, plane/slot null when unknown). `archived` is
  `{at, by: actor | null}` for an archived spacecraft, else `null`. `profile` as `/spacecraft/:id`
  (null when unbound), plus the pinned version's `lifecycle` (`active | deleted`),
  `uplink_protocol` (`tc | uslp`) and `packet_protocol` (`space_packet`), each null when the pinned
  version can't be read (§11c parity, the G1 fact line).
  - `catalog.running` is the catalog revision the spacecraft's active configuration uses;
    `catalog.profile` is the one its profile (with its overrides) sets. Either can be `null`. When
    both are set and differ, show the "Running rev 14; the profile is on rev 15" caution (the same
    rule as the Readiness catalog finding, DECISIONS #65).
  - `catalog.running.composition` and `catalog.profile.composition` (D2, #543): the composition
    behind this revision (shape in setup.md's 'Compositions' section), or null.
- **G2 `overrides`:** this spacecraft's overrides only, labelled from the profile schema (`label`,
  `unit` may be null). Values are JSON text; `null` means not set. `[]` → "Uses its profile as is."
  - `composition` (D2, #543): for a `catalog_revision_id` override, the composition behind the
    catalog revision it sets (shape in setup.md's 'Compositions' section); null for any other.
- **G3 `routing_rules`:** as `/spacecraft/:id`, plus the transport's `station` (null when the
  transport names none).
- **G4 `pending`:** the mission's open or in-review change set when it has changes touching this
  spacecraft. Each change is exactly `/config/change-sets/:id`'s (`id, summary, author, staged_at,
  source, state, ops`), plus `via`, so Setup's sentences apply. `via` is `spacecraft`, `spacecraft_override` or `spacecraft_profile` (an edit to its
  profile). `[]` → hide G4. A change set has no revision number until applied; `base_revision`
  is the head it was staged on.
- **G5 `recent_revisions`:** the last 5 applied revisions with an entry for this spacecraft
  (spacecraft, override or derived routes), newest first. Each is exactly `/config/revisions/:n`
  (revision_summary plus `entries`, labelled), with only this spacecraft's entries; `via` lists
  their kinds. `All revisions` → Changes.
- "Edit in Setup": show it from the session's capabilities (org admins), as Setup does.
- Errors: `404 spacecraft_not_found`, `404 mission_not_found`. Refetch on `invalidate`
  `spacecraft`, `catalog` and `configuration`.

## Time windows (shared by M10 and M11)

Query: `from` and `to` are ISO-8601 (default: the last hour ending now); `spacecraft_id` is
optional but you almost always want it; for M10, `max_points` is 1–2000 (default 500). M10 also takes `time_axis=generation|receipt` (default `generation`): `receipt` buckets by the time each
sample was **received** (a late sample lands where it arrived): the store groups by the receipt column
(the generation axis is QuestDB `SAMPLE BY`), so a dense window is aggregated, never cut; the response
echoes `time_axis`. History
windows are capped at 31 days; intervals are not. Bad values get `422 invalid_params` with
`details` keyed by parameter. URL-encode `point_id` (ids contain dots, and some may contain
slashes).

## `GET /api/v1/missions/:mission_id/spacecraft/:spacecraft_id/alarm-context` (QA-9401, owner: telemetry)

What Investigate, History and the phone alarm tab read once they know the point, in one request. `spacecraft_id` is an id or `scid:<n>`. Every section is the body of the read it stands in for.

- `subject=alarm` (default): `from`, `to`, `max_points` as the history read; hints `alarm` (an alarm row id) and `point`; `sisters=1` (count) or `sisters=panel` (count and the sparklines of the first twelve). Returns `{spacecraft_id, alarm, point, episode, resolved, trend: {history, intervals, unavailable}, sisters}`: `alarm` is the craft's picked active alarm (a `/alarms` row), `episode` its open episode with events (`/alarm-episodes/:id`), `resolved` the newest cleared episode when there is no alarm, `trend` the point's history and limit intervals, `sisters` `{plane, total, sparks}`. A trend section that could not be read is `null` and named in `unavailable`. `episode.spacecraft.in_contact` and `next_aos_at` are `null` here.
- `subject=episode`: `episode` hint, `max_points`. Returns `{spacecraft_id, episode_id, window, trend, occurrences}`: the named episode (one of this craft's), else the newest-opened open one, else the newest in 90 days; `window` is two hours either side of it, never past now; `occurrences` is `GET /alarm-episodes/:id/history?scope=alarm&limit=200`.
- Also: `GET /fleet?plane_of=<spacecraft>` (that craft's plane page) and `GET /alarms?sisters_of=<spacecraft>` (the plane's other craft alarming on the point of its alarm, `alarm` and `point` as hints), so the sisters panel needs neither the row nor the alarm first.

## `GET /api/v1/missions/:mission_id/telemetry/points/:point_id/histories`

The same window for up to 50 spacecraft in one read (QA-2411; the sister sparklines). Query: `from`,
`to`, `max_points` as M10, and `spacecraft_ids` (comma-separated, 1 to 50, required). One store
statement, not one per spacecraft.

```json
{"data": {"point_id": "EPS.VBAT", "from": "…", "to": "…", "bucket_width_ms": 900000,
  "series": [{"spacecraft_id": "…", "resolution": "raw",
              "buckets": [{"t", "t_end", "min", "max", "last", "mean", "count"}]}]}}
```

One series per requested spacecraft, in request order; a spacecraft with no samples has `buckets: []`.
`resolution` is per series, as in M10. Numeric points only (a boolean or text point has no buckets).

## `GET /api/v1/missions/:mission_id/telemetry/points/:point_id/history`

Decimated history by **generation time** (it falls back to receipt time for samples without one).
The data is fixed-width buckets on a UTC-day grid (multiples of `bucket_width_ms` from midnight UTC of
the window's first day, the same as QuestDB `ALIGN TO CALENDAR`); there are at most about
`max_points` buckets, and empty buckets are omitted.

```json
{"data": {
  "point_id": "EPS.VBAT", "unit": "V", "description": null, "spacecraft_id": "spacecraft-earendil-312",
  "from": "2026-11-08T01:41:17.000Z", "to": "2026-11-08T02:41:17.000Z",
  "bucket_width_ms": 7200, "truncated": false, "resolution": "raw",
  "buckets": [{"t": "2026-11-08T01:41:17.000Z", "t_end": "2026-11-08T01:41:24.200Z",
               "min": 23.4, "max": 23.6, "last": 23.5, "mean": 23.5, "count": 7}]
}}
```

- **`resolution`** (R46, ruling 4): `raw` when the window holds at most 10,000 samples (one read's cap)
  and every sample is in a bucket (the buckets are only the chart's width); `bucketed` when it holds
  more and the store aggregated it (QuestDB, min, max, mean, last and count per bucket of
  `bucket_width_ms`). A numeric window is never cut: `truncated` stays `false`. Draw a `bucketed`
  read as the min-max band with `last` as the line and say "Bucketed: 1 point per 30 s". Every
  bucket has `min <= last <= max`.

- `unit` / `description`: same source and caveats as the alarm `point.unit` / `point.description`.
- **`kind`** (#696) says how to show the point, from its declared data type: `numeric` (buckets, as
  above), `boolean`, `text`, or `enum` (enumerated points stay with #170 and are bucketed as before).
  A point the catalog doesn't know is read as `numeric`.
- **A `boolean` or `text` point comes as `changes`, not buckets** (`buckets: []`,
  `bucket_width_ms: null`): a row each time the value differs from the one before, oldest first:
  `{t, t_end, value, samples}`. `t` is when it changed to `value` (on the `time_axis` clock),
  `t_end` the time of the last sample that held it (draw the step from `t` to the next change's `t`,
  or to the window's end for the last), `samples` how many samples held it. `value` is a JSON
  boolean for `boolean` (a recorded 0/1 or "true"/"false" reads as one) and a string for `text` (bytes
  that aren't UTF-8 read as `"0x…"` hex). Samples with no usable value are skipped, never read as a
  change. A boolean plots as a two-state step; a text point lists its changes (value, since, held for).
- **One craft**: `spacecraft_id` is **required** for a `boolean` or `text` point (`422 invalid_params`
  `details.spacecraft_id` otherwise): two craft's interleaved values mean nothing. For these points
  `changes` is `null` on a numeric point.
- The window is read raw on the chosen clock, bounded at 10,000 samples (the store's cap, read as one
  more to learn the window is larger); `truncated: true` means the window held more and the **oldest**
  were dropped, or there were more than `max_points` changes and the oldest were dropped to fit.
- For a numeric point `truncated: true` happens only on a backend that cannot aggregate (the
  raw-sample fallback), which keeps the **newest** 10,000 samples. Narrow the window if you see it.
- `503 history_unavailable`: the history store can't be reached (in this worktree's dev env,
  QuestDB isn't running; see the qa runbook). Show the chart's unavailable state.
- Refetch on `invalidate` with `telemetry`, throttled. For a live tail, prefer the planned
  `spacecraft:<id>` `points` push.

## `GET /api/v1/missions/:mission_id/telemetry/points/:point_id/observations` (#695, owner: telemetry)

A point's **raw observations**: unbucketed, newest first, paged in the database. What is behind a
chart bucket: when each sample happened, when it arrived, which revision it is, and what became of it
(late, corrected, duplicate, conflicting, replaced by a decision).

Query: `from`, `to` (ISO-8601, default the last hour, at most 31 days), `spacecraft_id` (optional),
`time_axis=receipt|generation` (default `receipt`: when it arrived), `validity` (comma list from
`canonical, duplicate, conflict, superseded, advisory`; default **all**, so late, corrected and
conflicting rows are visible), `limit` 1-200 (default 100), `cursor`. `422 invalid_params` names the
bad parameter.

```json
{"data": {"point_id": "EPS.VBAT", "unit": "V", "from": "…", "to": "…", "time_axis": "receipt",
  "observations": [{
    "sample_id": "…", "spacecraft": {"id": "…", "name": "EARENDIL-002", "scid": 2},
    "observed_at": "…", "generation_time": "…" | null, "receipt_time": "…", "receipt_delay_ms": 19000 | null,
    "raw_value": {"state": "ready", "text": "…", "format": "json"},
    "engineering_value": {"state": "ready", "text": "…", "format": "json"},
    "quality": "good", "validity": "superseded", "revision": 3 | null,
    "effective": "canonical" | "not_selected" | "duplicate" | "conflict" | "superseded" | "advisory",
    "packet_id": "…", "evidence_id": "…", "source_endpoint": {"id": "…", "label": "…"} | null,
    "realm": "flight"
  }]}, "meta": {"next_cursor": "…" | null}}
```

- **Keyset in the query.** A page is one query, `t < ? OR (t = ? AND sample_id < ?)` on the chosen axis
  (ties broken by `sample_id`), never a window loaded and cut. `next_cursor` is `null` on the last page.
  There is no total (a count over a large window isn't free); the footer says "N shown".
- `observed_at` is the generation time, or the receipt time when the sample has none; `receipt_delay_ms` is
  receipt minus generation (`null` without a generation time). It is the transit and ground delay of every
  sample, so it is a measurement, not a verdict: no threshold makes a sample "late" (the console shows it
  as "+19s after generation" and never calls a row late).
- **`validity` is what the row was recorded as. `effective` is what the data-management decisions
  made of it.** An operator's or the system's later decision (mark superseded / conflict / advisory)
  changes which row the charts use without rewriting the physical row, so a row recorded `canonical`
  can be `not_selected`: say so ("replaced by a decision"). `effective: "canonical"` means the chart
  uses this row. Any other `effective` repeats the recorded state.
- `revision` is the row's revision number where the backend stores it (QuestDB), else `null`.
- `raw_value` / `engineering_value` are the one-sample read's shapes (`state: ready | not_recorded |
  limited | unsupported`; `limited` is too large to show, not a cut-off value).
- Cost: the page's query, one identity-state statement for its identities, one for the names (spacecraft
  and endpoints) and the point's unit: fixed, however large the window.
- Authorized like the other mission reads; another organization's member reads nothing.

## `GET /api/v1/missions/:mission_id/limits/points/:point_id/intervals`

The limit bands in effect over the window, for drawing bands behind the history chart (#1127). They
come from the **monitoring rules in force over time**: the compiled monitoring plan of the revision
each spacecraft runs in each activation generation. A band therefore changes **exactly** when a
generation that changes the rule is applied (its `applied_at`), and not when a generation leaves
the rule alone.

Query: `from`, `to` (ISO-8601; default the last hour), `spacecraft_id` (optional). **Pass the
spacecraft you are charting**: with it the bands are that craft's (its own entry over the mission's;
a policy turned off for it shows nothing); without it they are the mission-wide entries of every
revision in force.

```json
{"data": {
  "point_id": "EPS.VBAT", "spacecraft_id": "…", "from": "…", "to": "…",
  "intervals": [{
    "from": "2026-10-19T00:00:00Z", "to": "2026-11-02T08:30:00Z",
    "kind": "monitoring_rule", "limit_set_name": "DEFAULT",
    "limit_definition_id": "<rule id>", "limit_definition_version": null,
    "scope": {"type": "spacecraft" | "mission", "ref": null},
    "thresholds": {"red_low": 24.0, "yellow_low": 25.0, "yellow_high": 33.0, "red_high": 34.0},
    "revision_id": "…", "policy_id": "…", "rule_ids": ["…"],
    "unrepresented": 0, "contexts": [], "conditional": false
  }],
  "reasons": [], "truncated": false
}}
```

- **Intervals** are in time order. `from` is the **applied_at of the generation** that put the rule
  in force (it can be before the window's `from`: don't clamp it, draw from the window's start);
  `to` is the next generation's `applied_at` at which the bands change, or `null` for the last
  (in force to the end of the window and beyond). A generation is in force at `t` when
  `applied_at <= t` (half-open `[from, to)`). Consecutive generations with the same bands are one
  interval.
- **`thresholds`**: missing lines are `null`. `caution` rules draw `yellow_*`, `critical` ones `red_*`
  (the console's alarm levels, never the plan's own severity names); of several rules on a line the
  one nearest normal wins. A rule draws a line when it is a comparison with `<`, `<=` (a `*_low`) or
  `>`, `>=` (a `*_high`), or a range that alarms **outside** its bounds.
- **What isn't drawn is said**, never silently: `unrepresented` counts the rules a threshold line
  can't draw (`==`, `!=`, an alarm *inside* a range, enumerated, boolean and string rules); show
  "n rules aren't shown". Persistence (`minimum_violations`) and hysteresis aren't drawn.
- **Contexts**: rules that apply only while another parameter has a value come as **separate
  intervals** with `conditional: true` and `limit_set_name` the context's name (`DEFAULT` is the
  rule set that applies when no context matches); the `DEFAULT` interval lists the context names in
  `contexts`. Draw conditional bands as such (dashed, labelled), not as in force.
- **`reasons`** (what couldn't be shown): `no_generation_in_force` (nothing was applied in the
  window), `generation_without_per_craft_revisions` (a single-model generation has no per-craft
  revision, so no bands for its span). `truncated: true`: the window held more than 200
  generations, so the oldest are missing.
- `limit_definition_id` is the rule's id and `limit_definition_version` is `null` (a rule has no
  version; `revision_id` says which model revision's plan it comes from). A replay has no bands
  (it runs a binding set, not the generations).
- Cost: a fixed number of statements (the generations in the window, the revisions their fleets
  run, the plans not already cached), not per point, craft or rule.
- Refetch on `invalidate` with `limits` and on a configuration change.

## `GET /api/v1/missions/:mission_id/events` (owner: api, DECISIONS #26)

The event log for Investigate B2 and Timeline. It reads the canonical mission timeline (projected
mission events merged with operational events). Refetch on `invalidate` with `events` or `alarms`.

**Retention (#771).** Most event kinds are kept. The high-volume ones age out (`Cadence.Platform.OperationalEvents.Retention`):
the runtime's capability, timer and action records, the watermark transitions, source capability
resolutions and the operational observable samples are kept at least as long as the longest window the capped
reads take (31 days, `OperationalEvents.max_read_window_days/0`), so a capped read never meets a missing
oldest day; source health changes 90 days. The newest settled watermark event of each contact is kept with no
age limit (a pass detail's "telemetry stored" reads it, and a pass is reachable for ever); a superseded one
goes after 90 days. Every other kind (config, dashboards, limits, contacts, providers, source binding,
data-management decisions) is kept until its owner sets days.

Query: `from`, `to` (ISO, default the last 24 h), `spacecraft_id`, `plane` (an integer: the
spacecraft in that orbital plane, from spacecraft metadata; an empty plane returns no events; with
`spacecraft_id`, only that spacecraft if it's in the plane; `422 invalid_params` `details.plane` if
it isn't an integer), `kind` (comma list of
`limit, flight_event, contact, command, config, operator, data`; `data` is data-plane housekeeping
such as source watermarks and source health and credential events, which you'll usually filter out; limit-definition lifecycle events are `config`), `limit` 1–500 (default 200), and
`cursor` (opaque, from `meta.next_cursor`). Newest first. A page holds up to `limit` events of the
requested kinds: the server reads further back until it has them (up to ten source pages per
request), so housekeeping rows don't starve a filtered page. Fewer than `limit` with a
`next_cursor` means keep paging.

```json
{"data": {"from": "…", "to": "…", "events": [{
  "id": "mission_event:…", "at": "2026-11-08T02:08:11Z",
  "kind": "limit", "raw_kind": "limit_violation", "severity": "critical",
  "text": "VBAT crossed red low", "detail": "…",
  "spacecraft": {"id": "spacecraft-earendil-312", "name": "EARENDIL-312", "scid": 312},
  "refs": {"alarm_id": null, "point_id": "EPS.VBAT", "command_request_id": null, "contact_id": null,
           "subject": {"kind": "data_source", "id": "…", "name": "Flight telemetry source"}}
}]}, "meta": {"next_cursor": "…"}}
```

- `text` is an operator sentence naming what the event is about, built on the server (ux review
  2026-11-09-timeline #1): "Flight telemetry source caught up to 10:23:54Z", "Contact with
  EARENDIL-004 completed, 10:22:54Z–10:23:52Z", "Dashboard Comms payload v1 published by Mira K.",
  "Catalog rev 2 (QA-E2E re-import) registered". A person is named ("by Mira K.") only while
  an active member of the mission's organization (#472, #146 C1). Otherwise the "by" clause is
  dropped, never an id or email (ux U25). Cadence's own act reads "by Cadence", and a service
  identity of the organization "by Nightly planner (a service identity)" (U70). One that can't be
  named reads "by a service identity", never its id (#488, ca-ux). Names come from the live
  rows (`Accounts.ActorRef`), never from a stored actor document. Unknown kinds fall back to the sentence-case key
  plus the spacecraft ("Limit violation on EARENDIL-004"), never Title Case. `detail` is `null`.
- Contact events (`scheduled_contact_*`, `realized_contact_*`) have kind `contact`. A realized
  contact that completed reads "ended (not verified)" until S9 verifies it. A provider-cancelled
  contact names its spacecraft, station and window. Ranges carry one Z ("10:22:54–10:23:52Z").
- The same fact can reach the timeline from two sources (a projected mission event and its
  operational event). Rows with the same raw kind, subject and second collapse into one, keeping
  the more severe.
- `activation` subjects have no console page yet; leave them unlinked (Setup's change history is
  the nearest place).
- Watermark events (ux U60, domain storage-growth.md part 2): the per-write
  `source_watermark_advanced` is being replaced by events on a change of state (old rows keep
  "… caught up to …" until they age out). All are category `data` (the Timeline's opt-in
  filter). `raw_kind` `source_watermark_settled`, once per contact at settle: "EARENDIL-008 · SVB
  03:10Z pass: telemetry stored through 03:19:40Z (LOS 03:19:57Z)", subject the contact (also
  for Contacts' selected-pass history). `source_watermark_caught_up`, after being ≥ 60 s behind:
  "Telemetry from EARENDIL-008 caught up at 03:22Z after falling 2 min behind", subject the
  data source. `source_watermark_retreated` with a spacecraft: "EARENDIL-008's stored telemetry
  moved back to 03:12Z" (+ " for a replay", `caution`); without one, as before.
- `refs.subject` is the link target `{kind: "data_source" | "contact" | "dashboard" |
  "catalog_revision" | "activation" | "config_revision" | "pass", id, name}`, or `null` when there is none.
- **`POST /telemetry/latest {point_ids, spacecraft_ids}`** (Compose B2 "Now", fe-ops) →
  `{values: [{spacecraft_id, point_id, value_json | null, received_at | null, stale}]}`: one entry
  per spacecraft × point, spacecraft first, in the asked order.
  - Limits: at most 10 points per call and **no ceiling on spacecraft**: a request is bounded by
    its response, 8 MB (about 50,000 values; `422 details.max_response_bytes`). The server reads
    only the asked points × spacecraft, in chunks of spacecraft, so a 1,000-craft fleet is one call.
    Every spacecraft must be the mission's (`422 details.spacecraft_ids` plus `unknown`).
  - `value_json` is the engineering value as JSON text (64-bit safe); null when there's no value
    yet.
  - `stale` uses the point's stale timeout, else the fleet's (`stale_after_s`); false when there's
    no value.
  - Refetch on `invalidate` with `telemetry` (throttle it).
- **Off-plan bookings** (L15, DECISIONS #78) are `contact` events: `raw_kind`
  `contact_booked_off_plan`, "EARENDIL-312 · SVA 11-15 03:10Z booked outside a plan by Mira K." (the
  pass's AOS, dated when it isn't on the booking's UTC day, else time only; "by an operator"
  without an actor; ux, Contacts.md), severity `info`, `at` = when it
  was booked, `detail` = "“<note>” Doesn't count toward contact rules." (without a note, just the
  second sentence), `spacecraft` its spacecraft,
  `refs.subject` `{kind: "pass", id: <reservation id>, name: null}` (`GET /passes/:id`).
- **Frames with another SCID** (ux U81 §2, DECISIONS #102) are `contact` events: `raw_kind`
  `contact_scid_mismatch`, one per contact when MORE than half of its integrity-checked TM frames
  carried another SCID (domain's `ScidMismatch.most?/1`, the same rule as the Now item). Text
  "EARENDIL-312 · Most frames on the FBK 03:10Z pass carried another SCID." (the station's code,
  else its name; without a station "the 03:10Z pass"; without a spacecraft name the
  "EARENDIL-312 · " part is dropped, never an id). Severity `caution`; `at` = the pass's start.
  `detail` = "412 of 430 frames carried SCID 3, not EARENDIL-312's SCID 1. Cadence kept them as
  raw evidence and made no telemetry from them." ("not this pass's SCID 1" without a name; SCIDs
  read "SCID 3", "SCIDs 3 and 7", "SCIDs 3, 7 and 9", more than three "12 different SCIDs", and
  "at least 12 different SCIDs" when the list may be short). `refs.subject` and
  `refs.contact_id` are the realized contact ('Open contact record' → History `?contact=`).
- **Applied configuration revisions** (BACKLOG 8d) are `config` events: `raw_kind`
  `config_revision_applied` ("Applied r6 · 2 changes") or `config_revision_rolled_back`
  ("Rolled back to r4"), severity `info`, `at` = applied time, `spacecraft` `null`,
  `refs.subject` `{kind: "config_revision", id: "6", name: "r6"}` (`id` is the revision number;
  Setup has no per-revision route yet, so link to `setup.revisions`). The baseline revision (r1)
  isn't listed. They're mission-wide, so a `spacecraft_id` or `plane` filter leaves them out;
  `/events/density` counts them as `info`. An apply that changes the runtime also shows its
  "… activated" row.
- A watermark retreat is `caution` only when it means something for the operator (a replay or
  late data), and the sentence says so ("… went back to 22:28:30Z (data replay)"); otherwise
  it's `info` (#3).
- `kind` is derived from the entry's source and category; `raw_kind` keeps the original.
  `severity`: timeline critical/error → `critical`, warning → `caution`, cleared/resolved status →
  `nominal`, everything else → `info`.
- The `kind` filter is applied to each fetched page, so a page can hold fewer than `limit` events
  while `next_cursor` is still set. Keep following the cursor. `plane` filtering isn't supported
  (filter client-side with `/fleet` plane data).
- `refs.alarm_id` is `null` (alarm episodes link by point; see alarms.md).
- Errors: `422 invalid_params` (`kind`, `limit`, `cursor`, `from`/`to`).
- U69 A8a: each event carries `record: {status, source_record: {kind, id} | null,
  source_endpoint_ref, scheduled_contact_id, realized_contact_id, path_id,
  capability_instance_id, activation_id, correlation_key}` (each `null` when the producing record
  has none): the producing record's own fields for the detail panel. `status` and
  `source_record.kind` are the producing store's words (Technical details, shown as said).
- Older events (A9d): pass `meta.next_cursor` as `?cursor=`; `null` = nothing older in the window.
- U69 A9b `raw_kind=`: a comma list (at most 20) of exact raw kinds (`command_released`) or
  prefixes ending in `*` (`command_*`); it ANDs with `kind=`. Same on `/events/density`, so the bar
  matches the list. An exact-only list filters in the database; with a prefix, the filter runs per
  fetched page (like `kind`), so keep following `next_cursor`. A bad item → `422 invalid_params`
  (`details.raw_kind`).

- U69 A9a `severity_at_least=caution|critical`: keeps rows whose shown `severity` is at or above
  it (`caution` = caution and critical). Same on `/events/density`. It runs per fetched page,
  like `kind`, so keep following `next_cursor`. Anything else → `422 invalid_params`
  (`details.severity_at_least`).

## `GET /api/v1/missions/:mission_id/events/raw-kinds?from&to` (U69 A9b picker, owner: api)

`{"data": {"from", "to", "raw_kinds": [{"raw_kind": "command_released", "kind": "command", "count": 12}]}}`:
every raw kind in the window with its console `kind` and how many events, most frequent first.
Counted like `/events/density` (no rows loaded), plus the merged configuration revisions and
off-plan bookings. Window at most 31 days (default the last day).

## `GET /api/v1/missions/:mission_id/events/:event_id` (U69 A8b, owner: api)

`{"data": {"event": <one event, the row shape above, with record>}}`: a Timeline permalink. The id
is a row's `id` (URL-encode it; ids contain `:`). Works for stored mission and operational events
and for the rows the Timeline merges in (applied configuration revisions, off-plan bookings). Use
`event.at` to centre the window. `404 event_not_found`.

## `GET /api/v1/missions/:mission_id/events/density`

`{"data": {"bucket_s": 900, "buckets": [{"t", "critical", "caution", "nominal", "info"}], "truncated": false}}`.
Same filters, `plane` included (no cursor). `bucket_s` is 60–86400 (default: about 96 buckets over the window). Buckets
are aligned to `from`; empty buckets are omitted. The window is at most 31 days. Without a
`spacecraft_id` or `plane` filter every event is counted in the database (lead 11-15; no rows
are loaded, so `truncated` is `false`); with one, at most 5,000 events are read (`truncated: true`
beyond that). Both count the same way as the list (same kinds, severities and duplicate rule).

## Telemetry whose source is not a spacecraft (#698, owner: telemetry)

Cadence's own **operational observables** (a transport's connection and execution state) as
telemetry. Slice 1 serves a **transport**'s `comms.transport.connection_state`; `transport` is the
only source kind, the one whose observables are produced today (no observable has a pass as its
subject, so a `contact` would only read as "no telemetry"). Pass, ground station, link and source
endpoint join when their observables are produced; until then the path refuses them (`422`, `kind` is not one of the closed list). Session organization and mission only.

- `GET /api/v1/missions/:mission_id/telemetry/sources?from&to&kind&limit&cursor`: the sources
  with data in the window (default 24 h), keyset-paged by `(kind, id)`: `data.sources[]` is
  `{kind, id, name, observable_count, last_at}`, `meta.next_cursor` the next page or null.
- `GET …/telemetry/sources/:kind/:source_id/points?from&to`: one source's observables with the
  **latest** value in the window: `data.points[]` is `{observable_id, name, description, unit,
  value_kind: "metric"|"state", value_type, enum_values, latest}`. A state's `latest` is
  `{at, state, not_recorded}`, a metric's `{at, value}`.
- `GET …/telemetry/sources/:kind/:source_id/points/:observable_id/history?from&to&limit`: a metric as
  `samples: [{t, value}]`, a state as `intervals: [{state, from, to, not_recorded}]`, oldest first,
  the last open (`to: null`); `truncated` when `limit` (1 to 5,000, default 1,000) cut the oldest
  changes. The state in force when the window opens is the first interval, from its own time.

**`not_recorded`** is how many state transitions the writer says it did **not** record before this
change (`coalesced`, `queue_full` and `write_failed` omissions, summed; `0` when none), and the
history's `not_recorded_total` sums those for the changes **inside** the window (`null` for a metric).
The console words it "n transitions not recorded": a state history never reads as continuous where
it isn't.

Reads are scoped in SQL to the organization, mission and source (never after a mission-wide limit,
so a quiet transport reads in full behind a busy one), exclude replay-run events, and answer `404
source_not_found` for a source the mission doesn't have (another mission's or organization's, an
archived transport) and `404 observable_not_found` for an observable the registry doesn't know.

## `GET /api/v1/missions/:mission_id/telemetry/points` (M23, owner: api)

Point search for Telemetry explore (T1) and ⌘K Telemetry. Query: `q` (a case-insensitive
substring of the id, name or description; empty lists everything), `spacecraft_id` (optional;
must be a mission spacecraft), and `limit` 1–200 (default 50).

```json
{"data": {"points": [{
  "id": "EPS.VBAT", "name": "VBAT", "description": null, "unit": "V",
  "subsystem": "EPS", "type": "numeric",
  "latest": {"value": 23.1, "received_at": "…", "limit_state": "critical", "source": "live"}
}]}}
```

- The points are the mission's operator point catalog, sorted by id: fields of the active binding
  set's packet definitions (`subsystem` is the packet name) plus the active revision's derived
  parameters, the outputs of its algorithms (#451 T4b; `subsystem: "Derived"`, `id` is the output
  parameter's semantic id, `name` its qualified name, `unit` and `type` from its declaration).
- `type`: `numeric | enum | text`, from the field's data type.
- `latest` appears only with `spacecraft_id`. `source` is `live | history`:
  - `live`: from the current-value store. On :4011 that store is in memory, and every server
    restart empties it until the spacecraft sends telemetry again.
  - `history`: the store has no value since the restart, so it's the newest stored sample from
    the telemetry history (551cb796). Its `received_at` can be days old; show it as such.
  - `null`: no stored sample for that point and spacecraft (never received, or past retention).
    If the history store can't be read, it's also `null` for that request.
  - `limit_state` is `critical | caution | nominal | no_data`, from the runtime's alarm states and
    the compiled plan on either source (#451 T3c): the worst level of the point's policies on this
    spacecraft; `nominal` when the plan monitors the point there and it never left normal;
    `no_data` when nothing does. Never `null`.
- `has_limits` (on each point, with or without `spacecraft_id`; ux T1): `true` when the point has
  the active compiled monitoring plan evaluates its parameter on some spacecraft. `false` reads "No limits" ("No limits are defined for this point.");
  `true` with `limit_state: no_data` reads "Not checked yet". Neither is nominal or counted in "Out
  of limits". `limit_state` keeps its values.
- `description` is often `null`: packet fields don't carry one yet.
- Errors: `422 invalid_params` (`limit`, `spacecraft_id`).

## One sample (§11c(D) D1, owner: api)

`GET /api/v1/missions/:mission_id/telemetry/samples/:sample_id?point_id=&spacecraft_id=&receipt_time=&at=`
→ `{data: {status, sample}}`. `point_id` and `spacecraft_id` (the console spacecraft id) are
required; `receipt_time` (ISO-8601) makes the match exact: pass it when you have it (the alarm
episode's `trigger.receipt_time`, an event's `sample.receipt_time`). Without it, `at` (the
sample's generation time) bounds the search to ±60 s; with neither, the last 24 hours, which may
answer `ambiguous`. Display rows are never paged (limit 1), and source execution's 5 s budget ends
a slow read as `timeout`. It runs the same authorized read the legacy Explore
page's "Selected sample" made (the dashboard source resolver, then physical inspection on the
resolved bindings) and its allowlisted projection.

- `status`: `ready | not_found | ambiguous | timeout | unsupported | unavailable`; `sample` is `null`
  unless `ready`.
- `sample`: `{point_id, point_name, sample_id, spacecraft_id, receipt_time, generation_time,
  quality: good | suspect | bad, raw_value, engineering_value, engineering_unit, source, record,
  origin, origin_reason}`.
  - `raw_value` / `engineering_value`: `{state: ready | not_recorded | limited | unsupported, text,
    format: json | hex | null}`; `limited` = too large to show (no text), not a cut-off value.
  - `engineering_unit`: from the point's catalog definition, or `null`.
  - `source`: `{realm: flight | rehearsal | replay | simulation, data_source_id, data_source_name,
    source_binding_id, binding_label, binding_version, source_endpoint_id, endpoint_label,
    replay_run_id, replay_run_label}`. `source_endpoint_id` is **the endpoint the sample's evidence
    arrived on** (the link), always, for a relayed sample too (#1189, decided: the relay's
    endpoint, never the origin craft's own managed endpoint); the craft is `spacecraft_id`, which
    for a relayed sample is the **origin** craft. So `endpoint_label` names the relay for a
    relayed sample: say where it came from from `origin`, below.
  - `record`: `{packet_id, evidence_id, packet_definition_id, packet_definition_name,
    packet_definition_version, validity_state: canonical | duplicate | conflict | superseded |
    advisory | null}` (`advisory`: kept for reference, never the record of truth).
  - `origin` / `origin_reason` (#1078 P5 E1a): where the sample's packet came from, read back from
    the archived packet (the observation row doesn't hold it). `origin`: `{v: 1, kind: direct |
    relayed, source_endpoint_id, scid, vcid, map_id, apid, relay: null | {via_source_endpoint_id,
    via_scid}}`, or `null` with `origin_reason` saying why: `packet_not_archived` (the packet is no
    longer in the protocol archive, or never was, while the observation still exists),
    `origin_not_recorded` (archived before origins were recorded), `timer_triggered` (a derived value
    a timer produced: no packet), `archive_unavailable` (the archive couldn't be read now). Never a
    guess: `origin_reason` is `null` exactly when `origin` is present. A derived value shows its
    trigger's packet's origin.
    - `origin.kind` is `direct` (the craft's own link: `source_endpoint_id` is the craft's endpoint
      and `relay` is `null`) or `relayed` (a relay carried it: `origin.source_endpoint_id` is the
      endpoint it arrived on, equal to `source.source_endpoint_id`, and `relay` is `{via_source_endpoint_id,
      via_scid}`, the relay's endpoint and spacecraft id (SCID)). `origin.scid` is the **origin craft's**
      SCID, `origin.vcid`, `map_id` and `apid` where in the frame and packet it was.
    - **Words** (console, from `kind: relayed`): "relayed via {relay's endpoint label}, origin {the
      sample's spacecraft name + SCID}"; the relay's label is `source.endpoint_label`, the craft is
      `spacecraft_id`. Read the pair, don't parse an id.
    - **Reads by endpoint** (source filters, the dashboard "Source endpoint" scope, per-link
      reads) follow the arrival endpoint: a filter on a craft's own managed endpoint does not find
      what a relay carried for it, and a filter on the relay's endpoint includes every craft the
      relay carried. To read a craft's data however it came, filter by `spacecraft_id`.
- Every name/label is `null` when it can't be resolved. The console never shows the id in its place
  (ux U25): it drops that part of the line; ids appear in Technical details only.
- Errors: `422 invalid_params` (`point_id` / `spacecraft_id` missing, `receipt_time` or `at` not
  ISO-8601);
  `404 mission_not_found`. The read authorizes like Explore did (operate the mission).

## Protocol anomalies (#1211, owner: api-ops)

What the protocol layer refused or couldn't make sense of, and the packets a relay carried for an
origin craft that were refused. Three reads under `/api/v1/missions/:mission_id/protocol-anomalies`,
authorized like the other mission reads (a member of the mission's organization; another
organization's member gets the same 403/404 as for any mission). None is per spacecraft: the
console asks for a page or an aggregate. The wire carries keys; the words are the console's (flight
words, name + SCID on every craft, never a bare id).

**Retention (#1224).** Anomalies are kept `protocol_anomaly_days` (the protocol archive's retention, 30
days by default) from `recorded_at` and then swept, every kind alike. The reads can only see what is
kept, so a window reaching back past it (the longest a read takes is 31 days) returns less; inside
retention nothing changes.

**`kind` is a closed vocabulary** (`Cadence.MissionRuntime.Protocol.Contracts.ProtocolAnomaly.kinds/0`; decode it with a
`known` reader and handle every member): `frame_decode_dropped`, `frame_reassembly_error`,
`frame_sequence_discontinuity`, `master_channel_frame_count_discontinuity`,
`partial_packet_on_frame_count_discontinuity`, `orphan_packet_continuation`,
`first_header_pointer_resynchronization`, `continuation_decode_failed`, `invalid_space_packet`,
`oid_validation_failed`, `scid_mismatch`, and the relay hand-off's three: `relay_origin_archived`
(the origin craft is archived), `relay_origin_unroutable` (its endpoint is not a source of the
running configuration), `relay_origin_unavailable` (its partition didn't take the packets within the
retry window, or its circuit is open: the packets are refused, the relay's own and other crafts'
are not, and the raw evidence is kept so they can be replayed).

**`cause`** is the key that makes identical findings identical, or `null` for a kind that has none.
For `relay_origin_unavailable`: `circuit_open` (the origin was already given up on, so no attempt was
made), or the reply that failed: `partition_not_running`, `partition_outcome_unknown` (no answer in
time), `relay_handoff_expired`, `unknown`. Treat `cause` as an open set of keys: word the ones you
know and show any other as "its partition is not responding".

### List

`GET …/protocol-anomalies?kind=&spacecraft_id=&source_endpoint_id=&from=&to=&limit=&cursor=`
→ `{data: {anomalies}, meta: {next_cursor}}`, newest first. `kind` is one or more kinds,
comma-separated; `from`/`to` are ISO-8601 (default: the last 24 h; at most 31 days); `limit` 1–200
(default 100); `cursor` is the previous page's `next_cursor` (`null` on the last page). There is no
`total` (a count over this table isn't free). `source_endpoint_id` is the endpoint the evidence
**arrived on** (a relay's, for relay kinds; #1189).

```json
{"id": "protocol_anomaly_…", "kind": "relay_origin_unavailable", "cause": "circuit_open",
 "recorded_at": "2026-11-28T19:05:00.000000Z", "evidence_id": "…",
 "spacecraft": {"id": "…", "name": "EARENDIL-014", "scid": 21} | null,
 "source_endpoint": {"id": "…", "label": "RELAY-3 downlink"} | null,
 "scid": 21, "vcid": null, "map_id": null, "frame_seq": null,
 "detail": {"origin_endpoint_id": "…", "packets": 3, "attempts": 0, "waited_ms": 0,
            "window_ms": 300000, "reason": "circuit_open", "cause": "circuit_open"}}
```

`spacecraft.name`, `.scid` and `source_endpoint.label` are `null` when unresolved (the console drops
that part, never shows the id in its place, ux U25). `spacecraft` is `null` for an anomaly about no
craft (a frame that couldn't be attributed). `detail` is an allowlist per kind (the relay kinds:
`origin_spacecraft_id`, `origin_endpoint_id`, `packets`, and for `relay_origin_unavailable` also
`attempts`, `waited_ms`, `window_ms`, `reason`, `cause`; `scid_mismatch`: `expected_scid`,
`observed_scid`); anything else a writer stored is not on the wire. `422 invalid_params` (`kind` names
the unknown one, `limit`, `cursor`, `from`, `to`).

### Summary

`GET …/protocol-anomalies/summary?from=&to=` → `{data: {from, to, groups}}`, newest finding first:
`{kind, cause, anomalies, spacecraft_count, spacecraft: [{id, name, scid}] (at most 20),
source_endpoints: [{id, label}] (at most 20), first_seen, last_seen}`. One group per (kind, cause), so
40 origin crafts refused for the same reason through one relay is **one finding with
`spacecraft_count: 40`**, not 40 rows. `anomalies` counts rows, and while a circuit is open every
evidence writes one, so it grows with the evidence rate: show `spacecraft_count` and the span, not
the row count, as the headline.

### Open refusals

`GET …/protocol-anomalies/open-refusals` → `{data: {observed_at, window_s, receipts, truncated,
refusals}}`; each refusal `{spacecraft: {id, name, scid}, relay: {id, label}, since, last_refused_at,
refusals, cause}`, newest first, at most 200 (`truncated`). The (origin craft, relay endpoint) pairs
refused **now**, for an attention item. A pair is open when its latest `relay_origin_unavailable` is
within `window_s` (default 900, `config :cadence_telemetry, :relay_refusal_open_window_s`) **and** the craft
has not been heard since it (its newest receipt, the one Fleet shows, isn't after it), so it closes by
itself when its packets are handed over again. `since` is the first refusal inside the window.
`receipts` is `ok`, or `degraded` when the durable history couldn't be read: then "heard since" only
counts live receipts, and the console shows the list as possibly stale, not nominal.

Honest limits: derived from the stored rows, not from the live circuit (which is per node); a craft
refused longer ago than `window_s` reads as not open until its next refusal even if it is still
down; "heard" is through any link, so a craft heard directly closes its pair though the relay path
may still be down. Refetch on `invalidate` with `protocol_anomalies`: published after the commit of any batch that
wrote an anomaly (the mission channel coalesces what reaches a socket to one push per 500 ms). A
refusal *closing* isn't a write: it is the craft's telemetry arriving, so refetch open refusals on
`telemetry` too. The relay refusals are also an attention source (`relay_refusal`, in the action
queue above).

## `POST /api/v1/missions/:mission_id/dev/space_packets` and `.../dev/tm_frames` (dev and test only, #780)

Development ingest: one packet or frame through the real ingest path, for seeding a dev mission and
for tests. **The routes exist only in dev and test**: `config :cadence_web, :dev_ingest_routes, true`
in `config/dev.exs` and `config/test.exs`, read at compile time by the router
(`CadenceWeb.Console.DevIngestRoutes`), so a prod release has no such route (a test builds a router
the prod way and finds none). A person's session and CSRF only; a service identity is refused
(`service_not_allowed`), like everywhere on this API, because no named caller needs one.

Body `{"space_packet": {"packet_hex" | "packet_base64", "source_ref"?, "source_endpoint_ref"?,
"spacecraft_id"?, "direction"?, "source_time"?, "receipt_time"?, "metadata"?}}`, or
`{"tm_frame": {"frame_hex" | "frame_base64", "frame_size"?, "secondary_header_length"?,
"ocf_length"?, ...}}`. 200 `{data: {raw_evidence, packet_records, transfer_frame_records,
protocol_anomalies, dispatch_decisions, outputs}}`. 422 `invalid_params` for a missing or malformed
body, or when the ingest refuses it (`details.ingest`, for example no active binding set).
