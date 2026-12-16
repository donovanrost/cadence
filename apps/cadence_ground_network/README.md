# Cadence Ground network

`apps/cadence_ground_network` (OTP app `:cadence_ground_network`, namespace `Cadence.GroundNetwork`).

Stations and their geometry, providers and their accounts, credentials, grants and audit, comms (transports, routing rules, link profiles, path templates), element sets, ephemeris and its uploads, pass prediction, provider clients, opportunity search, provider events and delivery listeners.

## Features

Each is `Cadence.GroundNetwork.<Feature>`, reached only through its top module and its `Contracts.*` modules. The role (ADR-026 section 3) is the one declared in `apps/cadence_platform/priv/architecture/area_map.exs`.

- **authoring** (14): `Comms`, `GroundStations`, `LinkProfiles`, `PassPredictionJobs`, `ProviderAccountDetail`, `ProviderAccountDirectory`, `ProviderAccountGrants`, `ProviderAccountHistory`, `ProviderAccountWrites`, `ProviderAccounts`, `ProviderAudit`, `ProviderCredentials`, `ProviderDeliveryCredentials`, `ProviderSetup`
- **orchestration** (20): `Application`, `Composition`, `DeliveryListeners`, `DeliveryPolicyEvaluator`, `ElementSets`, `Ephemeris`, `EphemerisUploadJobs`, `FleetOpportunitySearch`, `MissionProviders`, `PassPrediction`, `ProviderClients`, `ProviderContact`, `ProviderCredentialResolver`, `ProviderCursors`, `ProviderEvents`, `ProviderEvidenceStore`, `ProviderGrants`, `ProviderScheduling`, `Providers`, `Supervisor`
- **read** (11): `AuditSources`, `CommsDirectory`, `CommsViews`, `EphemerisViews`, `GroundNetworkObservables`, `PassGeometry`, `ProviderDeliveryGenerations`, `ProviderEphemerisAttention`, `SpacecraftRouteDocument`, `StationWindowActors`, `TransportProviderOptions`

## Contracts

Features with `Contracts.*` modules (the values and behaviours other areas may name): `Comms`, `ElementSets`, `Ephemeris`, `GroundStations`, `LinkProfiles`, `MissionProviders`, `PassPrediction`, `ProviderAccountGrants`, `ProviderAccounts`, `ProviderAudit`, `ProviderCredentials`, `ProviderCursors`, `ProviderDeliveryCredentials`, `ProviderEvents`, `ProviderSetup`, `Providers`.

## Registered contributions

This area's modules the root composition registers into other apps' lists (`config <app>, <key>`):

- `cadence_workspace` `:operational_observable_kinds`: `Cadence.GroundNetwork.GroundNetworkObservables.Connection`, `Cadence.GroundNetwork.GroundNetworkObservables.AntennaPointing`, `Cadence.GroundNetwork.GroundNetworkObservables.LinkRf`, `Cadence.GroundNetwork.GroundNetworkObservables.TransportBitrate`, `Cadence.GroundNetwork.GroundNetworkObservables.TransportExecutionState`
- `cadence_workspace` `:organization_audit_sources`: `Cadence.GroundNetwork.AuditSources.ProviderAccountEvents`
- `cadence_platform` `:operational_event_vocabularies`: `Cadence.GroundNetwork.ProviderAudit.Contracts.OperationalEvents`
- `cadence_attention` `:attention_sources`: `Cadence.GroundNetwork.ProviderEphemerisAttention`
- `cadence_fleet` `:mission_processes`: `Cadence.GroundNetwork.DeliveryListeners.MissionProcess`
- `cadence_fleet` `:spacecraft_archive_listeners`: `Cadence.GroundNetwork.PassPredictionJobs.SpacecraftArchiveListener`
- `cadence_fleet` `:activation_participants`: `Cadence.GroundNetwork.Comms.ActivationParticipant`

Registered lists this area reads (`config :cadence_ground_network`), and the modules registered in them:

- `:job_handlers`: `Cadence.GroundNetwork.PassPrediction`, `Cadence.GroundNetwork.Providers.EphemerisUploads`
- `:grant_revocation_listener`: `Cadence.Contacts.Bookings.ProviderGrants`
- `:reservation_listener`: `Cadence.Contacts.Bookings.ProviderEvents`
- `:archive_listener`: `Cadence.Contacts.Execution.ProviderArchiveReservations`

## Schema

Postgres schema `ground_network` (24 tables), baseline in `apps/cadence_ground_network/priv/repo/ground_network/`; every schema module sets `@schema_prefix "ground_network"`.

## Dependencies

Areas: `attention`, `fleet`, `mission_runtime`, `models`, and Platform.
Packages: `cadence_boundary`, `cadence_capabilities`, `cadence_contributions`, `cadence_catalog`, `cadence_flight_types`, `cadence_semantics`.

Direction is ADR-026 section 2, enforced by Mix and `mix cadence.architecture.check`. Tests: `mix test.ground_network` from the repo root, or `mix test` in this app.
