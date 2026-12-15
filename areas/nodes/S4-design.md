# S4 Attention: design
Status: DESIGN (awaiting approval)

Scope: ADR-026 section 5 and DAG node 06. Sources read at `areas/integration` 3eea9ebbd.

## 1. Decision in one paragraph

Attention becomes one generic issue contract that lives in **Platform** as `Cadence.Platform.Attention`
(top module plus `Contracts.*`), because it is the only layer both Reads (read side) and the planes
(act side) may depend on, and because it has no flight logic. Each area implements two small
behaviours: a **Source** (read side, in its Reads feature) and an **Actor** (act side, in its plane
feature). The composition root registers both lists in config, as it does for
`operational_event_vocabularies`. The generic merge, the counts, the pass-attachment filter and the
action dispatch are in `Platform.Attention` and name no area. `Reads.Attention`, the
`ActionQueue.*Items`, `ActionQueue.AttentionItems` and `CadenceWeb.Console.AttentionActions` are
deleted. The console wire shape is **preserved** (section 6); only `actions` is added.
E2 later moves `Platform.Attention` to the Attention app as `Cadence.Attention` (a pure move).

## 2. Where the contract lives, and why

| Option | Verdict |
|---|---|
| Contract in Reads | Rejected. Planes (act side) cannot depend on Reads, so an action would have to run in web again. |
| Contract in Control | Rejected. Reads sources of Data/Platform-owned items and Platform-level callers cannot depend on Control; Attention must depend only on Platform (ADR section 2). |
| New plane or app now | Rejected. E2 does that move; S4 must land before any namespace move. |
| **Platform** (`Cadence.Platform.Attention`) | Chosen. Area map entry `"Platform.Attention" => {:attention, :platform}`. Every area may reference attention's top module and `Contracts` (AM1 rule), and Platform depends on nothing in `apps/`. |

Platform names no source. `config :cadence_platform, :attention_sources` and `:attention_actors`
(module lists) and `:attention_directory` (one module) are set only in `apps/cadence/config/config.exs`.
A root integration test asserts: every listed module implements its behaviour, source names are unique,
every source that declares actions has an actor, and every actor's `sources/0` is registered.

## 3. The contract

### 3.1 `Cadence.Platform.Attention.Contracts.Query`
`%Query{scope, organization_id, mission_id, now, viewer_user_id}`. Built once per load, so every
source sees the same `now` (today only some do).

### 3.2 `Contracts.Issue` (replaces the loose item maps)
```
%Issue{
  source:     String.t(),          # registered source name, e.g. "contact_start"
  key:        String.t(),          # id inside the source (the id in /attention/:source/:id/...)
  id:         String.t(),          # the queue row id; today's, byte for byte ("attention:<source>:<key>", "alarm:...")
  kind:       atom(),              # wire kind: :attention, :alarm, :flight_event, :stale, ... (unchanged vocabulary)
  priority:   1 | 2 | 3,           # assigned by the source, U11 rules (section 5)
  state:      :critical | :caution | :info | :stale | :off,
  cause_key:  String.t(),          # items with equal cause_key from one source are already one issue; used for supersedes
  since:      DateTime.t() | nil,
  due_at:     DateTime.t() | nil,
  supersedes: [String.t()],        # cause keys this issue hides, e.g. activation_apply -> ["mission_runtime"]
  acknowledged?: boolean(),        # sorts after the unacknowledged in its priority (U21)
  lead?:      boolean(),           # sorts first on a full tie (flight event before the alarms it explains)
  count:      non_neg_integer(),
  spacecraft_ids: [String.t()],    # members are named by the directory (3.6), once for the whole load
  pass_refs:  %{reservation_id: binary | nil, scheduled_contact_id: binary | nil},  # for_passes attachment
  actions:    [:acknowledge | :resolve | :retry],  # what the issue accepts now
  fields:     map()                # source-owned wire fields (section 6); the merge never reads it
}
```
Two fields go beyond ADR 5's list. `acknowledged?` and `lead?` are today's two extra sort rules in
`ActionQueue.sort_key/1` (acknowledged-only items last; flight event first), written as generic flags
instead of kind checks. The merge stays "priority, ack, due_at, since, lead, id".

