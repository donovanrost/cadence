# C1 ◆ `Control.Contacts` four-way split in place, pass contributions: design
Status: DESIGN

Brief: `X0-design.md` section 9 "C1", Appendix B, the C1 edges of section 8, D-8 / DEC-X0-8, `research/contacts.md`
section 4. Read with S1b (`ActivationParticipant`, `ConfigUses`), S2 (`command_window/4`, `release_candidates/3`,
DEC-S2-4), S4/S4b (attention actions), W1 (`MissionProcess`), G1b (listener keys, DEC-G1b-1), BUG-X0-1.
Everything was read at `areas/integration` f91b73ae2 (71 lib files under `control/contacts/`, 15,528 lines, plus
`contacts.ex` 534 lines with 58 public names in 73 clauses; 41 test files). The architecture check was run first
and gives the "before": 23 cross-area edges, 1 role edge, 1 cycle, 0 unmapped.

## 0. Summary

1. **Four sub-features, in this dependency order (lowest first): `Schedule` < `Bookings` < `Settlement` < `Execution`.**
   Calls go only downward. `Schedule` is the contact ledger and its clock (`ContactStore` with scheduled, realized and
   action rows, the contact contracts, the runtime handoff to Data, the scheduler). `Execution` is the realized-contact
   engine that triggers settlement, and is the top. This differs from Appendix B in four places (section 1.2) because
   the ledger cannot be split by row and `ContactLifecycle` calls the settler.
2. **Four edges point upward in today's code. Each is removed, none is kept** (section 2):
   `ProviderReservations` -> `ContactLifecycle.cancel_scheduled` becomes a second `BookingOutcomeListener`;
   `Scheduler` -> `ContactLifecycle.reconcile` becomes a one-module port (G1b style); `Runtime` -> `ProviderReservations`
   becomes a lookup function passed down by `Execution`; `Runtime` -> `ListenerRefusals` is an unused delegate and is deleted.
3. **Every one of the 58 public names of `Control.Contacts` has a new owner** (section 3). `contacts.ex` is deleted. No
   delegate and no alias survives; callers (about 30 lib files, 130 test files, 5 dev scripts) call the owning top module.
   Planning's, Commanding's, web's and `PlatformBindings`' calls into Contacts internals go through new top functions of
   `Bookings`, `Execution` and `Settlement` (section 4).
4. **Pass contributions** (section 6): behaviour `Cadence.Contribution.PassContribution` in `packages/cadence_contributions`
   (one callback `decorate/3`, one optional `attention_fields/1`), registry `Cadence.Reads.PassContributions` (new Reads
   feature, Contacts area), implemented by `Reads.PassUplink` (Commanding) and `Reads.PassBooking` (Contact planning), key
   `config :cadence_reads, :pass_contributions` in the root block. `Reads.Contacts.UplinkPasses` and `GroupPasses` move to
   Commanding (new Reads features `UplinkPasses`, `GroupPasses`). The four Reads edges named for C1 go.
5. **Behaviour is unchanged** (section 9): same queries, same order of effects, same transaction boundaries and error
   tuples. The one fold (DEC-S2-4, section 5) keeps every error shape.
6. **Mechanics:** one pure-move commit by manifest (section 7), then hand edits. Area map: `:split` retired, four entries
   added, three Reads entries added (section 8). Expected area findings: 23 -> 19 cross-area edges, 0 new.
7. **Recommendation: split into C1a (Control: sections 1 to 5, 7, 8) and C1b (Reads and web: section 6), sequential**
   (section 11). Decisions for you are in section 12.

## 1. The four sub-features

### 1.1 Assignment of every file (71)

Module names relative to `Cadence.Control.Contacts` today; the new namespace is `Cadence.Control.<Sub>`.
Lines in the second column. Top module of each sub-feature: `Cadence.Control.Schedule`, `Bookings`, `Settlement`,
`Execution`, with `Contracts.*` under it.

**Schedule: the contact ledger, its runtime handoff and its clock (21 files, 3,736 lines)**

| Module | Lines | Note |
|---|---|---|
| `ContactStore` | 764 | both sides stay whole: `persist_realization/…` is one `Multi` over realized and scheduled rows |
| `ContactStore.ScheduledContactRow`, `.RealizedContactRow`, `.ContactActionRow` | 183, 115, 93 | |
| `Contracts.ScheduledContact`, `.RealizedContact`, `.ContactAction`, `.ContactStartFailure` | 114, 85, 65, 182 | `ContactStore` and the rows need all three; `AttentionActions` (Settlement) and `Execution` read `ContactStartFailure` |
| `Contracts.Facts`, `.OperationalEvents`, `.KnownAtom` | 19, 215, 147 | shared items, settled in 1.3 |
| `Validation` | 117 | shared item, settled in 1.3 |
| `ScheduledContactRevision`, `ScheduledContactRevisions`, `Store.ScheduledContactRevisionRow` | 55, 85, 62 | |
| `ContactRuntimeConfig` | 339 | |
| `Runtime` | 282 | the spec handed to Data and the calls into `Data.Runtime`/`IngressJournal`; used by `Execution` and `Settlement` |
| `OpenContacts` | 27 | a ledger query (realized rows `defined`/`active`) |
| `Scheduler`, `SchedulerReadModel`, `MissionProcess` | 620, 107, 60 | the per-mission scheduler and its wakeup arithmetic; `ContactStore` notifies it |

**Bookings: provider reservations and everything that touches one (33 files, 8,003 lines)**

| Module | Lines |
|---|---|
| `ProviderBooking` | 605 |
| `ProviderReservations`, `Store.ProviderReservationRow` | 1,728, 427 |
| `ProviderReservationReconciler` | 312 |
| `ProviderReservationChange`, `ProviderReservationChanges`, `Store.ProviderReservationChangeRow`, `ReservationChange`, `ReservationActivity` | 105, 970, 102, 57, 63 |
| `ProviderChangeApproval`, `ProviderChangeApprovals`, `Store.ProviderChangeApprovalRow` | 68, 152, 61 |
| `SingleBookings`, `.Occupancy`, `.Routes`, `.Search`, `SearchOutputBound` | 309, 170, 99, 302, 37 |
| `ScheduleCommands`, `ScheduleOperations`, `ScheduleOperation` (the `contact_schedule_operations` row), `ScheduleCancellations` | 426, 406, 20, 37 |
| `UplinkLegs`, `LateUplink`, `ReservationContactRepair`, `OpportunityCapability` | 325, 97, 165, 102 |
| `BookingResolutions`, `BookingResolutions.Row`, `BookingOutcomes` | 340, 93, 29 |
| `ProviderEvents`, `ProviderGrants` | 93, 18 (the `:reservation_listener` and `:grant_revocation_listener` implementations) |
| `Contracts.ProviderReservation`, `.BookingResolution`, `.BookingOutcomeListener` | 228, 34, 23 |

**Settlement: what is recorded after a contact ends (9 files, 1,983 lines)**

`ContactSettler` 245, `ContactSettlement` 406, `JournalReclaim` 251, `ScidMismatch` 202, `ListenerRefusals` 87,
`PassResults` 294 (+ `.Outcome` 117, `.Row` 69), `AttentionActions` 312.

**Execution: the realized-contact engine (8 files, 1,806 lines)**

