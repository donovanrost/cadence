# Cadence Fleet

`apps/cadence_fleet` (OTP app `:cadence_fleet`, namespace `Cadence.Fleet`).

Which spacecraft we fly and how they are configured: spacecraft, types (profiles), assignments, source endpoints, change sets and the ledger, governance, activation, model promotion and revision decisions, the fleet snapshot, the application framework, the per-mission process tree and the fleet directory.

## Features

Each is `Cadence.Fleet.<Feature>`, reached only through its top module and its `Contracts.*` modules. The role (ADR-026 section 3) is the one declared in `apps/cadence_platform/priv/architecture/area_map.exs`.

- **authoring** (24): `ActivationLocks`, `ActivationParticipants`, `ActivationPolicy`, `Activations`, `ApplicationInputs`, `Applications`, `CatalogAuthority`, `ChangeSetSpacecraft`, `ChangeSets`, `ConfigurationAccess`, `ConfigurationLock`, `ConfigurationReviews`, `ConfigurationSettings`, `Directory`, `Governance`, `ModelBindings`, `ModelRevisionDecisions`, `RequestSpacecraft`, `Snapshot`, `SourceEndpoints`, `Spacecraft`, `SpacecraftAssignments`, `SpacecraftDrafts`, `SpacecraftTypes`
- **orchestration** (13): `ActivationExecution`, `ActivationGenerations`, `ActivationRequests`, `Application`, `Composition`, `Configuration`, `Ingress`, `MissionControl`, `ModelPromotion`, `ProcessNamespace`, `ScidRoutes`, `SpacecraftConfiguration`, `Supervisor`
- **read** (27): `ActivationApplyAttention`, `ActiveModelBasis`, `AppStatus`, `ApplicationViews`, `AuditSources`, `CatalogDeclarations`, `CatalogOverview`, `CatalogRevisionSpacecraft`, `CatalogRollout`, `ChangeSetViewer`, `ConfigKindSchema`, `ConfigLabels`, `ConfigRevisionEvents`, `EntityNames`, `MissionApps`, `MissionModelApprovals`, `MissionRuntimeStatus`, `ModelApplyRefusals`, `ProfileDirectory`, `RevisionsInUse`, `SpacecraftCursor`, `SpacecraftMetadata`, `SpacecraftNames`, `SpacecraftSwitches`, `SpacecraftViews`, `TelemetryApplyRefusals`, `WithdrawnApprovalAttention`

## Contracts

Features with `Contracts.*` modules (the values and behaviours other areas may name): `ActivationGenerations`, `ActivationParticipants`, `Activations`, `AppStatus`, `ApplicationViews`, `Applications`, `ChangeSets`, `Directory`, `Governance`, `MissionControl`, `SourceEndpoints`, `Spacecraft`, `SpacecraftTypes`.

## Registered contributions

This area's modules the root composition registers into other apps' lists (`config <app>, <key>`):

- `cadence_workspace` `:organization_audit_sources`: `Cadence.Fleet.AuditSources.RevisionEvents`, `Cadence.Fleet.AuditSources.ModelEvents`
- `cadence_workspace` `:settings_sections`: `Cadence.Fleet.ActivationPolicy.SettingsSections`, `Cadence.Fleet.ConfigurationSettings.SettingsSections`
- `cadence_models` `:withdrawn_decisions`: `Cadence.Fleet.ModelPromotion.WithdrawnPins`
- `cadence_platform` `:operational_event_vocabularies`: `Cadence.Fleet.ActivationGenerations.Contracts.OperationalEvents`
- `cadence_attention` `:attention_sources`: `Cadence.Fleet.ActivationApplyAttention`, `Cadence.Fleet.WithdrawnApprovalAttention`, `Cadence.Fleet.ChangeSetViewer.QueueSource`

Registered lists this area reads (`config :cadence_fleet`), and the modules registered in them:

- `:generation_observers`: `Cadence.Telemetry.AlarmActions.GenerationObserver`
- `:mission_processes`: `Cadence.GroundNetwork.DeliveryListeners.MissionProcess`, `Cadence.Contacts.Schedule.MissionProcess`
- `:approval_tightening`: `Cadence.ContactPlanning.PlanningPolicies.GrantSuspension`
- `:application_definitions`: `Cadence.Telemetry.TelemetryDecom`
- `:application_input_sources`: `Cadence.Telemetry.PacketBindingInputs`
- `:application_status_providers`: `Cadence.Telemetry.TelemetryDecomViews.Status`
- `:spacecraft_archive_listeners`: `Cadence.GroundNetwork.PassPredictionJobs.SpacecraftArchiveListener`
- `:activation_participants`: `Cadence.GroundNetwork.Comms.ActivationParticipant`, `Cadence.Fleet.ChangeSets.FleetParticipant`, `Cadence.Contacts.Execution.ActivationParticipant`, `Cadence.Commanding.Queue.ActivationParticipant`, `Cadence.Telemetry.Monitoring.ActivationParticipant`

## Schema

Postgres schema `fleet` (35 tables), baseline in `apps/cadence_fleet/priv/repo/fleet/`; every schema module sets `@schema_prefix "fleet"`.

## Dependencies

Areas: `attention`, `mission_runtime`, `models`, and Platform.
Packages: `cadence_boundary`, `cadence_capabilities`, `cadence_contributions`, `cadence_catalog`, `cadence_flight_types`, `cadence_semantics`.

Direction is ADR-026 section 2, enforced by Mix and `mix cadence.architecture.check`. Tests: `mix test.fleet` from the repo root, or `mix test` in this app.