### 3.3 `Contracts.Resolution`
`%Resolution{source, key, id, resolved_by, action, resolved_at, note, fields}`: what `resolved_since/3`
returns (the queue's `resolved` list, ids as today).

### 3.4 `Contracts.Source` (read side; a Reads feature module per source)
```
@callback source() :: String.t()
@callback actions() :: [%Action{name, input: :none | :reason | :confirmation}]   # static; the controller validates input from it
@callback issues(Query.t()) :: [Issue.t()]               # open and acknowledged, already grouped by cause
@callback counts(Query.t()) :: %{open: n, acknowledged: n}
@callback resolved_since(Query.t(), DateTime.t()) :: [Resolution.t()]
@callback pass_issues(Query.t()) :: [Issue.t()]          # optional; default issues/1 (provider_change adds ended passes)
@callback issue(Query.t(), key) :: Issue.t() | nil       # optional; default filters issues/1 (archive, job and provider_change read one cheaply)
@callback outcome(action, Query.t(), before :: Issue.t() | nil, outcome :: term()) ::
            {:ok, Issue.t() | Resolution.t()} | {:ok, Issue.t() | Resolution.t(), extra :: map()}   # optional
```
`outcome/4` is what web's `AttentionActions` does after the write today (`resolved_item(contact, actor, at)`,
`open_item(...)`, `decided_item(...)`). Reads builds the item from the actor's answer; it writes nothing.

### 3.5 `Contracts.Actor` (act side; a plane feature module)
```
@callback sources() :: [String.t()]
@callback act(action, source, Scope.t(), mission_id, key, input :: map(), before :: Issue.t() | nil) ::
            {:ok, outcome :: term()} | {:error, term()}
```
The actor owns the write, its own authorization where it has one, the audit and the
`:attention_changed` publish, exactly as today's Control/Data/Platform functions do. `outcome` is opaque
to Attention (for example `%{contact, actor, at}`). Errors are the same atoms the controller maps now;
the two source-specific 403 messages become `{:error, {:forbidden, :missed_pass | :lost_telemetry}}`.

### 3.6 `Contracts.Directory` (spacecraft names)
`@callback members(org, mission, ids) :: %{id => member}` with today's member shape (id, name, scid,
plane, stale, last_received_at, violating_points; archived craft included). One call for all issues of a
load, replacing `AttentionItems.attention_names` (fleet read, then a batch fallback). Implemented in
Reads (`Cadence.Reads.FleetStatus.Members`, area telemetry as `FleetStatus` is). S6 replaces it with the
fleet-directory views. This keeps Attention free of Fleet.

### 3.7 `Cadence.Platform.Attention` (the top module)
- `load(scope, mission_id, opts)` -> `{:ok, %{issues, resolved, counts, meta}}`.
- `counts(org, mission_id)` -> `%{open, acknowledged}` (the cheap `/counts` path; sources' `counts/1`).
- `for_passes(scope, mission_id, passes)` -> issues whose `pass_refs` match.
- `issue(scope, mission_id, source, key)` -> one issue (provider-change and settlement endpoints).
- `act(action, scope, mission_id, source, key, input)` -> `{:ok, item}` | `{:ok, item, extra}` | `{:error, term}`.
- Internals: `Attention.Merge` (pure), `Attention.Registry` (config, validates at boot of the test, not runtime).

### 3.8 The generic merge (pure, `Attention.Merge`)
1. Collect issues from every source under one `ReadMemo.with_memo`.
2. Drop any issue whose `cause_key` appears in another issue's `supersedes`.
3. Sort by `{priority, acknowledged?, due_at (nil last), since (nil last), lead? first, id}`.
4. Counts: `p1/p2/p3` per priority; `spacecraft_p1` = distinct `spacecraft_ids` of P1 issues.

Removing today's special cases (`one_row_per_cause`, `flag_runtime`, the `counts` drop of
`MissionRuntime`): `activation_apply` carries `supersedes: ["mission_runtime"]`. The
`runtime_not_applied` flag and the apply P1 rule need the runtime's state, so the `activation_apply`
source reads `MissionRuntimeStatus` itself (Fleet may depend on Mission runtime; it is a recorded-snapshot
lookup, memoized). The `/counts` path applies the same supersession to `counts/1`: a source's counts are
`Source.counts/1`, and the registry subtracts a superseded source's open count when the superseder's
`counts` open > 0 (the rule is data on the Source: optional `superseded_by/0 :: [source]`).

