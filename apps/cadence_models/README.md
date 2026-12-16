# Cadence Models

`apps/cadence_models` (OTP app `:cadence_models`, namespace `Cadence.Models`).

What a spacecraft is and speaks: the command and telemetry catalog, mission models, their declarations and plans, and the revisions authors submit. Promoting a revision to the fleet is Fleet's.

## Features

Each is `Cadence.Models.<Feature>`, reached only through its top module and its `Contracts.*` modules. The role (ADR-026 section 3) is the one declared in `apps/cadence_platform/priv/architecture/area_map.exs`.

- **authoring** (9): `AuthoredHead`, `AuthoredLayer`, `Catalog`, `CatalogApids`, `CatalogReimport`, `CatalogUpload`, `MissionModels`, `PacketDefinitions`, `TelemetryProjection`
- **read** (11): `Application`, `ApprovalRows`, `CatalogApidViews`, `CatalogChoices`, `CatalogCompositions`, `CatalogDiff`, `CatalogRequesters`, `CatalogRevisionBase`, `CatalogSystems`, `CompositionActors`, `RevisionPlans`

## Contracts

Features with `Contracts.*` modules (the values and behaviours other areas may name): `Catalog`, `MissionModels`.

## Registered contributions

This area's modules the root composition registers into other apps' lists (`config <app>, <key>`):

- `cadence_platform` `:operational_event_vocabularies`: `Cadence.Models.Catalog.Contracts.OperationalEvents`

Registered lists this area reads (`config :cadence_models`), and the modules registered in them:

- `:job_handlers`: `Cadence.Models.Catalog`
- `:withdrawn_decisions`: `Cadence.Fleet.ModelPromotion.WithdrawnPins`

## Schema

Postgres schema `models` (18 tables), baseline in `apps/cadence_models/priv/repo/models/`; every schema module sets `@schema_prefix "models"`.

## Dependencies

Platform only.
Packages: `cadence_boundary`, `cadence_capabilities`, `cadence_contributions`, `cadence_catalog`, `cadence_flight_types`, `cadence_semantics`.

Direction is ADR-026 section 2, enforced by Mix and `mix cadence.architecture.check`. Tests: `mix test.models` from the repo root, or `mix test` in this app.
