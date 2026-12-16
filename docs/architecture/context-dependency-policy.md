---
title: Cadence Area and Context Dependency Policy
tags: [developer, architecture, boundaries, areas, xref]
status: active
created: 2026-07-18
updated: 2026-12-17
owner: Cadence core architecture
---

# Cadence Area and Context Dependency Policy

## Purpose

This policy states which code may depend on which, and how the checker knows. It implements
[ADR-026](../decisions/026-product-areas.md), which amends
[ADR-025](../decisions/025-three-planes-platform-and-libraries.md) (the planes became roles inside
product areas). The authority model behind it is
[ADR-015](../decisions/015-management-control-data-plane-architecture.md). The earlier plane layout is
described in the [plane target architecture](management-control-data-plane-target.md) (superseded).

Dependencies point from caller to callee. Asynchronous facts cross boundaries as events or
projections; synchronous calls use the callee's top module or its `Contracts.*` values.

## The namespace is the classification

Every module in an area app's `lib` (`apps/cadence_<area>/lib`) is named `Cadence.<Area>.<Feature>...`.

| Namespace | App | Owns |
| --- | --- | --- |
| `Cadence.Platform` | `cadence_platform` | tenancy, identity, policy, jobs, secrets, observability, event bus, operational events; no flight logic |
| `Cadence.MissionRuntime` | `cadence_mission_runtime` | the shared live-execution engine; names no other area |
| `Cadence.Attention` | `cadence_attention` | what needs an operator; names no source |
| `Cadence.Models` | `cadence_models` | catalog, mission models, revisions |
| `Cadence.Fleet` | `cadence_fleet` | spacecraft and their configuration, activation, governance, the fleet directory |
| `Cadence.DataConnections` | `cadence_data_connections` | data sources, credentials, health, managed stores |
| `Cadence.GroundNetwork` | `cadence_ground_network` | stations, providers, comms, ephemeris, pass prediction |
| `Cadence.Contacts` | `cadence_contacts` | a pass from booking to settlement |
| `Cadence.ContactPlanning` | `cadence_contact_planning` | requirements, policies, plans, the planner |
| `Cadence.Telemetry` | `cadence_telemetry` | telemetry storage and query, limits, alarms, derived telemetry |
| `Cadence.Commanding` | `cadence_commanding` | command requests, queue, dispatch, verification, uplink gateway |
| `Cadence.Workspace` | `cadence_workspace` | dashboards, composed screens, event log, audit, settings |

Also classified by where they live, not by prefix:
- **Libraries** are `packages/*` (`ccsds`, `xtce`, `sgp4`, `cadence_catalog`, `cadence_boundary`,
  `cadence_semantics`, `cadence_capabilities`, `cadence_flight_types`, `cadence_contributions`). They
  name themselves `Cadence.Boundary`, `Cadence.Semantics`, `Cadence.Capability`, `Cadence.Flight`,
  `Cadence.Contribution` and so on, never with an area namespace.
- **Web** is `cadence_web` (`CadenceWeb.*`; console modules are `CadenceWeb.Console.<Area>.*`).
- **Composition** is a fixed list outside the areas, in the root app `apps/cadence`:
  `Cadence.Application`, `Cadence.RootComposition`, `Cadence.ExtensionCatalog`, smoke checks and Mix
  tasks. It may reference any area.

The bounded context is the `<Feature>` segment, and a feature has one name, in its area. There are no
delegate facades or compatibility aliases; callers use the owning module. There is no root `Cadence`
facade.

## The area map and roles

`apps/cadence_platform/priv/architecture/area_map.exs` lists every feature as `"<Namespace>.<Feature>" =>
{area, role}`. The checker reads it. A feature missing from the map, or an entry whose feature is gone,
fails the check, so a new feature gets its entry in the same commit.

The roles are the old planes, now inside an area:

| Role | Meaning |
| --- | --- |
| `authoring` | what is allowed and wanted: validation, approval, policy |
| `orchestration` | what happens now or next: execution, scheduling, reconciliation, building runtime specs |
| `runtime` | live execution; plug-ins are `Cadence.<Area>.<Feature>.Runtime.*` |
| `read` | screen queries and projections of the area; no authority |
| `platform` | Platform and Attention features |

Authoring features never call runtime code. Runtime is reached only through the exact specs that
orchestration pushes into the Mission runtime. A runtime plug-in may depend only on the Mission runtime,
Platform, packages and `Contracts`. Role edges inside an area are checked.

## Direction table

This is ADR-026 section 2 with the two amendments the code forced (DEC-X0-2: Commanding may depend on
Telemetry, Contacts on Data connections). It is acyclic.

| From | May depend on |
| --- | --- |
| web | every area, Platform, libraries |
| `workspace` | every other area, Platform, libraries |
| `commanding` | models, fleet, ground network, contacts, telemetry, mission runtime, attention, Platform, libraries |
| `contact_planning` | fleet, ground network, contacts, attention, Platform, libraries |
| `telemetry` | models, fleet, data connections, mission runtime, attention, Platform, libraries |
| `contacts` | fleet, ground network, data connections, mission runtime, attention, Platform, libraries |
| `ground_network` | models, fleet, mission runtime, attention, Platform, libraries |
| `fleet` | models, mission runtime, attention, Platform, libraries |
| `data_connections` | mission runtime, Platform, libraries |
| `mission_runtime`, `models`, `attention` | Platform, libraries |
| Platform | libraries |
| libraries | other libraries |

- Mix enforces this table: each area is its own app, and its `mix.exs` has no dependency on an app
  above it, so a wrong-way reference fails `mix compile --warnings-as-errors` and
  `mix workspace.check`. The checker adds cross-area edges, role edges and area cycles.
