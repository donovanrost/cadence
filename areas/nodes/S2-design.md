# S2 design: contacts and contact planning, and the commanding contract

Status: DESIGN (awaiting approval). Base: `areas/integration` at 5eb9d86ef. Paths are under
`apps/cadence_control/lib/cadence/control/` unless noted. Lines re-checked on this base.

Area findings now (checker, on this base): `132 cross-area edges, 7 role edges, 1 cycles, 0 unmapped`.
S2 owns these edges:

| Edge | Files now | After S2 |
|---|---|---|
| `Control.Contacts` -> `Control.ContactPlanning` | 4 | 0 |
| `Control.Contacts` -> `Management.ContactPlanning` | 3 | 0 |
| `Control.Contacts` -> `Management.ApprovedPlans` | 2 | 0 |
| `Control.Providers` (ground network) -> `Control.Contacts` | 4 | 1 (`ProviderGrants`, see Follow-ups) |
| `Control.ProviderEvents` -> `Control.Contacts` | 2 | 1 (`processor.ex` -> `Contacts.ProviderEvents`) |

`Control.MissionProviders -> Contacts` (1 file, `ProviderArchiveReservations`) is not S2's. New edges
(`Contacts -> Providers`, `ContactPlanning -> Providers`, `ContactPlanning -> Contacts`,
`Commanding -> Contacts`) are all allowed by the matrix. No new feature: every move is inside an existing
top-level feature (`Control.Contacts`, `Control.ContactPlanning`, `Control.Providers`), so
`area_map.exs` needs no entry. The cycle count stays 1 (it is every area at once; other nodes own it).

## Decisions to take (each logged as DEC-S2-n at implementation)

- **DEC-S2-1, "same transaction".** `apply_provider_status` is not wrapped in a DB transaction today:
  the reservation is written, then `apply_contact_side_effect` runs in the caller's process, and each
  plan write (`finish_item`, `project_plan`) opens its own `Repo.transaction` (which joins any outer one).
  So "same transaction" in ADR-026 decision 4 means: **a synchronous call in the same process at the same
  call sites, never through the event bus or a job, joining whatever transaction is ambient**. The
  callback preserves exactly that, and a test proves it (see item 2).
- **DEC-S2-2, the unconfirmed-booking half is `Control.ContactPlanning.UnconfirmedBookings`.** The
  `booking_resolutions` table and its `Row` schema stay in Contacts (it is the ledger the conflict half
  reads and writes), so Planning never touches the schema.
- **DEC-S2-3, `OpportunityCapability` becomes `Control.Contacts.OpportunityCapability`** and its secret
  moves to `config :cadence_control, :opportunity_capability_secret`.
- **DEC-S2-4, `release_candidates/3` returns booked, releasable-lifecycle contacts with an open window.**
  The lifecycle rule (`:defined | :active`) is written in Contacts for the batch and stays in Commanding's
  per-contact `ensure_realized_contact_releasable/1` (its error shape). The duplication is one three-line
  guard; the E7 split can fold it.

## 1. The five plan-execution functions go to `Control.ContactPlanning`

Source: `contacts.ex:84-216`. Landing places (real bodies, no delegates):

| Function | Moves to | Reason |
|---|---|---|
| `accept_approved_plan/1` | `ContactPlanning` (top, `contact_planning.ex`) | outside callers (tests, simulator) |
| `execute_approved_plan/4` (+ private `expected_approved_plan/2`) | `ContactPlanning` (top) | outside callers; `execute_plan/5` there already wraps it in `FleetRunLock` |
| `list_plan_execution/4` | `ContactPlanning` (top), body is `ContactPlanExecutions.list/4` | `PlanCoverageAttention`, `PlanConfirmation` |
| `plan_state/5` (+ private `unattended_state/5`, `plan_items/3`) | `ContactPlanning` (top), **replacing the existing wrapper at `contact_planning.ex:264-267`** | `PlanCoverageAttention`, tests |
| `approve_and_accept_plan/7` | `ContactPlanning.PlanApproval` as `approve_and_accept/7` | its only callers are `plan_approval.ex:113` and `fleet_automation.ex:337` |

