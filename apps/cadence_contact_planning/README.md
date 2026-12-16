# Cadence Contact planning

`apps/cadence_contact_planning` (OTP app `:cadence_contact_planning`, namespace `Cadence.ContactPlanning`).

Contact requirements, planning policies, plans, approval and supersession, skipped passes, station conflicts, planning runs, fleet automation and repairs, plan execution.

## Features

Each is `Cadence.ContactPlanning.<Feature>`, reached only through its top module and its `Contracts.*` modules. The role (ADR-026 section 3) is the one declared in `apps/cadence_platform/priv/architecture/area_map.exs`.

- **authoring** (8): `ApprovedPlans`, `ContactRequirements`, `PlanSupersession`, `PlanUpdates`, `PlanningPolicies`, `Plans`, `SkippedPasses`, `StationConflicts`
- **orchestration** (1): `Planner`
- **read** (15): `AuditSources`, `ContactPlanDays`, `ContactPlanOverview`, `PassBooking`, `PlanAlternatives`, `PlanApproval`, `PlanCoverageAttention`, `PlanHistory`, `PlanMeasures`, `PlanRepairHeader`, `PlanRounds`, `PlanningSetup`, `RepairDiff`, `RequirementLabels`, `RequirementList`

## Contracts

Features with `Contracts.*` modules (the values and behaviours other areas may name): `ApprovedPlans`, `ContactRequirements`, `PlanningPolicies`, `Plans`.

## Registered contributions

This area's modules the root composition registers into other apps' lists (`config <app>, <key>`):

- `cadence_workspace` `:organization_audit_sources`: `Cadence.ContactPlanning.AuditSources.PlanEvents`, `Cadence.ContactPlanning.AuditSources.PolicyEvents`
- `cadence_attention` `:attention_sources`: `Cadence.ContactPlanning.PlanCoverageAttention`
- `cadence_contacts` `:booking_outcome_listeners`: `Cadence.ContactPlanning.Planner.BookingOutcomeListener`
- `cadence_contacts` `:pass_contributions`: `Cadence.ContactPlanning.PassBooking`
- `cadence_fleet` `:approval_tightening`: `Cadence.ContactPlanning.PlanningPolicies.GrantSuspension`

## Schema

Postgres schema `contact_planning` (28 tables), baseline in `apps/cadence_contact_planning/priv/repo/contact_planning/`; every schema module sets `@schema_prefix "contact_planning"`.

## Dependencies

Areas: `attention`, `contacts`, `fleet`, `ground_network`, and Platform.
Packages: `cadence_boundary`, `cadence_capabilities`, `cadence_contributions`, `cadence_catalog`, `cadence_flight_types`, `cadence_semantics`.

Direction is ADR-026 section 2, enforced by Mix and `mix cadence.architecture.check`. Tests: `mix test.contact_planning` from the repo root, or `mix test` in this app.
