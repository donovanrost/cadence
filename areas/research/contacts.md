# Research: contacts, ground network and contact planning

Investigation of 2026-12-15 at develop 640fb087c (read-only). Paths are relative to `apps/`. Feeds S2,
E6, E7 and E8.

## 1. The lifecycle as the code runs it (verified)

| Step | Owner |
|---|---|
| Orbits: TLE/OMM goes in as an immutable element set, and the newest epoch is current | `Control.ElementSets` |
| Ephemeris upload to each provider (retry, `not_ready`, NORAD lookup) | `Control.Ephemeris` + `Control.Providers.EphemerisUploads` (uses `Contacts.ProviderScheduling`, `ephemeris_uploads.ex:30`) |
| Pass prediction: SGP4 over located stations, run as jobs | `Control.PassPrediction`, `Mgmt.GroundStations.StationGeometry` |
| Requirements → policies → plans → approval | `Mgmt.ContactRequirements`, `PlanningPolicies`, `Mgmt.ContactPlanning`, `ApprovedPlans`, `PlanSupersession`, `SkippedPasses`, `StationConflicts` |
| Planning runs: opportunity search, then fleet planner, automation, repairs | `Control.ContactPlanning` (`planner.ex:218,246` and `fleet_search.ex:63` call `Contacts.ProviderScheduling`) |
| Plan execution: approved plan → execution items → provider bookings | `ContactPlanning.ContactPlanExecutions` → `Contacts.ProviderBooking.reserve` (`contact_plan_executions.ex:370`), `UplinkLegs.for_booking` (`:443`) |
| Booking saga and provider polling; a confirmed booking becomes a scheduled contact | `Contacts.ProviderBooking`, `ProviderReservations` (`provider_reservations.ex:1301`), `ProviderReservationReconciler`, `ProviderReservationChanges`, `SingleBookings` |
| Provider events → reservations | `Control.ProviderEvents` (inbox/poller) → `Contacts.ProviderEvents` |
| Scheduled → realized → runtime spec → Data | `Contacts.Scheduler`, `ContactLifecycle`, `Runtime` → `Data.Contacts.start(RealizedContactRuntimeSpec)` (`runtime.ex:27`) |
| Live execution | `Data.Contacts` (facade over `Data.Runtime`), `DeliveryListeners`, `UplinkQualification`/`Readiness` |
| Settlement and pass results | `ContactSettler`, `ContactSettlement`, `ScidMismatch`, `JournalReclaim`, `PassResults`; `PassResultsCloseOut` runs every minute |

Pass prediction does not feed planning: the planner books from the provider's opportunity search.
`PassPrediction` only enriches screens (`reads/pass_geometry.ex:39,55`, `predicted_pass_controller`).

## 2. Areas (adopted in ADR-026)

Direction: Planning → Contacts → Ground network, and Planning → Ground network for search.

- **Ground network**
  - Management: stations, providers, `ProviderAccount*`, credentials, delivery credentials, audit,
    **Comms**, `Management.Contacts`.
  - Control: `Providers` (taking in `Contacts.ProviderClient(s)` and `ProviderScheduling`),
    `ProviderEvents`, cursors, grants, `MissionProviders`, `ElementSets`, `Ephemeris`,
    `PassPrediction`, `DeliveryListeners`.
- **Contact planning:** the Management plan, requirement and policy features plus
  `Control.ContactPlanning`.
- **Contacts:** booking through settlement (§4).

**Comms** is "Transports, routing rules and uplink resolution: how a mission's spacecraft are
reached" (`management/comms.ex`).
- Its consumers are almost all booking and runtime code:
  - route pins: `provider_scheduling/route_pins.ex`, `single_bookings/routes.ex`;
  - `Comms.lock_booking_pin` in `provider_reservations.ex`;
  - listen paths: `runtime.ex`;
  - delivery listener eligibility;
  - `uplink_legs.ex`.
- It and `Management.Contacts` (provider/transport profiles, path templates, link assignments) depend
  on each other (7 / 4). Together they are Ground network's "links and routing".

Wrong-way edges come from code misplaced inside Contacts:
- `ProviderClients.Registry` is used by `providers.ex:11`, `provider_events/poller.ex:6` and
  `uplink_qualification/booking.ex:10`.
- `ProviderScheduling` (route → opportunity search) is used by Providers and Planning.

## 3. Breaking the ContactPlanning ↔ Contacts cycle (calls verified)

**Contacts → Planning (3 files):**
1. `control/contacts.ex:84-216`: `accept_approved_plan`, `approve_and_accept_plan`,
   `execute_approved_plan`, `list_plan_execution` and `plan_state` only wrap
   `ContactPlanning.ContactPlanExecutions`, `FleetRunLock` and `Mgmt.ApprovedPlans`. Planning calls
   them back: `contact_planning.ex:257,267`, `fleet_automation.ex:337,371,432`,
   `plan_approval.ex:113`, `plan_confirmation.ex:246`.
   - **Fix:** move all five into `Control.ContactPlanning`. Their outside callers are
     `reads/plan_coverage_attention.ex`, `web/.../booking_resolution_controller.ex` and tests.