`contact_planning.ex` grows from 405 to about 520 lines (limit 1,000). Delete the five from `Control.Contacts`
and its aliases (`ContactPlanExecutionItem`, `ContactPlanExecutions`, `FleetRunLock`, `ApprovedPlans`,
`ApprovedContactPlan`, `ManagementPlanning`). `Contacts` moduledoc loses "the approved-plan handoff".

Callers to repoint (all verified by grep on the base):
- `contact_planning.ex:257,267` (own wrappers, now direct).
- `contact_planning/fleet_automation.ex:337` (`PlanApproval.approve_and_accept`), `:371`, `:432`.
- `contact_planning/plan_approval.ex:113` (and its moduledoc line 10), `plan_confirmation.ex:246`.
- `apps/cadence_reads/lib/cadence/reads/plan_coverage_attention.ex:119,235` (+ moduledoc line 9).
- Tests/support: `cadence_control/test/support/control/contact_plan_execution_fixtures.ex:183-184`;
  `cadence_reads/test/.../contact_planning/{fleet_planner_test.exs:481,564,621, contact_plan_executions_test.exs:187-188,890}`;
  `cadence_simulator/test/cadence_simulator/contact_scheduling_integration_test.exs:187,208,284`.

Also delete the S4-stranded facade functions in `contacts.ex` (S4a notes them as test-only):
`acknowledge_missed_contact_start/3`, `acknowledge_lost_settlement/3`, `retry_contact_settlement/3`,
`acknowledge_scid_mismatch/3`, `acknowledge_booking_conflict/3`, `resolve_booking_conflict/4`. Verified by
grep: their only callers are tests (`cadence_reads/test/.../contacts/{contact_start_test:415,
realization_failure_test:155, contact_settlement_test:748,755, scid_mismatch_test:226,
booking_resolutions_test:336,341}`), which repoint to the owning modules (`AttentionActions.*`,
`BookingResolutions.*`), plus comments in five Reads modules (`contact_start_attention.ex:126`,
`contact_settlement_attention.ex:156,177`, `scid_mismatch_attention.ex:97`, `pass_resolution_attention.ex:6-7`)
that get reworded. `contact_start_window_state/3` stays (two non-test Reads callers). The
`reads_writes_test.exs:61` string is a fixture source for the checker, not code; left alone.
`acknowledge_provider_change` / `approve_provider_change` / `reject_provider_change` stay (the
`ProviderChangeController` still calls them).

## 2. The booking-outcome callback

**Defined where.** `Cadence.Control.Contacts.Contracts.BookingOutcomeListener` (behaviour, in Contacts'
Contracts so a Planning module may name it):

```elixir
@callback booking_settled(ProviderReservation.t()) :: :ok | {:error, term()}
@callback booking_lost(ProviderReservation.t()) :: :ok | {:error, term()}
```

The current `booking_settled/2`/`booking_lost/2` take an `opts` that no caller ever passes (verified:
no caller outside `provider_reservations.ex`), so the callbacks are arity 1 and the `opts` plumbing in
`each_projected` goes away (it only reached `now(opts)` defaults). The moduledoc carries
`Inversion (DEC-SP-4): config :cadence_control, :booking_outcome_listeners`.

**Dispatched where.** New `Cadence.Control.Contacts.BookingOutcomes` (small registry, like
`ActivationParticipants`): `settled/1` and `lost/1` read
`Application.get_env(:cadence_control, :booking_outcome_listeners, [])` and call each listener in list
order, halting on the first `{:error, _}` (the same `:ok | {:error, reason}` the poll path already
returns). `Contracts` stay env-free (contracts purity); only the registry reads config.

