# Cadence Telemetry

`apps/cadence_telemetry` (OTP app `:cadence_telemetry`, namespace `Cadence.Telemetry`).

Telemetry storage and query, the semantic observation store, limits, alarms, derived telemetry, packet bindings, decom and APID selection, and the limit and monitoring config kinds.

## Features

Each is `Cadence.Telemetry.<Feature>`, reached only through its top module and its `Contracts.*` modules. The role (ADR-026 section 3) is the one declared in `apps/cadence_platform/priv/architecture/area_map.exs`.

- **authoring** (4): `DerivedTelemetryKind`, `PacketBindingInputs`, `PacketBindings`, `TelemetryDecom`
- **orchestration** (5): `AlarmActions`, `DerivedTelemetryHandoff`, `Monitoring`, `Probes`, `ReplayRuns`
- **runtime** (6): `Alarms`, `DerivedTelemetry`, `Limits`, `Query`, `Semantics`, `Storage`
- **read** (29): `AlarmContext`, `AlarmEpisodes`, `AlarmEvents`, `AlarmHistory`, `AlarmList`, `Application`, `AuditSources`, `DerivedPoints`, `DurableReceiptCache`, `LimitBands`, `LimitViews`, `MonitoredParameters`, `PointCatalog`, `PointConditions`, `PointHistory`, `PointInfo`, `PointLimitState`, `PointParameters`, `PointSearch`, `RawObservations`, `RelayRefusalAttention`, `SampleOrigin`, `SpacecraftLive`, `TelemetryDecomConfigs`, `TelemetryDecomViews`, `TelemetryLatest`, `TelemetryObservables`, `TelemetryReceipts`, `TelemetryViews`

## Contracts

Features with `Contracts.*` modules (the values and behaviours other areas may name): `DerivedTelemetry`, `Limits`, `PacketBindings`, `Query`, `Semantics`, `Storage`, `TelemetryDecom`.

## Registered contributions

This area's modules the root composition registers into other apps' lists (`config <app>, <key>`):

- `cadence_workspace` `:data_source_adapters`: `Cadence.Telemetry.Probes.Telemetry`
- `cadence_workspace` `:operational_observable_kinds`: `Cadence.Telemetry.TelemetryObservables.ConstellationHealth`, `Cadence.Telemetry.TelemetryObservables.IngressProcessingLatency`
- `cadence_workspace` `:organization_audit_sources`: `Cadence.Telemetry.AuditSources.AlarmEvents`
- `cadence_mission_runtime` `:runtime_plugins`: `Cadence.Telemetry.Storage.Runtime.Plugin`, `Cadence.Telemetry.Semantics.Runtime.Plugin`
- `cadence_data_connections` `:questdb_schema`: `Cadence.Telemetry.Probes.QuestDBSchema`
- `cadence_platform` `:operational_event_vocabularies`: `Cadence.Telemetry.Limits.Contracts.OperationalEvents`, `Cadence.Telemetry.Storage.Contracts.OperationalEvents`
- `cadence_attention` `:attention_sources`: `Cadence.Telemetry.RelayRefusalAttention`, `Cadence.Telemetry.AlarmEpisodes.QueueSource`, `Cadence.Telemetry.MonitoredParameters.QueueSource`
- `cadence_fleet` `:generation_observers`: `Cadence.Telemetry.AlarmActions.GenerationObserver`
- `cadence_fleet` `:application_definitions`: `Cadence.Telemetry.TelemetryDecom`
- `cadence_fleet` `:application_input_sources`: `Cadence.Telemetry.PacketBindingInputs`
- `cadence_fleet` `:application_status_providers`: `Cadence.Telemetry.TelemetryDecomViews.Status`
- `cadence_fleet` `:activation_participants`: `Cadence.Telemetry.Monitoring.ActivationParticipant`

Registered lists this area reads (`config :cadence_telemetry`), and the modules registered in them:

- `:job_handlers`: 6 modules (Telemetry 6)
- `:telemetry_current_value_store`: `Cadence.Telemetry.Storage.CurrentValueStore.ETS`
- `:telemetry_storage`: `Cadence.Telemetry.Storage.Storage.Writers.QuestDB`
- `:telemetry_history_store`: `Cadence.Telemetry.Storage.HistoryStore.QuestDB`

## Schema

Postgres schema `telemetry` (28 tables), baseline in `apps/cadence_telemetry/priv/repo/telemetry/`; every schema module sets `@schema_prefix "telemetry"`.

## Dependencies

Areas: `attention`, `data_connections`, `fleet`, `mission_runtime`, `models`, and Platform.
Packages: `cadence_boundary`, `cadence_capabilities`, `cadence_contributions`, `cadence_catalog`, `cadence_flight_types`, `cadence_semantics`.

Direction is ADR-026 section 2, enforced by Mix and `mix cadence.architecture.check`. Tests: `mix test.telemetry` from the repo root, or `mix test` in this app.