2. `provider_reservations.ex:1309,1370-1383` call `BookingOutcomes.booking_settled/booking_lost`.
   - **Fix (ADR-026 decision 4):** Contacts defines a booking-outcome callback behaviour, and
     Contact planning registers an implementation that runs in the same transaction.
3. `booking_resolutions.ex` (DECISIONS #53) is keyed by plan item (`fetch_item` `:66`, `finish_item`
   and `project_plan` at `:234,252,312,346`).
   - **Fix:** `resolve/6` (keyed by item) moves to Planning and calls Contacts' reservation API
     (`attest_booking`, cancel). Conflict detection keyed by reservation stays in Contacts
     (`provider_reservations.ex:1002-1007`).

**Smaller:** `schedule_commands.ex:153,342` signs and verifies booking opportunity tokens through
`Mgmt.ContactPlanning.sign/verify_opportunity` (`management/contact_planning.ex:222-228`). Move
`OpportunityCapability` to the booking side.

**Planning → Contacts edges that stay** (the right direction): `SingleBookings.occupancy_document/live`,
`ProviderBooking.reserve`, `ProviderReservations.fetch`, `UplinkLegs.for_booking`, the
`ProviderReservation` contract. These must go through the Contacts top module or its Contracts.

## 4. Splitting Control.Contacts (78 public clauses, 61 names)

- **Bookings**
  - files: `ProviderBooking`, `ProviderReservations` (1,718 lines), `Reconciler`,
    `ProviderReservationChange(s)`, `ProviderChangeApproval(s)`, `SingleBookings`,
    `ScheduleOperations`/`Commands`, `ProviderArchiveReservations`, `UplinkLegs`, `LateUplink`,
    `ReservationContactRepair`, the conflict half of `BookingResolutions`
  - functions: `*_provider_change`, `*_provider_reservation*`, `uplink_leg*`,
    `uplink_booking_keys`, `*single_booking*`, `execute_schedule_command`, `abandoned_*`
- **Schedule**
  - files: `ContactStore` (scheduled side), `Scheduler`, `SchedulerReadModel`,
    `ScheduledContactRevisions`, `ContactRuntimeConfig`, `ScheduleCancellations`
  - functions: `persist/fetch/list_scheduled*`, `reconcile`, `*wakeup*`,
    `realize/cancel_scheduled_contact`, `resolve_contact_paths*`
- **Execution**
  - files: `ContactLifecycle`, `Runtime`, `StartFailures`, `RealizationFailure`, `OpenContacts`,
    `ListenerRefusals`; plus `UplinkQualification`/`Readiness`
  - functions: `*_realized_contact*`, `list_open_contacts`, `contact_start_window_state`,
    `acknowledge_missed_contact_start`
- **Settlement**
  - files: `ContactSettler`, `ContactSettlement`, `ScidMismatch`, `JournalReclaim`, `PassResults`,
    `AttentionActions`; plus `PassResultsCloseOut`
  - functions: `scid_mismatch_*`, `*settlement`, `journal_retention_ms`

## 5. What Commanding needs from Contacts (verified)

**Today Commanding uses:**
- the `Contracts.RealizedContact` fields `lifecycle_state`, `scheduled_contact_id`, `paths`,
  `source_endpoint_refs` and `metadata["provider_reservation_id"]`;
- `Contracts.Facts.subscribe` (`contact_fact_consumer.ex:24`);
- `fetch_realized_contact(s)` (`release_target_selection.ex:17`, `brief.ex:338`,
  `group_release.ex:66`) and `list_realized_contacts` (`release_target_selection.ex:45`);
- `start_realized_contact` (`release.ex:553`);
- `fetch_scheduled_contact`, only for `starts_at`/`ends_at` (`command_window.ex:39`,
  `group_release.ex:146`);
- the **internal** modules `ProviderReservations.fetch` and `UplinkLegs.dropped?`
  (`command_window.ex:24-25,64-66`), which breaks the seal;
- `Mgmt.Contacts.Contracts.{Path, TransportBinding}`, and `ProviderEvents.EvidenceStore`
  (`commanding.ex:80`).

**Proposed contract:**
- Move `Commanding.CommandWindow` into Contacts as `Contacts.command_window(org, mission, contact, at)`.
- Add `Contacts.release_candidates(org, mission, at)`.
- Keep `fetch_realized_contact(s)`, `start_realized_contact` and `Facts`.

Dispatch today lists every realized contact in the mission and runs `CommandWindow.check` on each,
which fetches its scheduled contact and reservation (`release_target_selection.ex:45-52`). That is an
N+1, and the batch call removes it.