**Implemented where.** The existing `Control.ContactPlanning.BookingOutcomes` stays, gains
`@behaviour BookingOutcomeListener`, renames its functions' arity (`booking_settled/1`, `booking_lost/1`),
and keeps its body (`items_in`, `each_projected`, `ContactPlanExecutions.finish_with_reservation`,
`finish_item`, `project_plan`) untouched. Both modules named `BookingOutcomes` would confuse: rename the
Planning one to `Control.ContactPlanning.BookingOutcomeListener` (move manifest rule), keeping the
registry as `Contacts.BookingOutcomes`.

**Registered where.** `config :cadence_control, :booking_outcome_listeners,
[Cadence.Control.ContactPlanning.BookingOutcomeListener]` in the root composition block
(`apps/cadence/config/config.exs`, next to `:activation_participants`, line ~98) and in
`apps/cadence_control/config/test.exs` (which already repeats the participants list, line 36) so the
Control, Reads and web suites that run plan execution see it. A missing registration would silently drop
outcomes, so a root composition test asserts the registry is non-empty and names the Planning listener
(`apps/cadence/test/cadence/root/integration/`).

**Call sites repointed** (`contacts/provider_reservations.ex`): drop alias `ContactPlanning.BookingOutcomes`
(line 18); lines 1309, 1370-1374, 1382-1383 call `BookingOutcomes.settled/1` / `lost/1` in exactly the same
`with` positions (settled after materialize; lost then settled on cancel/fail/reject paths; settled alone
for a non-lost rejection).

**Proof it runs in the same place as today** (new `cadence_control/test/.../contacts/booking_outcomes_test.exs`):
1. A stub listener (registered for the test) sends the caller's `self()` and records
   `Repo.in_transaction?()`; `apply_provider_status` returns only after the message is in the mailbox, from
   the caller's pid, with `in_transaction?` equal to the ambient state (false for a plain call).
2. Join test: run `apply_provider_status` for a confirmed reservation with an `uncertain` item inside
   `Repo.transaction(fn -> ...; Repo.rollback(:undo) end)`; after the rollback the item is still
   `uncertain` and the plan unchanged. This only holds if the outcome ran on the ambient connection
   synchronously (an event-bus or job design would fail it).
3. Error propagation: a failing listener makes `apply_provider_status` return the same `{:error, reason}`.
4. The existing end-to-end tests pin behaviour unchanged: `contact_plan_executions_test.exs` (items
   settle on a late confirmation, `booking_lost` at `:336`), `projection_race_test.exs`,
   `reservation_window_truth_test`, `provider_reservation_reconciler_test`, `booking_resolutions_test`.

## 3. Booking resolution split

The 564-line `Contacts.BookingResolutions` has two halves. After the split:

**Stays in Contacts** (`contacts/booking_resolutions.ex`, the conflict ledger; `Row` stays at
`Control.Contacts.BookingResolutions.Row`, so Reads' `pass_resolution_attention.ex` and the two web tests
need no change): `provider_answered/1` and `provider_answer_refused/4` (called from
`provider_reservations.ex:1002,1007`), `react/2`, `close/4`, `raise_conflict/3`, `latest/1`, `answer/1`,
`provider_message/1`, `acknowledge_conflict/3`, `resolve_conflict/4`, `transition/5`, `conflict_actor/2`,
`marker/0`, `changed/2`. New small API used by Planning, all one-statement bodies:
- `record/2` (insert; returns `{:ok, Contracts.BookingResolution}`; maps the unique constraint to
  `{:error, {:booking_already_resolved, nil}}` exactly as `insert/1` does) taking the item's ids, the
  reservation, and `%{action, outcome, note, provider_reference, actor, provider_answer}`; it builds the row
  attrs (`row_attrs/6`, `station_ref/1` move here, so `station_ref` stops being a public `@doc false`).