`ContactLifecycle` 927, `StartFailures` 39, `RealizationFailure` 88, `CommandWindow` 140, `RuntimeAttentionActions` 147,
`ProviderArchiveReservations` 273 (the `:archive_listener` implementation), `ConfigUses` 151, `ActivationParticipant` 41.

**Separate features, unchanged** (`UplinkQualification` 3 files, `UplinkReadiness`, `PassResultsCloseOut`,
`ContactsSupervisor` and its `Composition`/`ProcessNamespace`): they stay `Cadence.Control.*` and keep their area-map
entries. Their calls into the old top module and into Contacts internals change (section 4).

### 1.2 Where this differs from Appendix B, and why

| Appendix B | Here | Reason |
|---|---|---|
| `ContactStore` "both sides" in Schedule with `RealizedContactRow` in Execution | all of `ContactStore` and `Contracts.RealizedContact`, `.ContactStartFailure` in Schedule | `persist_realization` writes both rows in one `Multi`; `ScheduledContactRow.realized_changeset` takes a `RealizedContact`. Splitting makes Schedule depend on Execution's contract and Execution on Schedule's store: a cycle. The ledger is one thing. |
| `Runtime`, `OpenContacts`, `ListenerRefusals` in Execution | `Runtime`, `OpenContacts` in Schedule; `ListenerRefusals` in Settlement | `ContactSettler` and `JournalReclaim` call `Runtime` (14 call sites) and `ContactLifecycle` calls the settler, so `Runtime` must sit below both. `ListenerRefusals` is what the settler records and `Runtime.second_connections_refused` (its only other user) is dead (2.4). |
| `ProviderArchiveReservations` in Bookings | in Execution | it ends the mission's live contacts and hands them to the settler (`ContactLifecycle.cancel_scheduled_for_archive`, `ContactSettler`); upward from Bookings. |
| `ScheduleCancellations` in Schedule, `ConfigUses`/`ActivationParticipant` in Schedule | `ScheduleCancellations` in Bookings; `ConfigUses`, `ActivationParticipant` in Execution | `ScheduleCancellations` calls `ProviderBooking.cancel`. `ConfigUses` reads reservations ahead and open contacts, and takes `Scheduler.notify`: it is a consumer of three sub-features. `Contacts.Schedule.ActivationParticipant` in X0 section 6 becomes `Contacts.Execution.ActivationParticipant`; its slot in the registered list does not move (HOLD order, DEC-S1-2). |
| `CommandWindow`, `RuntimeAttentionActions` in Execution | same | confirmed. `CommandWindow` reads Bookings (downward). |
| `AttentionActions` in Settlement | same | it reads reservations (Bookings) and rows (Schedule), calls nothing in Execution. |

`Schedule` is therefore the largest honest name for "the ledger of scheduled and realized contacts, how they reach
Data and what wakes them". The moduledoc says so; the names stay (`Schedule.fetch_realized_contact/3` reads oddly,
but a delegate in `Execution` would be exactly what the rules forbid).

### 1.3 The shared items

| Item | Home | Why |
|---|---|---|
| `ContactStore` | Schedule | 1.2 |
| `Contracts.Facts` | Schedule | published by `ContactStore.notify_contact_changed` only; subscribers are Commanding (`ContactFactConsumer`), web (`ContactChanges`) and Reads (`FactConsumers.Domain`), all repointed by name |
| `Contracts.OperationalEvents` | Schedule | the ledger writes the contact interval events; the vocabulary registered in `:operational_event_vocabularies` is renamed (root block and Control `test.exs`) |
| `Contracts.KnownAtom` | Schedule | used by `ScheduledContact`, `ContactAction`, `RealizedContact` (Schedule) and `ProviderReservation` (Bookings, downward) |
| `Validation` | Schedule | used by `ContactStore`, `ContactRuntimeConfig`, `ContactLifecycle` |

### 1.4 The dependency graph

Cross-sub-feature module references, counted from the files (aliases resolved), after the assignment above:

| From -> to | References | Direction |
|---|---|---|
| Bookings -> Schedule | 23 | down |
| Settlement -> Schedule | 19 | down |
| Settlement -> Bookings | 4 (`AttentionActions` -> `BookingResolutions`, `ProviderReservationRow`; `PassResults` -> `ProviderReservation`, `ProviderReservationRow`) | down |
| Execution -> Schedule | 21 | down |
| Execution -> Bookings | 5 (`CommandWindow` -> `ProviderReservations`, `UplinkLegs`; `ConfigUses` -> `ReservationActivity`; `ProviderArchiveReservations` -> `ProviderReservationRow`) | down |
| Execution -> Settlement | 4 (`ContactLifecycle` -> `ContactSettler`, `ContactSettlement`, `JournalReclaim`; `ProviderArchiveReservations` -> `ContactSettler`) | down |
| Schedule -> anything | 4 today, 0 after section 2 | |
| Bookings -> Settlement or Execution | 1 today (`cancel_scheduled_contact`), 0 after section 2 | |

The 76 downward references to sibling internals (rows and `ContactStore` reads, the settler, `UplinkLegs`) are kept: they
are same-area references between sealed features, the informational count that AZ addresses (X0 section 11). The ones
that reach a row schema across sub-features are listed in the follow-ups so AZ can decide per case. No `Contracts` type
is added for them and no delegate. The upward four are removed below.

## 2. The four upward edges

### 2.1 Bookings -> Execution: a lost booking cancels its contact through a listener

Today `ProviderReservations.release_contact/2` and the `:rejected` clause of `apply_loss_side_effect/1` run
`cancel_scheduled_contact(reservation, state)` (private; reads the scheduled contact, then calls the public
`Contacts.cancel_scheduled_contact/4`, which is `ContactLifecycle.cancel_scheduled`), then `BookingOutcomes.lost`, then
`BookingOutcomes.settled`.

- New module `Cadence.Control.Execution.LostBookingContacts`, `@behaviour Cadence.Control.Bookings.Contracts.BookingOutcomeListener`.
  `booking_lost/1` is the body of that private function (same `Schedule.fetch_scheduled_contact` read, same `:scheduled` /
  `:realized` + `realized_running?` branches, same `Execution.cancel_scheduled_contact/4` call with the same `actor`,
  `reason: "provider_#{state}"` and metadata). `booking_settled/1` returns `:ok`. `state` is `reservation.lifecycle_state`, which
  is what both call sites pass today.
