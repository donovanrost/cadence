# Cadence Mission runtime

`apps/cadence_mission_runtime` (OTP app `:cadence_mission_runtime`, namespace `Cadence.MissionRuntime`).

The shared live-execution engine: mission runtime and partitions, protocol, provider adapters, the ingress journal and archive, transport and uplink sessions, dispatch, the capability registry and mission generations. It names no other area; areas plug in through `Cadence.<Area>.<Feature>.Runtime.*` plug-ins.

## Features

Each is `Cadence.MissionRuntime.<Feature>`, reached only through its top module and its `Contracts.*` modules. The role (ADR-026 section 3) is the one declared in `apps/cadence_platform/priv/architecture/area_map.exs`.

- **runtime** (20): `ActionRequests`, `Application`, `Capabilities`, `Cfdp`, `Composition`, `Dispatch`, `Engine`, `Ingress`, `IngressArchive`, `IngressJournal`, `MissionGenerations`, `MissionRecords`, `ProcessNamespace`, `Protocol`, `ProviderAdapters`, `Replay`, `Retention`, `SemanticRuntime`, `Supervisor`, `UplinkSessions`
- **read** (3): `ProtocolAnomalies`, `ProtocolAnomalyNames`, `RuntimeObservables`

## Contracts

Features with `Contracts.*` modules (the values and behaviours other areas may name): `ActionRequests`, `Dispatch`, `Engine`, `Protocol`, `ProviderAdapters`, `Replay`, `RuntimeObservables`.

## Registered contributions

This area's modules the root composition registers into other apps' lists (`config <app>, <key>`):

- `cadence_workspace` `:operational_observable_kinds`: `Cadence.MissionRuntime.RuntimeObservables.RuntimeActivity`
- `cadence_platform` `:operational_event_vocabularies`: `Cadence.MissionRuntime.Engine.Contracts.OperationalEvents`, `Cadence.MissionRuntime.Engine.Contracts.ManagedOperationalEvents`, `Cadence.MissionRuntime.Engine.Contracts.ObservableOperationalEvents`

Registered lists this area reads (`config :cadence_mission_runtime`), and the modules registered in them:

- `:ingress_archive`: `Cadence.MissionRuntime.IngressArchive.FileSystem`
- `:protocol_record_archive`: `Cadence.MissionRuntime.Protocol.RecordArchive.FileSystem`
- `:runtime_plugins`: `Cadence.MissionRuntime.Capabilities.BuiltIns`, `Cadence.Telemetry.Storage.Runtime.Plugin`, `Cadence.DataConnections.SourceWatermarks.Runtime.Plugin`, `Cadence.Telemetry.Semantics.Runtime.Plugin`, `Cadence.Commanding.Uplink.Runtime.Plugin`
- `:uplink_session_policy`: `Cadence.Contacts.UplinkQualification.Session`
- `:runtime_activity_outcomes`: `Cadence.Commanding.CommandObservables.RuntimeActivityOutcomes`

## Schema

Postgres schema `mission_runtime` (28 tables), baseline in `apps/cadence_mission_runtime/priv/repo/mission_runtime/`; every schema module sets `@schema_prefix "mission_runtime"`.

## Dependencies

Platform only.
Packages: `cadence_boundary`, `cadence_capabilities`, `cadence_catalog`, `cadence_contributions`, `cadence_flight_types`, `cadence_semantics`.

Direction is ADR-026 section 2, enforced by Mix and `mix cadence.architecture.check`. Tests: `mix test.mission_runtime` from the repo root, or `mix test` in this app.