- `for_item/1` (the `Repo.get_by(Row, contact_plan_execution_item_id: ...)` of `unconfirmed/2`).
- `cancel_failed/2` (the `cancel_conflict` update, returning the refreshed resolution).

`Contracts.BookingResolution` (new, in `Contacts.Contracts`) carries `booking_resolution_id, actor_document,
note, provider_reference, inserted_at, conflict`, which is everything `BookingResolutionController.reply/1`
reads (it reads `actor_document`, `inserted_at`, `note`, `provider_reference`), so the controller's response
is byte-identical. `Contacts` (top) exposes the reservation operations Planning needs:
`reconcile_provider_reservation/2` (`ProviderReservationReconciler.reconcile_reservation`, default of the
`:reconcile` opt), `attest_provider_booking/2` (`ProviderReservations.attest_booking`),
`put_operator_resolution/2` (`ProviderReservations.put_operator_resolution`), `cancel_provider_booking/4`
(`ProviderBooking.cancel`, default of the `:cancel` opt); `fetch_provider_reservation/3` already exists.

**Moves to Planning** (`contact_planning/unconfirmed_bookings.ex`, about 260 lines): `resolve/6`,
`authorize/1`, `input/2`, `text/1`, `unconfirmed/2` (uses `Management.ContactPlanning.confirmation_overdue?`,
which is Planning's own authoring module), `fresh_read/2`, `refetch/1`, `settle_from_provider/4`,
`settle_item/3`, `apply_action/5`, `record_not_booked/2`, `finish_not_booked/4`, `project/2`,
`marker_document/1` (a function of the contract struct instead of `Row`). It calls
`ContactPlanExecutions.{fetch_item, finish_item, finish_with_reservation, project_plan}` directly (same
feature) and the Contacts API above. Public name: `ContactPlanning.resolve_booking/6` (a top-module
function whose body is the resolve pipeline, or a one-line call into `UnconfirmedBookings`, as the top
module does for `PlanApproval`); `Contacts.resolve_booking/6` is deleted.

**Transactions and errors stay identical.** Every `Repo.transaction` block keeps its exact contents and
order (`settle_from_provider`, `apply_action(:booked)`, `record_not_booked`, `finish_not_booked`): the
inserts and reservation writes now happen through Contacts functions called inside the same block, on the
same `Repo`, so they join it. Same error terms (`:forbidden`, `{:invalid, ...}`, `:booking_not_unconfirmed`,
`{:booking_already_resolved, actor}`, `:booking_not_found`), same `Policy.authorize(:approve_contact_plans)`,
same audit/attention publish (`changed/2` still called after `{:ok, _}`; Planning calls
`ScopedReadUpdates.publish(:attention_changed, ...)` itself, it is a Platform call).

Repoint: `apps/cadence_web/.../booking_resolution_controller.ex:24` (`ContactPlanning.resolve_booking`; it
already aliases `ContactPlanning` for `booking_item`, and drops the `Contacts` alias);
`contacts/attention_actions.ex:19,48,51` (unchanged, still conflict half). Tests: `booking_resolutions_test.exs`
(344 lines, reads app) keeps its file; tests at `:83,123,172,192` call `ContactPlanning.resolve_booking`, the
rest stay on `BookingResolutions`. Docs: `docs/apogee/domain/booking-resolutions.md` module names.

## 4. `OpportunityCapability` to the booking side

`Management.ContactPlanning.Contracts.OpportunityCapability` becomes `Control.Contacts.OpportunityCapability`
(move tool; file `contacts/opportunity_capability.ex`; not under `Contracts` because it reads config).
Merge `sign_opportunity/2`, `verify_opportunity/2` and `opportunity_secret!/0` (`contact_planning.ex:220-235`
in Management) into it as `sign/2` and `verify/2`, reading `Application.get_env(:cadence_control,
:opportunity_capability_secret)` with the same >= 32-byte check and the same raise message; the
primitives keep their `(payload, secret, opts)` shape internally. Delete the three functions from
`Management.ContactPlanning` (and its alias).

Callers: `contacts/schedule_commands.ex:153,342` (drop `ManagementPlanning` alias, line 3);
`apps/cadence_web/test/cadence_web/single_bookings_test.exs:148,153`;
`apps/cadence_reads/test/.../contacts/provider_scheduling_test.exs:270`. Config key move
(`:cadence_management` -> `:cadence_control`): `apps/cadence_management/config/{dev,test}.exs` lines 3-6
to `apps/cadence_control/config/{dev,test}.exs`, and `apps/cadence_web/config/runtime.exs:42-47` (env var
`CADENCE_OPPORTUNITY_CAPABILITY_SECRET` is unchanged, so deploys and `dev/chaos/lab.py` are untouched).
Test: `cadence_management/test/.../contact_planning/opportunity_capability_test.exs` moves to
`cadence_control/test/cadence/control/contacts/opportunity_capability_test.exs`, same assertions. The
reads/web test configs reach the control config through the layer imports (`layer.exs`), to be confirmed
when the key is moved (a missing key would fail the signing tests loudly).

## 5. `ProviderScheduling` and `ProviderClients` to `Control.Providers`

Both are self-contained (verified: no alias into other Contacts internals; they already use
`Control.Providers.{Opportunity, ProviderContext, Contracts.ProviderError}` and `Control.ProviderEvents.Event`).
Manifest `areas/scripts/S2/moves.txt`:

```
Cadence.Control.Contacts.ProviderClient          -> Cadence.Control.Providers.Client
Cadence.Control.Contacts.ProviderClients.*       -> Cadence.Control.Providers.Clients.*
Cadence.Control.Contacts.ProviderScheduling.*    -> Cadence.Control.Providers.Scheduling.*
```

(`Clients.{Registry, Definition, OutboundGuard, SimulatorHTTP, SimulatorHTTP.Request}`, `Scheduling` and
`Scheduling.RoutePins`; test modules follow by the tool's `<Old>Test` rule: `registry_test`,
`outbound_guard_test`, `simulator_http_test`, `provider_scheduling_archived_test`, `provider_client_contract_test`,
`provider_scheduling_test`.) The names `Providers.Client`, `Providers.Clients`, `Providers.Scheduling` do not
exist today. Hand edits after the tool, expected: none; I will grep for string forms (the registry is
keyed by module in `ExtensionCatalog` and `extensions/registry_test`, both aliased, not strings) and for
`planes:keep-name`. Callers the tool rewrites: `providers.ex:11`, `provider_events/poller.ex:6`,
`uplink_qualification/booking.ex:10`, `contacts/{schedule_commands, single_bookings/search,
single_bookings/routes, provider_booking, provider_reservation_reconciler, pass_results}.ex`,
`contact_planning/{contact_plan_executions, fleet_search, planner}.ex`, `providers/{ephemeris_uploads,
fleet_opportunity_search}.ex`, `application.ex:18`, `apps/cadence/lib/cadence/extension_catalog.ex:13-14`,
`dev/reflect_orbital/{configuration,activation}.exs`, the simulator tests/fixtures, `FakeProviderClient`
(`@behaviour`), and four docs (`docs/how-to/add-a-provider-adapter.md`,
`docs/how-to/add-a-product-application-or-typed-extension.md`, `docs/developer-architecture-guide.md:217,573`).
This is the largest mechanical diff of the node; it is committed alone, before any behaviour change.

## 6. `Contacts.command_window/4` and the batched `release_candidates/3`

**Move.** `Control.Commanding.CommandWindow` -> `Control.Contacts.CommandWindow` (move tool; tests
`command_window_test.exs` in reads and `reservation_window_truth_test.exs` in control follow, with their
module-name changes only). It keeps `check/4`, the reasons and the rules (`@moduledoc` kept, reworded to
Contacts' voice).

**Contract (public, in `Control.Contacts`):**

```elixir
@spec command_window(binary(), binary(), RealizedContact.t(), DateTime.t()) ::
        :ok | {:error, {:command_window_closed, binary(), :outside_pass | :uplink_leg_dropped}}
@spec release_candidates(binary(), binary(), DateTime.t()) :: [RealizedContact.t()]
```

`command_window/4` is `CommandWindow.check/4` (same two point reads, a hand-started contact with no
scheduled contact is open, a missing scheduled contact or reservation is open). `release_candidates/3`
returns the mission's realized contacts that are in `:defined | :active`, have a `scheduled_contact_id`,
and whose command window is open at `at`, unsorted (Commanding keeps `dispatch_contact_sort_key/1`).

**Batch implementation (3 reads, independent of N).** In `Contacts.CommandWindow.candidates/3`:
1. realized rows: `ContactStore.list_release_candidates(org, mission)` (new): the existing `list_realized`
   query plus `lifecycle_state in [defined, active]` and `scheduled_contact_id is not null`.
2. scheduled windows: `ContactStore.fetch_scheduled_many(org, mission, ids)` (new, chunked by 500 like
   `fetch_realized_many`): `%{scheduled_contact_id => ScheduledContact}`.
3. reservations: `ProviderReservations.fetch_many(org, mission, ids)` (new, same shape) for the ids in
   `metadata["provider_reservation_id"]`.
Each contact is then judged in memory by the same predicates (`started?`, `ended?`, `UplinkLegs.dropped?/1`).
Skips Step 3 when no candidate carries a reservation id, and Step 2 when none are booked.

**Commanding stops reading internals.** `release_target_selection.ex:19` calls `Contacts.command_window/4`;
`resolve_dispatch/4` (`:45-52`) becomes:
```
target = ReleaseTargetGuard.target(...) (as today; nil short-circuits to the same no_release_target error, no further reads)
candidates = Contacts.release_candidates(org, mission, at)
owners = ReleaseTargetGuard.owners(org, mission, candidates |> flat_map(& &1.source_endpoint_refs))
filter ReleaseTargetGuard.contact_owned(target, c, owners) == :ok ; sort; reduce_while as today
```
`ReleaseTargetGuard.contact_owned/3` and `owners/3` already exist (used by `brief.ex`), so the guard's
own per-contact `SourceEndpoints` read is batched with the same rule. `ensure_realized_contact_releasable/1`
stays for `fetch_realized_contact/4` (error term unchanged). `Commanding` then references no
`ProviderReservations` or `UplinkLegs`; the research's `Contacts.fetch_realized_contact(s)`,
`fetch_scheduled_contact` (group_release `window/3`, start/end only), `start_realized_contact` and `Facts`
stay as the contract.

## 7. Release target selection uses the batch; the query-count proof

Same results, fewer queries. Per `resolve_dispatch` today, for N realized contacts in the mission: 1 list,
then for each booked releasable contact 1 `SourceEndpoints` read (guard), 1 scheduled-contact read and
1 reservation read (window): about 1 + 3N. After: 1 target read + 3 candidate reads + 1 owners read,
constant. (Short-circuit order today evaluates the guard before the window; both are pure predicates
joined by `and`, so the surviving set is the same.)

Tests (new, `cadence_control/test/cadence/control/contacts/release_candidates_test.exs` plus additions to
`commanding/release_target_contact_test.exs`):
- **Result-set oracle.** Seed one mission with: a booked active contact in its pass; booked, past its end;
  booked, not yet started; booked with the uplink leg dropped (accepted provider change); hand-started
  (no scheduled contact); `defined` and `active` and `completed` lifecycles; a contact on another
  spacecraft; a booked contact whose reservation row is absent. Assert `release_candidates(org, m, at)`
  (as a set) equals the old rule computed in the test from the primitive API
  (`list_realized_contacts |> filter(scheduled != nil and lifecycle in [defined, active] and command_window(...) == :ok)`),
  and that `command_window/4` itself still returns the same reasons (the two existing tests).
- **Dispatch equivalence.** `resolve_dispatch` returns the same contact/path/binding as before for the
  existing `release_target_contact_test` scenarios (they run unchanged).
- **Query count.** Attach `[:cadence, :repo, :query]` telemetry (pattern at
  `cadence_management/test/.../change_set_lanes_test.exs:175`). Assert the count for `release_candidates/3`
  is the same (<= 3) with 1, 5 and 20 booked contacts, and that `resolve_dispatch/4` stays constant
  (a pinned upper bound, measured on the old code first and recorded in the test's comment) while the old
  shape grew linearly. Both assertions use the same seeded fixtures.

## Order of work, tests, split

Commits, each green on its own: (a) manifest + move tool for item 5, nothing else; (b) move
`CommandWindow` and `OpportunityCapability` (small manifest, plus the config key); (c) items 1 and
facade deletions; (d) items 2 and 3; (e) item 6 and 7 with the query tests; (f) gate, node report.

Targeted test files (before the gate): control `contacts/` (all), `contact_planning/`,
`provider_events/`, `management/providers_test`, `commanding/release_target_contact_test`,
`reservation_window_truth_test`; reads `control/contacts/{booking_resolutions, provider_scheduling,
provider_booking, provider_archive_reservations, contact_start, realization_failure, contact_settlement,
scid_mismatch}_test`, `control/contact_planning/{contact_plan_executions, fleet_planner}_test`,
`control/commanding/{command_window, release, dispatcher}_test`, `ephemeris/findings_test`,
plan-coverage tests; web `booking_resolution`, `single_booking*`, `attention_api`, `action_queue_api`,
`mission_providers_api`; simulator `contact_scheduling_integration` and provider integration tests
(they carry the module renames); management `contact_planning` and the root
`apps/cadence/test/.../extensions/registry_test`. `scripts/gate backend` (no frontend or API shape change:
the controller response is byte-identical, so `gate all` is not needed).

**Split?** Not required. If the orchestrator wants parallelism: S2a = items 1-4 (Contacts <-> Planning
cycle), S2b = items 5-7 (Providers move, commanding contract, N+1). They overlap only in
`contacts/schedule_commands.ex`, `contacts/provider_reservations.ex` and `contacts.ex`, which merge
line-wise; S2b's move should merge first because its tool run touches the most files. I recommend one node,
in the commit order above.

## Risks

- The callback silently unregistered (config missed in one test app): covered by the registry test and by
  adding the key to the Control test config; the Reads/web suites import Control's layer config.
- `release_candidates/3` returning a different set: pinned by the oracle test; edge cases kept (missing
  scheduled contact or reservation reads as open).
- Moving the secret key: the signing tests fail loudly if a config import misses it.
- The move tool and string literals: `provider_scheduling_*` strings in console reason maps
  (`frontend/.../plan-reasons.ts`, `provider_scheduling_route_not_ready`) are error codes, not module names;
  they must not change (grep-check after the tool run).

## Follow-ups (not in S2)

- `Control.Providers -> Contacts.ProviderGrants` (revoking a grant marks reservations for review) is a
  wrong-way edge for ground network; it needs a callback like decision 4 (E8 or S-later).
- `Control.ProviderEvents -> Contacts.ProviderEvents`, `Control.MissionProviders -> ProviderArchiveReservations`
  have the same shape.
- Planning still calls `ProviderBooking.reserve`, `UplinkLegs.for_booking`, `SingleBookings.*`,
  `ProviderReservations.fetch` on Contacts internals; the allowed direction, but they should go through
  the Contacts top module at E7 when the four-way split names the booking API.
- The lifecycle duplication of DEC-S2-4.
