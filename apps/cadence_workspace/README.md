# Cadence Workspace

`apps/cadence_workspace` (OTP app `:cadence_workspace`, namespace `Cadence.Workspace`).

The operator's composed views: dashboard documents and the dashboard engine, the event log, the mission timeline, organization audit, settings and search.

## Features

Each is `Cadence.Workspace.<Feature>`, reached only through its top module and its `Contracts.*` modules. The role (ADR-026 section 3) is the one declared in `apps/cadence_platform/priv/architecture/area_map.exs`.

- **authoring** (2): `DashboardDefinitions`, `Settings`
- **orchestration** (1): `PlatformBindings`
- **read** (28): `Administration`, `Application`, `ChangeSetOutcome`, `Composition`, `ConsoleSample`, `Dashboards`, `EventDensity`, `EventLog`, `EventSentences`, `FactConsumers`, `FleetStatus`, `MissionEvents`, `MissionHealthSampler`, `MissionTimeline`, `OperationalEvidence`, `OperationalIntervals`, `OpsCounts`, `OrganizationAudit`, `OrganizationMissions`, `ProfileDetail`, `ProfileRouting`, `Readiness`, `SourceTelemetry`, `SpacecraftConfig`, `SpacecraftDetail`, `SpacecraftDirectory`, `SpacecraftPasses`, `Supervisor`

## Contracts

Features with `Contracts.*` modules (the values and behaviours other areas may name): `DashboardDefinitions`.

## Registered contributions

This area's modules the root composition registers into other apps' lists (`config <app>, <key>`):

- `cadence_data_connections` `:switch_guard`: `Cadence.Workspace.PlatformBindings`
- `cadence_platform` `:operational_event_vocabularies`: `Cadence.Workspace.DashboardDefinitions.Contracts.OperationalEvents`
- `cadence_attention` `:attention_sources`: `Cadence.Workspace.FleetStatus.QueueSource`, `Cadence.Workspace.Readiness.QueueSource`
- `cadence_attention` `:attention_directory`: `Cadence.Workspace.FleetStatus.Members`

Registered lists this area reads (`config :cadence_workspace`), and the modules registered in them:

- `:job_handlers`: `Cadence.Workspace.MissionEvents.Projection`
- `:data_source_adapters`: `Cadence.Workspace.Dashboards.Sources.Telemetry`, `Cadence.Telemetry.Probes.Telemetry`, `Cadence.Workspace.Dashboards.Sources.Limits`, `Cadence.Workspace.Dashboards.Sources.OperationalObservables`, `Cadence.Workspace.Dashboards.Sources.Events`
- `:operational_observable_kinds`: 10 modules (Commanding 1, Contacts 1, GroundNetwork 5, MissionRuntime 1, Telemetry 2)
- `:organization_audit_sources`: 15 modules (Commanding 1, ContactPlanning 2, Contacts 1, DataConnections 1, Fleet 2, GroundNetwork 1, Telemetry 1, Workspace 6)
- `:settings_sections`: `Cadence.Fleet.ActivationPolicy.SettingsSections`, `Cadence.Contacts.PassReviewSettings.SettingsSections`, `Cadence.Fleet.ConfigurationSettings.SettingsSections`

## Schema

Postgres schema `workspace` (15 tables), baseline in `apps/cadence_workspace/priv/repo/workspace/`; every schema module sets `@schema_prefix "workspace"`.

## Dependencies

Areas: `attention`, `commanding`, `contact_planning`, `contacts`, `data_connections`, `fleet`, `ground_network`, `mission_runtime`, `models`, `telemetry`, and Platform.
Packages: `cadence_boundary`, `cadence_capabilities`, `cadence_contributions`, `cadence_catalog`, `cadence_flight_types`, `cadence_semantics`.

Direction is ADR-026 section 2, enforced by Mix and `mix cadence.architecture.check`. Tests: `mix test.workspace` from the repo root, or `mix test` in this app.