- No area or Platform depends on web or the root app.
- **Upstream areas never name downstream ones.** Where an upstream area needs downstream behaviour it
  defines a behaviour (a `Contracts.*` module with `@callback`s, documented as in "Config inversion"
  below) and the downstream area is registered in a list that only the root's composition block names
  (`config :cadence_<upstream>, :<key>`). Examples: activation participants, booking-outcome listeners,
  pass contributions, runtime plug-ins, attention sources and actors, dashboard observable kinds,
  organization-audit sources, settings sections.
- When a workflow seems to need a reverse dependency, move the decision to the area that owns it,
  expose a `Contracts.*` type or top-module function, have the orchestrating area pass the value down,
  or register a behaviour. Do not add a wrapper, `defdelegate` or alias. For pure code, use a library.
- Boundary (the compiler tracer) was evaluated and not adopted (DEC-BS-1): the checker keeps direction
  and sealing.

## Public surface and sealing

Another area may reference only a feature's **top module** (for example `Cadence.Commanding.Queue`) or
its **`Contracts.*`** modules (for example `Cadence.Commanding.Requests.Contracts.ApprovedCommand`).
Everything else in a feature is internal. A top module carries only what outsiders call. The console
(`CadenceWeb`) keeps access to read-role features' modules (the screen queries); an area does not. The
Mission runtime's internals are open to `Cadence.<Area>.<Feature>.Runtime.*` plug-ins alone. A port
behaviour that another area implements lives under the owning feature's `Contracts`.

Inside one area, a reference from one feature to a sibling's internals (neither its top module nor
`Contracts`) is allowed but counted: `mix cadence.architecture.check` prints
`Architecture sibling-internal references (informational)` and lists the rows with `--siblings`.

## Schemas are private to their feature, tables to their area

An Ecto schema (`use Ecto.Schema`) belongs to one feature, and no other feature may reference it, in its
own area or another. Hand rows across a boundary as `Contracts.*` values.

Every area has one Postgres schema (`@schema_prefix` on every schema module). Inside an area a statement
of any role may read and join all the area's tables, in one statement; a write verb on another feature's
table is a finding unless both are read-role. A screen query that spans several features of its area is
one statement, not several owners' results merged in Elixir (DEC-ORCH-8).

Across areas there is one sanctioned read: the **fleet directory**, two views in Fleet's schema
(`fleet.fleet_spacecraft_directory`, `fleet.fleet_source_endpoint_directory`) giving spacecraft and
source-endpoint identity (Name + SCID). Table names in raw SQL strings and `x in "table"` sources follow
the same rule: only the area's own schema, Platform's and the directory views. Everything else crosses
through a top module or `Contracts`.

Five foreign keys point from an earlier area to a later one (`contacts.provider_reservations` to
contact planning, three keys; `models.mission_model_authored_versions` to fleet, two keys). They are
added by the later area's baseline (DEC-DB-2) and remain residual coupling.

## Config inversion

A `config :cadence_<area>, :key, Module` that an area reads with `Application.get_env`, where that area
may not depend on the module, needs a behaviour with `@callback`s in the reader's area or in Platform,
whose `@moduledoc` has the line `Inversion (DEC-SP-4): config :cadence_<area>, :<key>`. Only the root's
composition block (`apps/cadence/config/config.exs`) names a higher area's module; an area's own
`config/layer.exs` and test config name only its own modules or a test double.

## Composition

Composition modules (`Cadence.Application`, `Cadence.ExtensionCatalog`, `Smoke.*`, Mix tasks) wire the
areas together. No area or Platform module may reference one, except `Cadence.RootComposition`. An area
reaches an extension registry through a Platform port with a config key (`Platform.ExtensionPorts`). Mix
enforces this: no area app depends on the root app.

## Contracts purity

A `Contracts` module references only other `Contracts` modules, libraries and Platform top modules, and
reads no application or system environment (`Application.get_env/2`, `System.get_env/1`, ...). A
configured value reaches it from the feature's top module as an argument. Clock and id calls such as
`DateTime.utc_now/0` stay allowed as defaults.

## Libraries

A package has no Repo, processes, ETS or schemas, and depends on nothing in `apps/`. A package module
defined under `Cadence.Platform.` is a violation.

## Executable enforcement

```bash
mix workspace.run -t cadence.architecture.check -p cadence --env-var MIX_ENV=test
```

(`scripts/gate backend` runs it.) The check compiles `apps/cadence_web` and its dependencies, reads
the compiler manifests for one module index across projects, and fails closed when the inventory is
stale, incomplete or duplicated. It reports:

1. **direction**: an edge the table above forbids;
2. **areas**: a feature missing from the area map (or a stale entry), a cross-area edge against the
   direction, a role edge inside an area, an area cycle;
3. **schema internal**: a feature referencing another feature's schema;
4. **raw SQL tables and cross-schema reads**: a table name owned by another feature or another area's
   schema (the fleet directory views excepted);
5. **public surface**: a reference into another area's feature that is neither its top module nor a
   `Contracts.*` module;
6. **library purity**: a package using a Repo, process, ETS or schema, or naming `apps/`;
7. **unclassified**: a module with no area;
8. **config inversion**: a config-held module without a documented port behaviour;
9. **composition reference**: an area module referencing a composition module other than
   `Cadence.RootComposition`; and
10. **source size** and the other structural checks.

There is no tolerated-debt baseline: a finding fails the gate. Fix the dependency in the change that
introduces it. The only informational output is the sibling-internal count.
