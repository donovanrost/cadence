# Cadence Platform

`apps/cadence_platform` (OTP app `:cadence_platform`, namespace `Cadence.Platform`).

Tenancy, identity (`Scope`, accounts, auth, organizations, people, platform admins, platform audit), policy, jobs, secrets, observability, the event bus, operational events, retention, notifications and scoped settings storage. No flight logic.

## Features

Each is `Cadence.Platform.<Feature>`, reached only through its top module and its `Contracts.*` modules. The role (ADR-026 section 3) is the one declared in `apps/cadence_platform/priv/architecture/area_map.exs`.

- **authoring** (2): `Accountability`, `Extensions`
- **read** (3): `PendingInvitations`, `PlatformDirectory`, `UserMemberships`
- **platform** (51): `Accounts`, `Application`, `Architecture`, `Auth`, `BulkInsert`, `BulkLookup`, `Composition`, `ConfigFields`, `ConfigKind`, `ContentHash`, `DevProfile`, `Drain`, `DurableFile`, `EventBus`, `ExitShape`, `ExtensionPorts`, `IntervalSnapshots`, `JSONBoundary`, `Jobs`, `JsonDocument`, `Listing`, `Missions`, `Notifications`, `Observability`, `ObservableIntervals`, `ObservableMetricSamples`, `OperationalEvents`, `OrganizationPeople`, `OrganizationScope`, `Organizations`, `Params`, `PlatformAdmins`, `PlatformAudit`, `Policy`, `PreparedSendEvidence`, `ProcessNamespace`, `ReadMemo`, `RedactedJson`, `ReplayId`, `Repo`, `ResolutionEvidence`, `Retention`, `SaveTrail`, `ScopedReadUpdates`, `ScopedSettings`, `Secrets`, `SegmentArchive`, `SettingsAccess`, `SnapshotCall`, `Supervisor`, `TransportIntervals`

## Contracts

Features with `Contracts.*` modules (the values and behaviours other areas may name): `Accounts`, `Auth`, `Extensions`, `Jobs`, `Listing`, `Missions`, `Notifications`, `Observability`, `OperationalEvents`, `Organizations`, `Retention`, `Secrets`, `SegmentArchive`.

## Registered contributions

Registered lists this area reads (`config :cadence_platform`), and the modules registered in them:

- `:ecto_repos`: `Cadence.Platform.Repo`
- `:extension_ports`: `Cadence.ExtensionCatalog`
- `:operational_event_vocabularies`: 12 modules (Contacts 1, DataConnections 2, Fleet 1, GroundNetwork 1, MissionRuntime 3, Models 1, Telemetry 2, Workspace 1)

## Schema

Postgres schema `platform` (16 tables), baseline in `apps/cadence_platform/priv/repo/platform/`; every schema module sets `@schema_prefix "platform"`.

## Dependencies

No areas (Platform is the base).
Packages: `cadence_boundary`, `cadence_catalog`, `cadence_flight_types`, `cadence_semantics`.

Direction is ADR-026 section 2, enforced by Mix and `mix cadence.architecture.check`. Tests: `mix test.platform` from the repo root, or `mix test` in this app.
