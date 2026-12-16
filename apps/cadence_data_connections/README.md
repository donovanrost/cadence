# Cadence Data connections

`apps/cadence_data_connections` (OTP app `:cadence_data_connections`, namespace `Cadence.DataConnections`).

Where each mission's data lives and is read from: data-source definitions and bindings, credentials, health probes, source watermarks and provisioning of managed stores.

## Features

Each is `Cadence.DataConnections.<Feature>`, reached only through its top module and its `Contracts.*` modules. The role (ADR-026 section 3) is the one declared in `apps/cadence_platform/priv/architecture/area_map.exs`.

- **authoring** (3): `DataSourceCredentials`, `DataSources`, `ManagedResources`
- **orchestration** (6): `Application`, `Composition`, `DataSourceOperations`, `DataSourceWrites`, `ManagedResourceOperations`, `Supervisor`
- **runtime** (3): `SourceHealth`, `SourceState`, `SourceWatermarks`
- **read** (3): `AuditSources`, `DataSourceDirectory`, `DataSourceViews`

## Contracts

Features with `Contracts.*` modules (the values and behaviours other areas may name): `DataSourceOperations`, `DataSourceWrites`, `DataSources`, `ManagedResources`, `SourceHealth`, `SourceState`, `SourceWatermarks`.

## Registered contributions

This area's modules the root composition registers into other apps' lists (`config <app>, <key>`):

- `cadence_workspace` `:organization_audit_sources`: `Cadence.DataConnections.AuditSources.DataSourceEvents`
- `cadence_mission_runtime` `:runtime_plugins`: `Cadence.DataConnections.SourceWatermarks.Runtime.Plugin`
- `cadence_platform` `:operational_event_vocabularies`: `Cadence.DataConnections.SourceState.Contracts.SourceStateEvents`, `Cadence.DataConnections.DataSources.Contracts.OperationalEvents`

Registered lists this area reads (`config :cadence_data_connections`), and the modules registered in them:

- `:job_handlers`: `Cadence.DataConnections.DataSourceOperations.ManagedQuestDBProvisioningJobs`, `Cadence.DataConnections.DataSourceOperations.TSDBBackendLifecycleJobs`
- `:questdb_schema`: `Cadence.Telemetry.Probes.QuestDBSchema`
- `:switch_guard`: `Cadence.Workspace.PlatformBindings`

## Schema

Postgres schema `data_connections` (10 tables), baseline in `apps/cadence_data_connections/priv/repo/data_connections/`; every schema module sets `@schema_prefix "data_connections"`.

## Dependencies

Areas: `mission_runtime`, and Platform.
Packages: `cadence_boundary`, `cadence_capabilities`, `cadence_contributions`, `cadence_catalog`, `cadence_flight_types`, `cadence_semantics`.

Direction is ADR-026 section 2, enforced by Mix and `mix cadence.architecture.check`. Tests: `mix test.data_connections` from the repo root, or `mix test` in this app.
