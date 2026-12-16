# Cadence Contacts

`apps/cadence_contacts` (OTP app `:cadence_contacts`, namespace `Cadence.Contacts`).

A pass from booking to settlement: Bookings, Schedule, Execution and Settlement.

## Features

Each is `Cadence.Contacts.<Feature>`, reached only through its top module and its `Contracts.*` modules. The role (ADR-026 section 3) is the one declared in `apps/cadence_platform/priv/architecture/area_map.exs`.

- **authoring** (1): `PassReviewSettings`
- **orchestration** (11): `Application`, `Bookings`, `Composition`, `Execution`, `PassResultsCloseOut`, `ProcessNamespace`, `Schedule`, `Settlement`, `Supervisor`, `UplinkQualification`, `UplinkReadiness`
- **read** (44): `ArchiveQuarantineAttention`, `AttentionIssue`, `AttentionObject`, `AuditSources`, `ContactEndingEvents`, `ContactFindings`, `ContactObservables`, `ContactSettlementAttention`, `ContactStart`, `ContactStartAttention`, `ContactStations`, `ContactViews`, `EventContacts`, `HandStartedPasses`, `IngressBackpressureAttention`, `JobOutcomeUnknownAttention`, `JobOutcomeWords`, `ListenerRefusalAttention`, `MissionRuntimeAttention`, `OffPlanBookingEvents`, `PassContactFields`, `PassContactRecord`, `PassContributions`, `PassEnders`, `PassIncompleteAtEnd`, `PassListenerOverlap`, `PassReleaseAttention`, `PassReservation`, `PassResolutionAttention`, `PassReview`, `PassRow`, `PassScidMismatch`, `PassTelemetryStored`, `Passes`, `ProviderArchiveAttention`, `ProviderChangeAttention`, `ReservationContactSummary`, `ScidMismatchAttention`, `ScidMismatchEvents`, `StationImpact`, `UplinkPasses`, `WatermarkEvents`, `WindowCursor`, `WindowMoveEvents`

## Contracts

Features with `Contracts.*` modules (the values and behaviours other areas may name): `Bookings`, `PassContributions`, `Schedule`.

## Registered contributions

This area's modules the root composition registers into other apps' lists (`config <app>, <key>`):

- `cadence_workspace` `:operational_observable_kinds`: `Cadence.Contacts.ContactObservables.ContactPhase`
- `cadence_workspace` `:organization_audit_sources`: `Cadence.Contacts.AuditSources.ContactEvents`
- `cadence_workspace` `:settings_sections`: `Cadence.Contacts.PassReviewSettings.SettingsSections`
- `cadence_mission_runtime` `:uplink_session_policy`: `Cadence.Contacts.UplinkQualification.Session`
- `cadence_platform` `:operational_event_vocabularies`: `Cadence.Contacts.Schedule.Contracts.OperationalEvents`
- `cadence_attention` `:attention_sources`: 13 modules (Contacts 13)
- `cadence_attention` `:attention_actors`: `Cadence.Contacts.Settlement.AttentionActions`, `Cadence.Contacts.Execution.RuntimeAttentionActions`
- `cadence_ground_network` `:grant_revocation_listener`: `Cadence.Contacts.Bookings.ProviderGrants`
- `cadence_ground_network` `:reservation_listener`: `Cadence.Contacts.Bookings.ProviderEvents`
- `cadence_ground_network` `:archive_listener`: `Cadence.Contacts.Execution.ProviderArchiveReservations`
- `cadence_fleet` `:mission_processes`: `Cadence.Contacts.Schedule.MissionProcess`
- `cadence_fleet` `:activation_participants`: `Cadence.Contacts.Execution.ActivationParticipant`

Registered lists this area reads (`config :cadence_contacts`), and the modules registered in them:

- `:job_handlers`: `Cadence.Contacts.Bookings.ScheduleOperations`
- `:booking_outcome_listeners`: `Cadence.Contacts.Execution.LostBookingContacts`, `Cadence.ContactPlanning.Planner.BookingOutcomeListener`
- `:contact_reconciler`: `Cadence.Contacts.Execution`
- `:pass_contributions`: `Cadence.Commanding.PassUplink.Contribution`, `Cadence.ContactPlanning.PassBooking`

## Schema

Postgres schema `contacts` (10 tables), baseline in `apps/cadence_contacts/priv/repo/contacts/`; every schema module sets `@schema_prefix "contacts"`.

## Dependencies

Areas: `attention`, `data_connections`, `fleet`, `mission_runtime`, `ground_network`, and Platform.
Packages: `cadence_boundary`, `cadence_capabilities`, `cadence_contributions`, `cadence_catalog`, `cadence_flight_types`, `cadence_semantics`.

Direction is ADR-026 section 2, enforced by Mix and `mix cadence.architecture.check`. Tests: `mix test.contacts` from the repo root, or `mix test` in this app.