## 4. Source map

Priority rule column is today's rule moved into the source (U11 / the cited ux numbers); behaviour is identical.
"Read side" is an existing module that gains `@behaviour ...Source` (no rename in S4; the area map entry
changes, the module path does not). "Act side" is the plane feature implementing `Actor`.
Area follows ADR section 1 and the rule "the lowest area that can compile it" (what the source reads).

### Attention sources (19)

| Source | Owning area | Priority rule (P1 / P2 / P3) | Read-side module | Act-side module (actions) |
|---|---|---|---|---|
| `pass_resolution` | contacts | P1 if pass starts <= 2 h or live; else P2 | `Reads.PassResolutionAttention` | `Control.Contacts.AttentionActions` (acknowledge, resolve) |
| `uplink_blocked` | commanding | P1 <= 2 h / live; else P2 | `Reads.UplinkBlockedAttention` | none |
| `pass_release` | contacts | P1 <= 2 h / live; else P2 | `Reads.PassReleaseAttention` | none |
| `contact_settlement` | contacts | P2 always; `due_at` next/last attempt (U37) | `Reads.ContactSettlementAttention` | `Control.Contacts.AttentionActions` (acknowledge lost, retry manual) |
| `contact_start` | contacts | P1 while `not_started`, P2 `missed`; `due_at` LOS | `Reads.ContactStartAttention` (+ `.Passes`, `.Unrealized`) | `Control.Contacts.AttentionActions` (acknowledge missed) |
| `contact_scid_mismatch` | contacts | P2 (pass is over) | `Reads.ScidMismatchAttention` | `Control.Contacts.AttentionActions` (acknowledge) |
| `ingress_backpressure` | contacts (judgement 1) | source decides `p1` (buffer >= 95 %, recent drop, disk >= 90 %); else P2; `due_at` nil | `Reads.IngressBackpressureAttention` | `Control.Contacts.RuntimeAttentionActions` (acknowledge dropped frames) |
| `archive_quarantine` | contacts (judgement 1) | P2, `due_at` nil | `Reads.ArchiveQuarantineAttention` | `Control.Contacts.RuntimeAttentionActions` (retry, resolve=discard) |
| `job_outcome_unknown` | contacts (judgement 2) | P1 <= 2 h / live; else P2 | `Reads.JobOutcomeUnknownAttention` | `Control.Contacts.RuntimeAttentionActions` (retry, resolve=close) |
| `listener_refusal` | contacts (judgement 1) | source decides `p1`; else P2; `due_at` LOS | `Reads.ListenerRefusalAttention` | none |
| `provider_change` | contacts (Bookings) | P2 approval until deadline then P3; P3 acknowledge or failed; `due_at` deadline | `Reads.ProviderChangeAttention` (`pass_issues` adds ended) | none in S4; its approve/reject/acknowledge routes stay in `ProviderChangeController` (follow-up) |
| `provider_archive` | contacts | P2 | `Reads.ProviderArchiveAttention` | none |
| `provider_ephemeris` | ground_network | P2, grouped by cause | `Reads.ProviderEphemerisAttention` | none |
| `plan_coverage` | contact_planning | source decides `p1` (from first window - 6 h); else P2; `due_at` first window | `Reads.PlanCoverageAttention` | none |
| `expired_group` | commanding | P2; state `info` when nothing went out | `Reads.ExpiredGroupAttention` | `Control.CommandGroups` actor (acknowledge) |
| `activation_apply` | fleet | P1 when the runtime is also not applied (reads `MissionRuntimeStatus`), else P2; supersedes `mission_runtime` | `Reads.ActivationApplyAttention` | none (retry is `Control.Activations.resume`, console's own route) |
| `mission_runtime` | mission_runtime | P1 always | `Reads.MissionRuntimeAttention` | none |
| `model_approval_withdrawn` | models | P2 | `Reads.WithdrawnApprovalAttention` | none |
| `relay_refusal` | telemetry | P2, grouped by relay and cause | `Reads.RelayRefusalAttention` | none |

### ActionQueue kinds (today's `ActionQueue.*Items`, same contract, no actions)

| Kind(s) | Owning area | Priority rule | Read-side module (new unless noted) | Act side |
|---|---|---|---|---|
| `alarm`, `flight_event` | telemetry | P1 critical, P2 caution; `acknowledged?` when all episodes acked; flight events `lead?` | `Reads.AlarmEpisodes.QueueSource` (absorbs `ActionQueue.AlarmItems`); `meta.alarms_truncated` | none (alarm ack stays its own endpoint) |
| `stale`, `never_heard` | telemetry | P2 stale (by plane); P3 never heard | `Reads.FleetStatus.QueueSource` | none |
| `limits_not_configured` | telemetry | P3 | `Reads.MonitoredParameters.QueueSource` | none |
| `command_failed`, `approval` | commanding | P1 failed/indeterminate in lookback; P2 groups awaiting the viewer (uses `viewer_user_id`) | `Reads.Commands.QueueSource` | none |
| `setup` | workspace (judgement 3) | P3 per readiness blocker / not_set_up finding | `Reads.Readiness.QueueSource` | none |
| `change_set_stale` | fleet | P3, > 24 h staged | `Reads.ChangeSetViewer.QueueSource` (absorbs `ChangeSetItems`) | none |
| `missed_pass`, `station` | contacts (judgement 4) | P1 no booked contact within the 6 h horizon else P2; station P1 <= 2 h else P2 | `Reads.ContactStations.QueueSource` (absorbs `ContactItems`; `meta.missed_pass_horizon_s`) | none |

Judgement calls (each is one line of config or the area map; say if you disagree):
1. `ingress_backpressure`, `archive_quarantine`, `listener_refusal` are `contacts`, not `telemetry` or
   `mission_runtime` as the research guessed: each names the pass (it joins realized contacts and
   reservations), and Mission runtime may depend only on Platform while Telemetry may not depend on
   Contacts. Their live state still comes from `Data.Ingress` / `Data.Protocol` (Contacts may depend on
   Mission runtime).
2. `job_outcome_unknown` is `contacts`: it names the pass through `Control.Contacts.ScheduleOperation`.
   The job table stays Platform's; the actor calls `Platform.Jobs`.
3. `setup` stays one source in `workspace` because `Readiness.evaluate` composes findings of many
   areas; splitting the findings by area is a follow-up (needs Readiness per area).
4. Station issues need booked passes (`Passes`), so they sit with Contacts, not Ground network (which
   Contacts depends on, not the reverse).

## 5. Behaviour, ordering, errors (what must not change)

- **Ids:** `Issue.id` is today's wire id for every kind; `{source, key}` is the action URL.
- **Priority and `due_at`:** each source's priority function is moved verbatim from
  `AttentionItems.priority/p1?/due_at`. Golden tests per source (existing `attention_items_test.exs`
  moves to per-source tests with identical assertions) pin them.
- **Sort:** the queue sort key today is `{priority, ack_last, due_at, since, flight_event_first, id}`;
  the merge reproduces it with the flags. A characterization test builds one queue holding every kind
  and asserts the same order before and after (I record it first, from today's code).
- **Names:** one directory call replaces fleet read plus fallback; the member map is identical.
- **Authorization:** `Attention.act` authorizes `:operate_mission` before the actor runs (every action
  does today, either in `actor/2` or in Control), after resolving the source (unknown source is still
  404 first). The 403 bodies keep their messages. Reads gets no write.
- **Error results:** unchanged atoms: `:attention_item_not_found`, `:attention_item_not_open`,
  `:reason_required`, `:contact_start_not_missed`, `{:retry_not_manual, item}`, `:forbidden`;
  anything else is 503 `attention_unavailable`.
- **Transactions:** every write stays in its Control/Data/Platform function, untouched. Only the call
  site moves from web to the Actor.
- **Action inputs** (reason required, <= 200 chars; job retry needs `confirmed: true`, optional note) are
  validated generically from `Source.actions/0` with the same `invalid_params` bodies.
- **`ReadMemo`:** one memo around `load`, as today; shared reads (station index, providers, fleet,
  plan-coverage day) are memoized loaders, so a second source asking is free.
- **Resolved fade:** `resolved_since` per source as today (60 s window).

## 6. API and console

The wire shape is **preserved** (Option A). The per-kind keys (`point`, `condition`, `command`,
`attention`, `missed_passes`, ...) stay in `ActionQueueJSON`, which is the web edge and may know the
wire vocabulary: it takes the envelope from the `Issue` and the kind keys from `issue.fields`, filling
`null` for absent ones exactly as `ActionQueue.Item.new/1` does. The attention `object/2` shape is
produced by each source into `fields.attention`, so pass rows, `GET .../attention/contact_settlement`,
the acknowledge/resolve/retry responses and the provider-change responses are identical.

| | Old | New |
|---|---|---|
| `GET /missions/:m/action-queue` | `ActionQueue.load` over 6 item builders + `Attention.load` | `Platform.Attention.load`, same JSON; adds `actions: [..]` per item (additive) |
| `POST /attention/:source/:id/{acknowledge,resolve,retry}` | web `AttentionActions` dispatch table | `Attention.act`; same routes, bodies, statuses (retry keeps 200 / 202 / `{item, indexed, still_failing}` / `{item, run}` through the `extra` map and an `:accepted` marker in `outcome/4`'s extra) |
| `GET /counts` `attention` | `Reads.Attention.counts` | `Platform.Attention.counts`, same numbers |
| Pass rows (`PassController`), `ProviderChangeController`, `AttentionController.settlement` | `AttentionItems.object/rank/lookups` | `issue.fields.attention`, `issue.priority`, `issue.due_at` |

Option B (rejected for S4): nest source fields under one `detail` and drop the nullable per-kind keys.
It would rewrite `actionQueueReader.ts`, `queue.ts`, `attentionReader.ts` (about 12 k lines under
`features/now`) with no behaviour gain. It is a clean follow-up once the contract exists; say so if you
want it in this node.

Console work in S4: add `actions` to the item reader (optional, decoded), run the `features/now` tests
and `scripts/gate all`. No screen change. Adopting `actions` to replace `attentionVocab.ts`'s hard-coded
source-to-action table is a follow-up.

## 7. Query count, before and after

Measured now (empty mission with seeded read models, every Repo query counted by telemetry, a throwaway
test, not committed):

| Path | Today |
|---|---|
| `Reads.Attention.load` (items + resolved + counts) | 52 |
| `Reads.Attention.counts` (the `/counts` share) | 24 |
| `GET /counts` (whole request) | 50 |
| `GET /action-queue` (whole request) | 127 |
| `Attention.for_passes` for one pass | 9 |

`load` runs each source three times (items, `resolved_since`, `counts`), so it is about 2 x counts.
The contract lets the merge derive the open/acknowledged counts from the issues it already has, so
`load` drops the separate counts pass: expected about 52 - 24 = 28, and the action-queue request about
103. `/counts` keeps `counts/1` (24 for the attention part, unchanged). Counts are derived only for sources
whose test proves `counts(q) == derive(issues(q))`; any source that cannot keeps its own query and is
named in the report. The sources are fixed in number, so cost stays per source, not per spacecraft
(ADR section 5). I will re-run the same harness after and add a ceiling test (action-queue request and
`Attention.load` at or below today's numbers, so a regression fails). If the measurement says a source is
egregious (N+1 or > 50 queries) it goes in the report; no projection is built (ADR: only if measured).

## 8. File mapping

New (Platform): `lib/cadence/platform/attention.ex`, `attention/merge.ex`, `attention/registry.ex`,
`attention/contracts/{issue,resolution,query,action,source,actor,directory}.ex`. Area map:
`"Platform.Attention" => {:attention, :platform}`.

Converted (behaviour added, `items/2` becomes `issues/1`, `Item.new`-style maps become `%Issue{}`):
the 19 `Reads.*Attention` modules above; new `QueueSource` modules (section 4) from `ActionQueue.*Items`.

Act side: `Control.Contacts.AttentionActions` (exists; becomes an `Actor` for four sources),
`Control.Contacts.RuntimeAttentionActions` (new; ingress, quarantine, job; file size), an `Actor` for
`expired_group` next to `Control.Commanding.Groups.ExpiryAcknowledgement`. The existing Control/Data/Platform
write functions stay.

Deleted: `Reads.Attention`, `Reads.ActionQueue` and `Reads.ActionQueue.*` (their naming, source-key
and per-source field helpers move into the owning sources: `ContactStartItem`, `ScidMismatchItem`,
`SourceKeys`), `CadenceWeb.Console.AttentionActions`.
Edited: `ActionQueueController`/`ActionQueueJSON`, `AttentionController`, `PassController`,
`ProviderChangeController`, `Reads.OpsCounts`, `Reads.SpacecraftUplink` (calls its own source), root
`config/config.exs`, area map. No module renames, so no move manifest is needed; the tool is used only if
a helper changes module (then `areas/scripts/S4*/moves.txt`).

## 9. Area map and findings

AM1 baseline `167 cross-area, 8 role, 1 cycle, 0 unmapped`. S4 re-homes the 19 sources and `Reads.JobOutcomeWords`
to their owners (section 4), adds `Platform.Attention`, and removes `Reads.ActionQueue` and its helpers.
Expected: the attention-area edges (about 20 weighted edges such as `ContactStartAttention -> Control.Contacts`,
weight 10) become in-area; the `attention` area keeps one feature. New edges are none (sources reference only
their own area's and upstream features). The report gives the counts.

## 10. Tests

- New, `cadence_platform`: merge (priority order, ack-last, due_at/since nil last, lead, supersession, counts,
  `spacecraft_p1`), registry validation, `act` dispatch with stub source/actor (404, authorize order,
  extra and accepted), `for_passes` attachment.
- Moved, assertions unchanged: every `*_attention_test.exs`, `action_queue_test.exs`, the
  `action_queue/*_test.exs`, the attention-touching `control/contacts` and `uplink_readiness` tests;
  `attention_api_test.exs`, `action_queue_api_test.exs`, `contact_queue_api_test.exs`,
  `provider_ephemeris_api_test.exs`; the root integration test of the registered lists.
- New characterization: one queue of every kind, order equal to today's (recorded first).
- New conformance: every registered source returns `%Issue{}` with priority 1..3 and `counts == derive(issues)`.
- Query-count ceiling test (section 7).
- Console: `features/now` vitest suite, lint, fmt, typecheck, structure checks, `scripts/gate all`.

## 11. Risks

- The sources are 3.5 k lines of hand-shaped maps. The `fields` bag keeps their shape, so conversion is
  mechanical, but a missed key shows as a wire diff: the existing API tests and the golden ordering
  test are the net.
- Deriving counts from issues could differ for a source whose `counts/2` shortcuts (backpressure,
  archive): guarded by the equivalence test, with a fallback to its own counts.
- `activation_apply` reading `MissionRuntimeStatus` adds a (memoized, recorded-snapshot) lookup; the
  `mission_runtime` source reads the same one.
- Pass rows rank with `now` per call today; `Query.now` makes it per load (a pass row now matches the
  queue row exactly, a harmless tightening).

## 12. Split: yes, two nodes, sequential

The two halves share the contract and touch the same files, so they cannot run in parallel.
- **S4a (L): contract and attention sources.** `Platform.Attention` (contract, merge, registry, directory),
  the 19 sources, the actors, `AttentionController`, `PassController`, `ProviderChangeController`,
  `/counts`, deletion of `Reads.Attention`, `AttentionItems` (replaced by an interim `Platform.Attention`
  call from `ActionQueue`, so the queue endpoint keeps working) and web `AttentionActions`.
- **S4b (M): queue kinds and console.** The `QueueSource` modules, `ActionQueue` deletion, `ActionQueueJSON`
  over issues, the `actions` field, console reader and `scripts/gate all`, the ceiling test.

If you prefer one node, the order of commits is the same; I would still land S4a first inside it.

## 13. Decisions I will log on approval
DEC-S4-1 contract in `Platform.Attention`; DEC-S4-2 Source and Actor behaviours with generic `act`;
DEC-S4-3 wire preserved (Option A), `actions` additive; DEC-S4-4 source-to-area map (judgements 1 to 4);
DEC-S4-5 counts derived from issues where proven equal; DEC-S4-6 directory behaviour as the S6 stand-in.

## 14. Questions for you
1. Option A (wire preserved) or B (nested `detail`, large console rewrite)? I recommend A.
2. One node or S4a/S4b? I recommend two.
3. Judgements 1 to 4 (especially backpressure/quarantine/listener in `contacts`).
4. Adding `acknowledged?` and `lead?` to the Issue beyond ADR 5's list.
