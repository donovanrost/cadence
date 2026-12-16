# Cadence Commanding

`apps/cadence_commanding` (OTP app `:cadence_commanding`, namespace `Cadence.Commanding`).

Command requests, approval and policy, the queue, release, dispatch and verification, command groups, and the COP-1 uplink gateway (a runtime plug-in).

## Features

Each is `Cadence.Commanding.<Feature>`, reached only through its top module and its `Contracts.*` modules. The role (ADR-026 section 3) is the one declared in `apps/cadence_platform/priv/architecture/area_map.exs`.

- **authoring** (1): `Requests`
- **orchestration** (7): `Application`, `CommandGroups`, `Composition`, `ProcessNamespace`, `Queue`, `RuntimeFactConsumer`, `Supervisor`
- **runtime** (1): `Uplink`
- **read** (16): `AuditSources`, `CommandCatalog`, `CommandCounts`, `CommandEndpoints`, `CommandGroupViews`, `CommandObservables`, `CommandPreflight`, `CommandRequestHistory`, `Commands`, `ExpiredGroupAttention`, `GroupPasses`, `PassUplink`, `SpacecraftUplink`, `UplinkBlockedAttention`, `UplinkContacts`, `VerifierSeries`

## Contracts

Features with `Contracts.*` modules (the values and behaviours other areas may name): `CommandGroups`, `Queue`, `Requests`, `Uplink`.

## Registered contributions

This area's modules the root composition registers into other apps' lists (`config <app>, <key>`):

- `cadence_workspace` `:operational_observable_kinds`: `Cadence.Commanding.CommandObservables.CommandQueueDepth`
- `cadence_workspace` `:organization_audit_sources`: `Cadence.Commanding.AuditSources.CommandEvents`
- `cadence_mission_runtime` `:runtime_plugins`: `Cadence.Commanding.Uplink.Runtime.Plugin`
- `cadence_mission_runtime` `:runtime_activity_outcomes`: `Cadence.Commanding.CommandObservables.RuntimeActivityOutcomes`
- `cadence_attention` `:attention_sources`: `Cadence.Commanding.UplinkBlockedAttention`, `Cadence.Commanding.ExpiredGroupAttention`, `Cadence.Commanding.Commands.QueueSource`
- `cadence_attention` `:attention_actors`: `Cadence.Commanding.CommandGroups.AttentionActions`
- `cadence_contacts` `:pass_contributions`: `Cadence.Commanding.PassUplink.Contribution`
- `cadence_fleet` `:activation_participants`: `Cadence.Commanding.Queue.ActivationParticipant`

## Schema

Postgres schema `commanding` (8 tables), baseline in `apps/cadence_commanding/priv/repo/commanding/`; every schema module sets `@schema_prefix "commanding"`.

## Dependencies

Areas: `attention`, `contacts`, `fleet`, `ground_network`, `mission_runtime`, `models`, `telemetry`, and Platform.
Packages: `cadence_boundary`, `cadence_capabilities`, `cadence_contributions`, `cadence_catalog`, `cadence_flight_types`, `cadence_semantics`.

Direction is ADR-026 section 2, enforced by Mix and `mix cadence.architecture.check`. Tests: `mix test.commanding` from the repo root, or `mix test` in this app.