- `provider_reason/1` (pure, on the struct, the provider's words and code) moves to `Contracts.ProviderReservation.provider_reason/1`
  so the listener can call it.
- `ProviderReservations` calls `BookingOutcomes.lost(reservation)` where it called `cancel_scheduled_contact` and then
  `lost`. `BookingOutcomes` already runs listeners in registration order, stops at the first error and returns it, so
  registering the Execution listener first reproduces "cancel the contact, then fail the plan item, error stops both".
- Registered `config :cadence_control, :booking_outcome_listeners, [Cadence.Control.Execution.LostBookingContacts, Cadence.Control.ContactPlanning.BookingOutcomeListener]`
  in the root block and Control's `test.exs`, and pinned in the prod-like root-config test (BUG-X0-1). Order matters, and the
  pin asserts the order.
- Not changed: `release_lost/1` (used by `ReservationContactRepair` and the poll), the `lost?/1` gate, `settled`.
- Rejected: moving `cancel_scheduled` into Schedule. It also stops the linked realized contact, closes its runtime and
  settles (`maybe_stop_linked_realized`, `cancel_scheduled_for_archive`); that is the lifecycle.

### 2.2 Schedule -> Execution: the scheduler asks a registered reconciler

`Scheduler` calls `reconcile/1,2` (`ContactLifecycle.reconcile`) at wakeups and for `reconcile_now`.

- New behaviour `Cadence.Control.Schedule.Contracts.Reconciler`: `reconcile(reference_time) :: {:ok, map()}` and
  `reconcile(mission_id, reference_time) :: {:ok, map()}`. `Cadence.Control.Execution` implements it (`@impl`; its
  `reconcile/1,2` are the old `Contacts.reconcile/1,2`, which call `ContactLifecycle`).
- One module, read with `Application.fetch_env!(:cadence_control, :contact_reconciler)` at the call site (DEC-G1b-1: an
  unregistered port fails loudly). Registered `config :cadence_control, :contact_reconciler, Cadence.Control.Execution` in
  the root block and Control's `test.exs`; pinned by the root composition and config-environments tests.
- The scheduler keeps its process, its options and its summaries; only the module it calls is looked up.
- Rejected: moving `Scheduler` and `MissionProcess` to Execution. `ContactStore.notify_contact_changed` (Schedule) casts to
  the scheduler on every persisted change (2 calls plus `ActivationParticipant`), which is the same upward edge reversed,
  and moving the notification to the event bus changes delivery from a direct cast to a subscription.

### 2.3 Schedule -> Bookings: `Runtime` stops reading reservations

`Runtime.runtime_spec/2` fills `metadata["ground_station_id"]` for a live contact on a materialized TCP path from the
contact's `ground_station_ref`, else from the booked reservation (`booked_station_ref/1`, `ProviderReservations.fetch`),
and only on the intake path (the replay path is `intake?: false` and never reads it).

- `Runtime.start_realized_contact/1` becomes `start_realized_contact(contact, station_ref_fun)`, where
  `station_ref_fun :: (RealizedContact.t() -> binary() | nil)` is called exactly where `booked_station_ref/1` was, so it is
  still lazy (no read unless the earlier conditions hold). `Runtime.start_replay/1` is unchanged.
- The one caller of the intake start is `ContactLifecycle.start_runtime/1` (Execution). It passes
  `&Bookings.booked_ground_station_ref/1`, a new Bookings top function whose body is the old `booked_station_ref/1`
  (including the `scheduled_contact_id` match). Same query, same moment.

### 2.4 Schedule -> Settlement: a dead delegate is deleted

`Runtime.second_connections_refused/3` forwards to `ListenerRefusals` and has no caller (the top module and
`PassContactFields` go through `ListenerRefusals` directly; grep over `apps`, `dev`, `scripts`). Deleted with its alias.
`Runtime.listener_refusals/1,2` (calls into `Data.Runtime`) stay.

## 3. The 58 public names of `Control.Contacts`

`contacts.ex` is deleted in the commit that creates the four top modules. Each function keeps its name, arity and
clauses; only the module changes. The old top module's private `put_organization_scope/2` goes with `persist_scheduled_contact/2`
and `persist_realized_contact/2` to Schedule.

| New owner | Functions (clauses) |
|---|---|
| **`Schedule`** (16 names) | `persist_scheduled_contact/1,2`, `fetch_scheduled_contact/2,3`, `list_scheduled_contacts/1,2`, `list_contact_actions/2,3`, `persist_realized_contact/1,2`, `fetch_realized_contact/2,3`, `fetch_realized_contacts/3`, `list_realized_contacts/1,2`, `next_contact_scheduler_wakeup/2`, `list_contact_scheduler_wakeups/1,2`, `contact_scheduler_projection/1`, `await_scheduler_settled/1`, `resolve_contact_paths/1`, `resolve_contact_paths_many/1`, `list_contact_revisions/2`, `list_open_contacts/2` |
| **`Bookings`** (22 names) | `review_provider_reservation_resolution/3`, `resolve_provider_reservation/4`, `fetch_provider_reservation/3`, `approve_provider_change/4,5`, `reject_provider_change/4,5`, `acknowledge_provider_change/4,5`, `fetch_provider_change_approval/2`, `provider_pass_ended?/2`, `uplink_leg_dropped?/1`, `uplink_leg_drops/3`, `uplink_booking_keys/3`, `execute_schedule_command/4`, `search_single_bookings/3,4`, `single_booking_routes/3`, `reserve_single_booking/3`, `record_booking_resolution/3`, `booking_resolution_for_item/1`, `record_booking_cancel_result/2`, `reconcile_provider_reservation/1,2`, `attest_provider_booking/2`, `put_operator_resolution/2`, `cancel_provider_booking/3,4` |
| **`Settlement`** (9 names) | `scid_mismatch_entries/1`, `scid_mismatch_most?/1`, `scid_mismatch_raised?/1`, `scid_mismatch_lifecycle/2`, `scid_mismatch_retire_after_s/0`, `journal_retention_ms/0`, `contact_start_window_state/3`, `second_connections_refused/3`, `listener_refusals/1` |
| **`Execution`** (11 names) | `command_window/4`, `release_candidates/3`, `reconcile/1,2`, `realize_scheduled_contact/3,4`, `cancel_scheduled_contact/3,4`, `start_realized_contact/1,2,4`, `end_realized_contact_early/3,4`, `stop_realized_contact/2,3`, `abandoned_provider_groups/3`, `abandoned_provider_count/3`, `expired_provider_abandonments/4` |

(16 + 22 + 9 + 11 = 58.) Policy checks stay where they are today: `review_provider_reservation_resolution/3` and
`resolve_provider_reservation/4` keep their `Policy.authorize` and `ResolutionEvidence` steps in `Bookings`; nothing else in
the old top module authorizes.

**New top functions** (each is the body of an internal call that a caller outside the sub-feature makes today; no new
behaviour; the delegates they replace in `SingleBookings` are deleted with the callers repointed):

| Top module | New function | Wraps | Caller |
|---|---|---|---|
| `Bookings` | `booked_ground_station_ref/1` | old `Runtime.booked_station_ref/1` | `Execution` (2.3) |
| `Bookings` | `reserve_provider_booking/5` | `ProviderBooking.reserve/5` | `ContactPlanning.ContactPlanExecutions` (default of its `:reserve` option) |
| `Bookings` | `uplink_leg_for_booking/…` (the arities of `UplinkLegs.for_booking`) | `UplinkLegs.for_booking` | `ContactPlanExecutions` |
| `Bookings` | `fetch_provider_reservation_by_idempotency_key/…` | `ProviderReservations.fetch_by_idempotency_key` | `ContactPlanExecutions` |
| `Bookings` | `booking_display_fields/3` | `ProviderReservations.booking_display_fields` | `ContactPlanning.PlanConfirmation` |
| `Bookings` | `single_booking_occupancy_document/3`, `single_booking_occupancy/4` | `SingleBookings.Occupancy.document/3`, `.live/4` | `ContactPlanning` (`contact_planning.ex`, `FleetAutomation`, `FleetRepairs`) |
| `Bookings` | `provider_reservations_live_on/2` | `ProviderReservations.live_on/2` | `Control.PlatformBindings` |
| `Execution` | `fetch_releasable_contact/4` | the by-id path of `Commanding.ReleaseTargetSelection` (section 5) | Commanding |
| `Settlement` | `close_out_pass_results/2` | `PassResults.close_out/2` | `Control.PassResultsCloseOut` |

`ContactPlanning` is the S2 follow-up ("decide whether Planning's calls into Contacts internals go through a bookings top
module"): yes, in C1, because E8 would otherwise start with five cross-area surface findings.

## 4. Every caller that changes

Counts are files. The move tool rewrites every spelling of a moved module name (aliases, strings, config, docs);
what it cannot do is the old top module's `Contacts.fn(...)`. A repoint script `areas/scripts/C1/repoint.py`
(committed) maps each `Contacts.fn(` / `&Contacts.fn/n` / `Cadence.Control.Contacts.fn(` to its owner from the table in
section 3, adds the owner's alias, drops `alias Cadence.Control.Contacts` when unused, and prints every line it could not
place. It runs once, after the move commit; the diff is reviewed per file.

**Control lib**
- Planning: `contact_planning/unconfirmed_bookings.ex` (`fetch_provider_reservation`, `booking_resolution_for_item`,
  `record_booking_resolution`, `reconcile_provider_reservation`, `attest_provider_booking`, `cancel_provider_booking`,
  `put_operator_resolution`, `record_booking_cancel_result` -> `Bookings`), `contact_plan_executions.ex`, `plan_confirmation.ex`,
  `contact_planning.ex`, `fleet_automation.ex`, `fleet_repairs.ex` (internal calls -> the new `Bookings` functions),
  `booking_outcome_listener.ex` (renamed `Bookings.Contracts.BookingOutcomeListener`, `Schedule.Contracts`/`Bookings.Contracts.ProviderReservation`).
- Commanding (7): `commanding/release.ex` (`start_realized_contact` -> `Execution`), `release_target_selection.ex`
  (`fetch_realized_contact` -> `Schedule`; `CommandWindow.check` and `release_candidates` -> `Execution`; the releasable rule, section 5),
  `brief.ex`, `command_groups/group_release.ex`, `release_artifacts.ex`, `release_target_guard.ex` (`Schedule`
  fetches and `Schedule.Contracts.RealizedContact`), `contact_fact_consumer.ex` (`Schedule.Contracts.Facts`),
  `commanding.ex` (names only).
- `uplink_qualification/booking.ex` (`Schedule` fetches, `Bookings.fetch_provider_reservation`), `platform_bindings.ex`
  (`Bookings.provider_reservations_live_on/2`), `pass_results_close_out.ex` (`Settlement.close_out_pass_results/2`),
  `contacts_supervisor.ex` (`Settlement.ContactSettler`, `Schedule.Scheduler`, `Bookings.ProviderReservationReconciler`:
  same-area children, informational), `supervisor.ex` (docs).
- Inside the four sub-features: every `Contacts.fn` call (`ProviderReservations`, `LateUplink`, `ScheduleOperations`,
  `ProviderBooking`, `ReservationContactRepair`, `PassResults`, `Scheduler`, `MissionProcess`, `CommandWindow`) goes to the owner.

**Reads lib (33 files)** `Contacts.fn` callers: `provider_archive_attention` (3 `Execution` fns), `contact_start_attention` and
`.../unrealized` (`Settlement.contact_start_window_state`), `job_outcome_unknown_attention`, `pass_reservation`, `passes`
(`fetch_provider_reservation`; `Schedule.fetch_*`), `archive_quarantine_attention`, `ingress_backpressure_attention`
(`Settlement.journal_retention_ms`), `listener_refusal_attention` (`Settlement.listener_refusals`), `mission_runtime_attention/next_pass`,
`organization_audit/command_events`, `pass_contact_record`, `pass_incomplete_at_end`, `pass_scid_mismatch`, `event_contacts`,
`operational_evidence`, `mission_health_sampler`, `mission_events/projection`, `organization_audit/contact_events`,
`contacts/pass_contacts` (`Schedule.list_contact_revisions`), `contacts/listener_overlap` (`Schedule.resolve_contact_paths`),
`uplink_contacts` (`Schedule.list_open_contacts`), `provider_change_attention` (`Bookings`), `scid_mismatch_attention`
(`Settlement`), `pass_row` and `pass_uplink` (`Bookings.uplink_leg_*`), `plan_measures` (`Bookings.uplink_booking_keys`),
`pass_contact_fields` (`Settlement.second_connections_refused`). Reads reading rows of other features
(`ContactStore.*Row`, `Store.ProviderReservationRow`, `PassResults.Row`, `BookingResolutions.Row`, `ScheduleOperation`) are
renamed by the tool; reading tables is Reads' job and does not change.

**Web (6)**: `pass_controller` (`Bookings.execute_schedule_command`, `fetch_provider_reservation`), `pass_contact_controller`
(`Execution.cancel_scheduled_contact`, `end_realized_contact_early`), `provider_change_controller` (the three `Bookings`
decisions as function captures), `single_booking_controller` (`Bookings`), `contact_release_controller`
(`Schedule.fetch_realized_contact`), `console/contact_changes.ex` (`Schedule.Contracts.Facts`).

**Root, config, dev**: `apps/cadence/config/config.exs`, `apps/cadence_control/config/{layer,test}.exs`,
`apps/cadence_reads/config/test.exs` (names, section 6); `dev/reflect_orbital/live_contacts.exs`,
`dev/sre_observability_demo.exs`, `dev/ingress-benchmark/lib/full_flow_runner.ex` (`Schedule.persist_*`/`list_*`,
`Execution.cancel_scheduled_contact`, `Schedule.Runtime` name); `dev/chaos/lab.py` (strings: `list_scheduled_contacts`
-> `Schedule`, `cancel_scheduled_contact` -> `Execution`). `lab.py` also calls `Contacts.stop_realized_contact_sync/2`,
which has never been a function of the top module (it is `Runtime.stop_realized_contact_sync`): logged as a follow-up, not
fixed. `scripts/db/schema_map.tsv`: ten rows renamed by the tool (the DB node maps them).

**Tests**: 29 files under `cadence_control/test/cadence/control/contacts*` and 12 more with `Cadence.Control.Contacts.*Test`
modules in `cadence_reads/test` (41 as the design counted), plus about 90 other test and support files that call the top
module or name a moved module (the repoint script covers them; the largest users: `persist_realized_contact` 22 files,
`persist_scheduled_contact` 16, `fetch_scheduled_contact` 9, `start_realized_contact` 11, `reconcile` 8).

## 5. The release rule (DEC-S2-4) and `Execution`

`Execution` holds both halves of "may a command release over this contact":
- `release_candidates/3`: unchanged (3 reads, 1 batch), from `CommandWindow.candidates/3`.
- `command_window/4`: unchanged.
- **New** `fetch_releasable_contact(org, mission, realized_contact_id, at)`: `Schedule.fetch_realized_contact/3`, then the
  lifecycle rule, then `command_window/4`, in that order, returning the same `{:error, {:realized_contact_not_releasable, id, state}}`
  and `{:error, {:command_window_closed, id, why}}` tuples the by-id path returns today. It replaces
  `ReleaseTargetSelection.fetch_realized_contact/4`'s three steps; `ensure_realized_contact_releasable/1` is deleted from
  Commanding.
- The rule `lifecycle_state in [:defined, :active]` has one definition, `Schedule.OpenContacts.states/0`. `OpenContacts.list/2`,
  `ContactStore.list_release_candidates/2` (its SQL list) and `CommandWindow.ensure_releasable/1` read it. The extra
  `Enum.filter(&(ensure_realized_contact_releasable(&1) == :ok))` that `ReleaseTargetSelection.release_candidates/4` runs over
  the batch is redundant (the batch is already `defined|active`) and is deleted.
- `release_candidates_test` (it already proves batch == per-contact `command_window/4` and the read count) gains one case: the
  by-id function and the batch agree on every lifecycle state, and the by-id error tuples are unchanged.

## 6. Pass contributions

### 6.1 Contract

`packages/cadence_contributions`, `Cadence.Contribution.PassContribution` (pure, behaviour only, as
`RuntimeActivityOutcomes`):

```elixir
@type request :: %{required(:organization_id) => binary(), required(:mission_id) => binary(),
                   required(:now) => DateTime.t(), optional(:attention) => [map()]}
@type level :: :list | :detail

@callback decorate(request(), passes :: [map()], level()) :: %{optional(pass_id :: binary()) => map()}
@callback attention_fields(item :: map()) :: map()
@optional_callbacks attention_fields: 1
```

`decorate/3` is the batch call: one read for the page of passes (never per pass), keyed by the pass row's `id`, and
the entry for a pass is merged into the row. `:list` is the console's pass list and the row of a pass detail;
`:detail` is what only the detail page carries. `request.attention` is the items already read for the page
(`Attention.for_passes`), so an implementation selects its own source instead of reading again. `attention_fields/1` is
per attention item: the fields a source adds to the wire `attention` object.

Placement: the package, not `Contacts.Contracts.PassContribution` as X0 wrote. Commanding and Contact planning then
name no Contacts module and Contacts names neither (DEC-X0-7: contribution contracts are a library package; D1's
`RuntimeActivityOutcomes` is the precedent). **Decision 1 in section 12.**

### 6.2 Registry

New Reads feature `Cadence.Reads.PassContributions` (Contacts area, role `read`, target `Contacts.PassContributions`):
`decorate(request, passes, level) :: [map()]` (every registered module in list order, entries merged into rows with
`Map.merge`) and `attention_fields(item) :: map()` (the maps merged). Modules from
`Application.get_env(:cadence_reads, :pass_contributions, [])`; unset means no contribution (a deployment without
Commanding or Planning). Registered in the root block `config :cadence_reads, :pass_contributions, [Cadence.Reads.PassUplink.Contribution, Cadence.Reads.PassBooking]`
and `apps/cadence_reads/config/test.exs` (the attention-list pattern; Reads tests do not load the root block), and pinned in
the prod-like root-config test (BUG-X0-1).

### 6.3 Implementations

- **Commanding**, `Cadence.Reads.PassUplink.Contribution` (new module in the existing `Reads.PassUplink` feature):
  `decorate(_, passes, :list)` is today's `PassUplink.put_readiness/4` (`uplink_readiness` per pass), with `blocked` built from
  `request.attention` (`source == "uplink_blocked"`, `pass_refs.scheduled_contact_id` => `fields.item`), exactly as the
  controller builds it. `decorate(_, [pass], :detail)` adds `queued_command_groups` (`PassUplink.queued_for_pass/3`) and
  `queued_commands` (moved from `PassContactFields`: `queued/4`, `queued_for/4`, `expiring/2`, `next_contact/3`,
  `after_pass/2` into `Cadence.Reads.PassUplink.QueuedCommands`, 60 lines, to keep both files short; it uses
  `Control.Commanding.list_command_requests`, `UplinkPasses`, `GroupPasses`, `StationRefs`). `attention_fields(item)` returns
  `%{uplink: block}` for every item: the `uplink_blocked` block (`reason_key/1` stays in `PassUplink`) or `nil`, so the key
  is always present as now.
- **Contact planning**, `Cadence.Reads.PassBooking` gets `@behaviour` and `decorate(_, passes, :detail)` returning
  `names/3` per pass (`plan`, `requirement`), `%{}` for `:list`. `names/3` stays public (its test).

### 6.4 Callers (the "Reads callers")

- `Reads.PassContactFields.detail/4` drops `PassBooking.names/3` and the queued-commands block; it keeps the contacts-only fields
  (`window_moves`, `second_connections_refused`, `telemetry_stored`, `incomplete_at_end`, `scid_mismatch`).
  `annotate/4`, `action/2`, `ended/2` unchanged. Its `Control.Commanding`, `PassBooking`, `GroupPasses`, `UplinkPasses`,
  `GroundStations` aliases go.
- `Reads.AttentionObject.object/2` replaces `uplink: uplink(attention)` by `Map.merge(PassContributions.attention_fields(attention))`;
  its `PassUplink` alias and `uplink/1` go.
- `PassController` (web): `decorate/2` replaces `with_readiness/3` by one `PassContributions.decorate(request, passes, :list)`;
  `show/2` replaces the `queued_for_pass` call and the commanding/planning part of `PassContactFields.detail` by
  `PassContributions.decorate(request, [pass], :detail)`. Same keys on the wire (`uplink_readiness`, `queued_command_groups`,
  `queued_commands`, `plan`, `requirement`). `CommandGroupController` keeps calling `PassUplink.for_groups` (a Commanding
  screen).
- `Reads.Passes` itself names no uplink or booking module today (checked), so the brief's "Reads.Passes" call is the
  controller's pass decoration above. If you want `Passes` to own the call, say so: it would add a `decorate/…` wrapper
  that only forwards, which I left out.

### 6.5 `UplinkPasses` and `GroupPasses` move to Commanding

`Reads.Contacts.GroupPasses` reads `CommandGroups.Waiting` and `UplinkReadiness`; `UplinkPasses` is joined by
`GroupPasses`, `PassUplink`, `SpacecraftUplink` and the (moved) queued commands; every caller but one is Commanding or
Workspace. They become `Cadence.Reads.UplinkPasses` and `Cadence.Reads.GroupPasses` (area map: `commanding`, `read`,
`Commanding.UplinkPasses`, `Commanding.GroupPasses`), by the move tool in C1b's manifest. Callers: `PassUplink`,
`SpacecraftUplink`, `UplinkContacts`, `UplinkBlockedAttention`, `SpacecraftPasses`, `OrganizationAudit.CommandEvents`,
`GroupPasses` -> `UplinkPasses`, and the tests (`uplink_readiness_test`). The remaining caller is
`HandStartedPasses`, which uses `GroupPasses.spacecraft_by_endpoint/2` (a `SourceEndpoints.list_source_endpoints` map);
it gets a private 3-line copy (the same query), which removes the Contacts -> Commanding edge without a Commanding module.
`UplinkPasses`' doc names `UplinkLegs.dropped?/1`; its `ProviderReservationRow` and `ScheduledContactRow` references are
renamed by the Control move.

Removed edges (X0 section 8): `Reads.Contacts` -> `Reads.CommandGroups`; `Reads.PassContactFields` -> `Control.Commanding`;
`Reads.PassContactFields` -> `Reads.PassBooking`; `Reads.AttentionObject` -> `Reads.PassUplink`.

## 7. Moves

### 7.1 Manifest `areas/scripts/C1/moves.txt` (one pure-move commit; the tool's `--dry-run` first)

```
# Schedule
Cadence.Control.Contacts.ContactStore.*                 -> Cadence.Control.Schedule.ContactStore.*
Cadence.Control.Contacts.Contracts.ScheduledContact     -> Cadence.Control.Schedule.Contracts.ScheduledContact
Cadence.Control.Contacts.Contracts.RealizedContact      -> Cadence.Control.Schedule.Contracts.RealizedContact
Cadence.Control.Contacts.Contracts.ContactAction        -> Cadence.Control.Schedule.Contracts.ContactAction
Cadence.Control.Contacts.Contracts.ContactStartFailure  -> Cadence.Control.Schedule.Contracts.ContactStartFailure
Cadence.Control.Contacts.Contracts.Facts                -> Cadence.Control.Schedule.Contracts.Facts
Cadence.Control.Contacts.Contracts.OperationalEvents    -> Cadence.Control.Schedule.Contracts.OperationalEvents
Cadence.Control.Contacts.Contracts.KnownAtom            -> Cadence.Control.Schedule.Contracts.KnownAtom
Cadence.Control.Contacts.Validation                     -> Cadence.Control.Schedule.Validation
Cadence.Control.Contacts.ScheduledContactRevision       -> Cadence.Control.Schedule.ScheduledContactRevision
Cadence.Control.Contacts.ScheduledContactRevisions      -> Cadence.Control.Schedule.ScheduledContactRevisions
Cadence.Control.Contacts.Store.ScheduledContactRevisionRow -> Cadence.Control.Schedule.Store.ScheduledContactRevisionRow
Cadence.Control.Contacts.ContactRuntimeConfig           -> Cadence.Control.Schedule.ContactRuntimeConfig
Cadence.Control.Contacts.Runtime                        -> Cadence.Control.Schedule.Runtime
Cadence.Control.Contacts.OpenContacts                   -> Cadence.Control.Schedule.OpenContacts
Cadence.Control.Contacts.Scheduler                      -> Cadence.Control.Schedule.Scheduler
Cadence.Control.Contacts.SchedulerReadModel             -> Cadence.Control.Schedule.SchedulerReadModel
Cadence.Control.Contacts.MissionProcess                 -> Cadence.Control.Schedule.MissionProcess
# Bookings
Cadence.Control.Contacts.ProviderBooking                -> Cadence.Control.Bookings.ProviderBooking
Cadence.Control.Contacts.ProviderReservations           -> Cadence.Control.Bookings.ProviderReservations
Cadence.Control.Contacts.ProviderReservationReconciler  -> Cadence.Control.Bookings.ProviderReservationReconciler
Cadence.Control.Contacts.ProviderReservationChange      -> Cadence.Control.Bookings.ProviderReservationChange
Cadence.Control.Contacts.ProviderReservationChanges     -> Cadence.Control.Bookings.ProviderReservationChanges
Cadence.Control.Contacts.ReservationChange              -> Cadence.Control.Bookings.ReservationChange
Cadence.Control.Contacts.ReservationActivity            -> Cadence.Control.Bookings.ReservationActivity
Cadence.Control.Contacts.ProviderChangeApproval         -> Cadence.Control.Bookings.ProviderChangeApproval
Cadence.Control.Contacts.ProviderChangeApprovals        -> Cadence.Control.Bookings.ProviderChangeApprovals
Cadence.Control.Contacts.Store.ProviderReservationRow       -> Cadence.Control.Bookings.Store.ProviderReservationRow
Cadence.Control.Contacts.Store.ProviderReservationChangeRow -> Cadence.Control.Bookings.Store.ProviderReservationChangeRow
Cadence.Control.Contacts.Store.ProviderChangeApprovalRow    -> Cadence.Control.Bookings.Store.ProviderChangeApprovalRow
Cadence.Control.Contacts.SingleBookings.*               -> Cadence.Control.Bookings.SingleBookings.*
Cadence.Control.Contacts.SearchOutputBound              -> Cadence.Control.Bookings.SearchOutputBound
Cadence.Control.Contacts.ScheduleCommands               -> Cadence.Control.Bookings.ScheduleCommands
Cadence.Control.Contacts.ScheduleOperations             -> Cadence.Control.Bookings.ScheduleOperations
Cadence.Control.Contacts.ScheduleOperation              -> Cadence.Control.Bookings.ScheduleOperation
Cadence.Control.Contacts.ScheduleCancellations          -> Cadence.Control.Bookings.ScheduleCancellations
Cadence.Control.Contacts.UplinkLegs                     -> Cadence.Control.Bookings.UplinkLegs
Cadence.Control.Contacts.LateUplink                     -> Cadence.Control.Bookings.LateUplink
Cadence.Control.Contacts.ReservationContactRepair       -> Cadence.Control.Bookings.ReservationContactRepair
Cadence.Control.Contacts.OpportunityCapability          -> Cadence.Control.Bookings.OpportunityCapability
Cadence.Control.Contacts.BookingResolutions.*           -> Cadence.Control.Bookings.BookingResolutions.*
Cadence.Control.Contacts.BookingOutcomes                -> Cadence.Control.Bookings.BookingOutcomes
Cadence.Control.Contacts.ProviderEvents                 -> Cadence.Control.Bookings.ProviderEvents
Cadence.Control.Contacts.ProviderGrants                 -> Cadence.Control.Bookings.ProviderGrants
Cadence.Control.Contacts.Contracts.ProviderReservation  -> Cadence.Control.Bookings.Contracts.ProviderReservation
Cadence.Control.Contacts.Contracts.BookingResolution    -> Cadence.Control.Bookings.Contracts.BookingResolution
Cadence.Control.Contacts.Contracts.BookingOutcomeListener -> Cadence.Control.Bookings.Contracts.BookingOutcomeListener
# Settlement
Cadence.Control.Contacts.ContactSettler                 -> Cadence.Control.Settlement.ContactSettler
Cadence.Control.Contacts.ContactSettlement              -> Cadence.Control.Settlement.ContactSettlement
Cadence.Control.Contacts.JournalReclaim                 -> Cadence.Control.Settlement.JournalReclaim
Cadence.Control.Contacts.ScidMismatch                   -> Cadence.Control.Settlement.ScidMismatch
Cadence.Control.Contacts.ListenerRefusals               -> Cadence.Control.Settlement.ListenerRefusals
Cadence.Control.Contacts.PassResults.*                  -> Cadence.Control.Settlement.PassResults.*
Cadence.Control.Contacts.AttentionActions               -> Cadence.Control.Settlement.AttentionActions
# Execution
Cadence.Control.Contacts.ContactLifecycle               -> Cadence.Control.Execution.ContactLifecycle
Cadence.Control.Contacts.StartFailures                  -> Cadence.Control.Execution.StartFailures
Cadence.Control.Contacts.RealizationFailure             -> Cadence.Control.Execution.RealizationFailure
Cadence.Control.Contacts.CommandWindow                  -> Cadence.Control.Execution.CommandWindow
Cadence.Control.Contacts.RuntimeAttentionActions        -> Cadence.Control.Execution.RuntimeAttentionActions
Cadence.Control.Contacts.ProviderArchiveReservations    -> Cadence.Control.Execution.ProviderArchiveReservations
Cadence.Control.Contacts.ConfigUses                     -> Cadence.Control.Execution.ConfigUses
Cadence.Control.Contacts.ActivationParticipant          -> Cadence.Control.Execution.ActivationParticipant
# Tests whose module does not mirror a lib module (the others follow by the derived <Old>Test rule)
Cadence.Control.ContactsTest                            -> Cadence.Control.ExecutionTest
Cadence.Control.Contacts.BookedPathSelectionTest        -> Cadence.Control.Schedule.BookedPathSelectionTest
Cadence.Control.Contacts.SchedulerBootPolicyTest        -> Cadence.Control.Schedule.SchedulerBootPolicyTest
Cadence.Control.Contacts.LostReservationContactTest     -> Cadence.Control.Execution.LostReservationContactTest
Cadence.Control.Contacts.NeverStartedSweepTest          -> Cadence.Control.Execution.NeverStartedSweepTest
Cadence.Control.Contacts.ContactStartTest               -> Cadence.Control.Execution.ContactStartTest
Cadence.Control.Contacts.ProviderStage3BoundaryTest     -> Cadence.Control.Bookings.ProviderStage3BoundaryTest
Cadence.Control.Contacts.ReservationCancellationEvidenceTest -> Cadence.Control.Bookings.ReservationCancellationEvidenceTest
Cadence.Control.Contacts.ReservationPollIntervalTest    -> Cadence.Control.Bookings.ReservationPollIntervalTest
Cadence.Control.Contacts.ReservationReviewPagesTest     -> Cadence.Control.Bookings.ReservationReviewPagesTest
Cadence.Control.Contacts.ReservationWindowTest          -> Cadence.Control.Bookings.ReservationWindowTest
Cadence.Control.Contacts.ReservationWindowTruthTest     -> Cadence.Control.Bookings.ReservationWindowTruthTest
Cadence.Control.Contacts.SingleBookingsOverlapTest      -> Cadence.Control.Bookings.SingleBookingsOverlapTest
Cadence.Control.Contacts.PassContactsWindowMovesTest    -> Cadence.Control.Bookings.PassContactsWindowMovesTest
Cadence.Control.Contacts.ReleaseCandidatesTest          -> Cadence.Control.Execution.ReleaseCandidatesTest
```

`Cadence.Control.Contacts` (the top, `contacts.ex`) has no rule: it stays through commit 1, compiles against the new
names (the tool writes aliased uses of moved children in full) and is deleted in commit 2. The tool exits 1 on the `:split`
area-map entry, as designed (MOVES.md); the four entries are written by hand in the same commit (section 8). After the
run: grep the diff for string literals that spell an old name (config `:mission_processes`, `:job_handlers`,
`Module.concat` in `cadence_data/plane_test/data/mission_generation_test.exs`), re-encode no term (the one
`:erlang.term_to_binary` in `ProviderReservationChanges.hash/1` encodes string-keyed maps, not module names; `WindowCursor`
encodes a tuple of ids), and expect credo `AliasUsage`/`AliasOrder` fixes in the files that spelled `Contacts.X`.
The tool does not move the 12 Reads-app test files (their paths are off-convention); a hand `git mv` follows (7.2).

### 7.2 Commit order (each commit builds; the gate runs after 1, 2, 4 and at the end)

1. `[C1] move the Contacts modules into Schedule, Bookings, Settlement, Execution` (manifest + the hand-written area-map entries; tool output only).
2. `[C1] split the Contacts top module and repoint callers`: four top modules from `contacts.ex` (section 3), `repoint.py`,
   `contacts.ex` deleted, the new top functions of section 3, `defdelegate`s of `SingleBookings` removed. Hand-edited places listed in the report.
3. `[C1] remove the four upward edges` (section 2): `LostBookingContacts`, `Reconciler` port, `start_realized_contact/2`, dead delegate; config in root block, Control `test.exs`, pins in `root_composition_test` and `root_config_environments_test`; new tests.
4. `[C1] fold the release rule into Execution` (section 5).
5. `[C1] repoint Planning, PlatformBindings, UplinkQualification, PassResultsCloseOut through top functions` (if not already in 2).
6. `[C1] move the Reads-app contact tests next to their feature`: `git mv` of the 12 files into `apps/cadence_reads/test/cadence/reads/control/{bookings,settlement,execution}/` (the module names were already renamed by 1).
7. `[C1] area map and docs`: section 8, `:split` retired in `AreaMap`, `area_map.exs` header and test, the move tool's `:split` branch and its test case; docs naming the old module (the tool rewrote most).
8. (C1b) manifest `areas/scripts/C1b/moves.txt` for `Reads.Contacts.UplinkPasses/GroupPasses`, then the contribution commits (section 6).
9. `areas/nodes/C1.md`.

## 8. Area map

Retire `"Control.Contacts" => {:contacts, :orchestration, :split}`; add

```
"Control.Bookings"   => {:contacts, :orchestration, "Contacts.Bookings"},
"Control.Execution"  => {:contacts, :orchestration, "Contacts.Execution"},
"Control.Schedule"   => {:contacts, :orchestration, "Contacts.Schedule"},
"Control.Settlement" => {:contacts, :orchestration, "Contacts.Settlement"},
```

C1b adds `"Reads.PassContributions" => {:contacts, :read, "Contacts.PassContributions"}`,
`"Reads.UplinkPasses" => {:commanding, :read, "Commanding.UplinkPasses"}`, `"Reads.GroupPasses" => {:commanding, :read, "Commanding.GroupPasses"}`.
Targets are unique and two-segment (`AreaMap` rules). `:split` leaves `AreaMap` (type, `valid_target?/2`, error text, moduledoc),
the map header, `area_map_test` (its fixture uses another entry) and `scripts/refactor/move.exs`/`move_test.exs`
(the "a `:split` entry is an error" branch and test). `X0-targets.tsv` line 239 is history and is left.

## 9. Behaviour stays identical

- **Authorization, audit, facts, API shapes, error tuples:** no function body changes except the five places below; every
  moved body is the same text.
- **Transactions and effect order:** `ContactStore` is whole (one `Multi`); `BookingOutcomes` order is cancel contact, fail
  plan item, settled, as now (the pin asserts it); the scheduler still gets the cast before the fact is published.
- **Queries:** same statements. The only reads that move are `booked_station_ref` (same read, same laziness, now a Bookings
  function the caller passes), `LostBookingContacts` (same two reads, same branch order), and the release batch (3 reads, tested).
- **The five changes in code, not only in names:** the two listeners (2.1), the reconciler lookup (2.2), the station-ref
  argument (2.3), the deleted dead delegate (2.4), the releasable rule and its by-id function (5). Each has a test (section 10).
- Reads wire output is key for key the same (6.3); `uplink: nil` stays present on every attention object.

## 10. Tests

**New**
- `Control.Execution.LostBookingContactsTest`: scheduled contact canceled with the provider cause and words; realized
  `defined` canceled, realized `active` left running; ended or missing left alone; `settled` is `:ok`.
- `BookingOutcomesTest` (moved, extended): with both listeners registered, `lost` cancels the contact first, a contact error stops the plan listener, order as registered.
- `Control.Schedule.SchedulerTest` (moved, extended): the scheduler reconciles through the registered module; an unset
  `:contact_reconciler` raises at the call (`KeyError`), as `:archive_listener` does.
- `Runtime` station-ref: a live TCP contact with no `ground_station_ref` metadata gets `ground_station_id` from the function passed in, and the function is not called when the metadata has it, when the clock is not live, or on replay.
- Release rule: section 5.
- `Reads.PassContributionsTest`: list order, merge into rows by id, empty and unset registry, `attention_fields` merge; `PassUplink.Contribution` list and detail equal the old `put_readiness` and `queued_for_pass`/queued-commands output; `PassBooking.decorate` equals `names/3`.
- Root: `root_composition_test` and `root_config_environments_test` pin `:contact_reconciler`, the two-listener `:booking_outcome_listeners` (order), `:pass_contributions`, and the renamed attention actors, vocabularies, mission process, job handler, activation participant and listener keys (`:grant_revocation_listener`, `:reservation_listener`, `:archive_listener` keep their keys; the modules are `Bookings.ProviderGrants`, `Bookings.ProviderEvents`, `Execution.ProviderArchiveReservations`).

**Run (targeted, per app; the full suites run at milestones)**
- `cadence_control`: `test/cadence/control/{schedule,bookings,settlement,execution}`, `execution_test.exs`, `commanding/` release tests, `contact_planning/`, `providers/`, `provider_events/`, `uplink_qualification/`, `platform/`, `data/`, `plane_test`.
- `cadence_reads`: `control/` (all, including the 12 moved tests, `commanding/command_window_test`, `release_candidates_test`, `uplink_readiness_test`, `contacts/`), and the pass and attention reads (about 80 files: `passes`, `pass_*`, `*_attention`, `contact_*`, `hand_started`, `listener_*`, `scid_mismatch_*`, `provider_change_attention`, `station_impact`, `mission_*`, `member_names_reads`, `requirement_labels`), plus `dashboards/` files that name Contacts.
- `cadence_web`: `pass_*_api`, `contact_*_api`/`contact_changes`, `single_bookings`, `provider_change`/`mission_providers_api`, `uplink_readiness_api`, `spacecraft_uplink_api`, `attention_api`, `action_queue_*`, `archive_quarantine_api`, `scid_mismatch_api`, `dashboard_exploration_read_test`.
- `cadence`: `root/integration/` (composition, config environments), `root/platform/architecture/sql_tables_test`, `root_lifecycle_test`.
- `cadence_platform`: `architecture/` (area map, dependency boundary, library purity). `cadence_simulator`: `contact_scheduling_integration`, `coordinator`, `cop1/loopback`, `provider_delivery_tls`. `cadence_data`: `plane_test/data/mission_generation_test`. `packages/cadence_contributions`: its suite.
- Postgres headroom check (`pg_stat_activity` under about 70) before each run over 20 files. Gate: `GATE_BASE=areas/integration scripts/gate backend`; `scripts/gate all` once, because `PassController` responses are re-assembled (same wire, so the console decoders are untouched).

## 11. Risks, and whether to split

| Risk | Handling |
|---|---|
| The repoint script misplaces a call (a name shared with `Management.Contacts` or `Reads.Contacts`: `fetch_provider_profile`, `window_moves`, `persist_path_template`) | the script only rewrites files that alias `Cadence.Control.Contacts` (or spell it in full) and only its 58 names; every un-placed line is printed; compile `--warnings-as-errors` per app; grep after for `Contacts\.(fn)` |
| The listener order silently flips if a config copy is edited (a test config without the Execution listener leaves contacts open after a loss) | the pin asserts the exact list in root block, Control `test.exs`; BUG-X0-1 check of `MIX_ENV=dev` and `prod` evaluation |
| `fetch_env!` for the reconciler in a test chain that starts a scheduler but loads no Control `test.exs` | Reads, web and simulator chains import Control's config (S2 and G1b relied on it); run `contact_start_test`, `contact_scheduling_integration` first |
| `Schedule` owns `Runtime`: Settlement and Execution both call it, so a future E7 may want a fifth feature | recorded in follow-ups; nothing here blocks it |
| `ProviderReservations` is 1,728 lines and `ContactLifecycle` 927 | untouched (size limits are the checker's, pre-existing); a split of those two is not C1 |
| Credo fallout from fully written-out names after the move | one fix commit after commit 1; the gate reads every exit code |
| The Reads-test moves (12 files) lose history | `git mv` only; module names already changed in commit 1 |

**Split: yes, two sequential nodes.** **C1a** is Control: sections 1 to 5, 7 (commits 1 to 7), about 400 files touched, most
by the tool and the repoint script. **C1b** is Reads and web: section 6, about 25 files and the 3 map entries; it needs
C1a's renamed row modules (`UplinkPasses`) and touches files C1a repoints (`pass_contact_fields`, `pass_uplink`,
`hand_started_passes`, `pass_controller`), so run it after C1a, not beside it. C1a is the larger and riskier one; one node
is possible (the DAG row says L) but its gate run would carry both.

## 12. Decisions for the orchestrator

1. **`PassContribution` lives in `packages/cadence_contributions`** (`Cadence.Contribution.PassContribution`), not
   `Contacts.Contracts.PassContribution`. Reason: the implementers (Commanding, Contact planning) would otherwise name a
   Contacts module for a contract only Contacts' read consumes; D1's `RuntimeActivityOutcomes` set the pattern. If you want
   the X0 name, the registry is the same and only the behaviour's module and two `@behaviour` lines change.
2. **Schedule is the ledger** (all of `ContactStore`, `RealizedContact`, `Runtime`, `OpenContacts`), the order is
   Schedule < Bookings < Settlement < Execution, and `ProviderArchiveReservations`, `ConfigUses`, `ActivationParticipant`
   go to Execution (1.2). This changes X0 section 6's `Contacts.Schedule.ActivationParticipant` to `Contacts.Execution.ActivationParticipant`.
3. **Two new registrations** (`:contact_reconciler`, the Execution entry first in `:booking_outcome_listeners`) and one
   changed behaviour contract (`BookingOutcomeListener` now also carries the contact cancel). The alternative for the second
   is to leave `Bookings` calling `Execution.cancel_scheduled_contact/4` (one upward reference, a cycle among the four).
4. **Planning's seven calls into Bookings internals go through new top functions in C1** (section 3).
5. **Split into C1a and C1b**, sequential.

Draft ledger entries (to log in the implementing node): DEC-C1-1 order and ledger; DEC-C1-2 listener inversion; DEC-C1-3
reconciler port; DEC-C1-4 `PassContribution` package; DEC-C1-5 `UplinkPasses`/`GroupPasses` to Commanding.

## 13. Follow-ups for downstream nodes

- AZ: the sibling-internal references that reach a row schema across sub-features: `LateUplink`, `ProviderReservationChanges`
  -> `ScheduledContactRow`; `ProviderArchiveReservations`, `AttentionActions`, `PassResults` -> `ProviderReservationRow`;
  `ContactSettlement`, `ContactSettler`, `JournalReclaim`, `PassResults`, `ListenerRefusals`, `AttentionActions` -> `ContactStore`/`RealizedContactRow`.
- E7: `Contacts.Supervisor` starts `Schedule.Scheduler` (global safety), `Bookings.ProviderReservationReconciler`,
  `Settlement.ContactSettler`'s supervisor, `UplinkQualification` and `PassResultsCloseOut`; the mission process is
  `Contacts.Schedule.MissionProcess` (unchanged key `:contact_scheduler`); registrations list in X0 section 6 with the changes above.
- `dev/chaos/lab.py` calls a function that never existed on the top module (`stop_realized_contact_sync`).
- E8: `BookingOutcomeListener` now has two implementers; `ContactPlanning.BookingOutcomeListener` is the second.
