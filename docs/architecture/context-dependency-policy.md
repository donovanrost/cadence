---
title: Cadence Layer and Context Dependency Policy
tags: [developer, architecture, boundaries, layers, xref]
status: active
created: 2026-07-18
updated: 2026-12-13
owner: Cadence core architecture
---

# Cadence Layer and Context Dependency Policy

## Purpose

This policy states which code may depend on which, and how the checker knows. It implements
[ADR-025](../decisions/025-three-planes-platform-and-libraries.md), which supersedes the earlier
bounded-context matrix and its path ledgers. The authority model behind it is
[ADR-015](../decisions/015-management-control-data-plane-architecture.md); the end state is
described in the [plane target architecture](management-control-data-plane-target.md).

Dependencies point from caller to callee. Asynchronous facts cross boundaries as events or
projections; synchronous calls use the callee's top module or its `Contracts.*` values.

## The namespace is the classification

Every module in a layer app's `lib` (`apps/cadence_<layer>/lib`) is named `Cadence.<Layer>.<Feature>...`.

| Layer prefix | Role |
| --- | --- |
| `Cadence.Management` | what is allowed and wanted: authoring, approval, policy, audit |
| `Cadence.Control` | what happens now or next: execution, scheduling, reconciliation, building runtime specs |
| `Cadence.Data` | live execution: runtime, ingress, protocol, telemetry, delivery adapters |
| `Cadence.Platform` | tenancy, identity, and infrastructure; no flight logic |
| `Cadence.Reads` | the read edge: screen queries, projections, dashboard engine; no authority |

Also classified by where they live, not by prefix:
- **Libraries** are `packages/*` (`ccsds`, `xtce`, `sgp4`, `cadence_catalog`, `cadence_boundary`,
  `cadence_semantics`, `cadence_capabilities`, `cadence_flight_types`, `cadence_contributions`). They name themselves
  `Cadence.Boundary`, `Cadence.Semantics`, `Cadence.Capability`, `Cadence.Flight`, and so on,
  never with a layer prefix.
- **Web** is `cadence_web` (`CadenceWeb.*`).
- **Composition** is a fixed list outside the layers, in the root app `apps/cadence`:
  `Cadence.Application`, `Cadence.RootComposition`, `Cadence.ExtensionCatalog`, smoke checks and Mix
  tasks. It may reference any layer.

The bounded context is the `<Feature>` segment. A feature that spans authorities is one feature
name in each layer it touches: `Management.Commanding`, `Control.Commanding`, `Data.Commanding`.
There are no delegate facades or compatibility aliases; callers use the owning module. There is no
root `Cadence` facade.

## Direction table

| From | May depend on |
| --- | --- |
| web | Reads, every plane's public surface, Platform, libraries |
| Reads | Management, Control, Data (read-only), Platform, libraries |
| Control | Management and Data public surfaces, Platform, libraries |
| Management | Platform, libraries |
| Data | Platform, libraries |
| Platform | libraries |
| libraries | other libraries |

- Mix enforces this table (stage 2): each layer is its own app, and its `mix.exs` has no dependency on
  a layer above it, so a wrong-way reference fails `mix compile --warnings-as-errors` and
  `mix workspace.check`. The checker no longer has a direction rule.
- No plane or Platform depends on Reads or web.
- Management and Data never depend on each other. Control translates: it turns approved management
  artifacts into the specs, pushes and leases that data runs from (ADR-025 section 6).
- When a workflow seems to need a reverse dependency, move the decision to the layer that owns it,
  expose a `Contracts.*` type or top-module function, have control pass the value down, or (for pure
  code) use a library. Do not add a wrapper, `defdelegate` or alias.

## Public surface and sealing

Another layer may reference only a feature's **top module** (for example
`Cadence.Control.Commanding`) or its **`Contracts.*`** modules (for example
`Cadence.Management.Commanding.Contracts.ApprovedCommand`). Everything else in a feature is
internal. A top module carries only what outsiders call.

The rule holds for every plane and Platform feature; there is no list. Reads features are never
sinks of it (nothing outside Reads references them). A port behaviour that another layer implements
lives under the owning feature's `Contracts`.

## Schemas are private to their feature

An Ecto schema (`use Ecto.Schema`) belongs to one layer and one feature, and no other feature may
reference it, in its own layer or another. Hand rows across a boundary as `Contracts.*` values.

The exception is Reads, which may use any feature's schemas for queries and never for writes. A
query that serves a screen and needs several features' tables is a Reads query: one statement, joining
the tables, not several owners' results merged in Elixir (DEC-ORCH-8).

The same ownership applies to table names in raw SQL strings and `x in "table"` sources. Cross-feature
SQL that a plane needs for an operational decision stays one statement in Reads, and the plane reaches
it through a port behaviour in its own layer, wired by a config key (DEC-ORCH-19, below).

Reads writes nothing. It may not write another layer's schema, and it may not call a plane or Platform
function whose name starts with a write verb, except four reviewed Platform entries:
`OperationalEvents.persist_event`, `Jobs.enqueue` (its own rebuild), `Observability.record_metric` and
`ScopedReadUpdates.publish` (DEC-ORCH-22, DEC-ORCH-23). The verb heuristic is a name check and does not
see `apply/3`, captures or a module held in a variable, so review still matters. An action a screen
triggers is the console's call to the owning plane; Reads builds the items.

## Sanctioned data-owned behaviour

Data may call a behaviour that another layer implements only when: the behaviour module lives in data;
the data call site names only the behaviour, never the implementing module; and any config key that
holds a module of another layer is documented in the behaviour's moduledoc. The one case is
`MissionRuntime.Engine.Contracts.SessionQualification` (`:uplink_session_policy`, `config :cadence_mission_runtime`). Everything else flows as specs, pushes
and leases built by control.

The checker states this as the **config inversion** rule (DEC-SP-4): a `config :cadence_<layer>, :key, Module`
that a layer reads with `Application.get_env`, where that layer may not depend on the module, needs a
behaviour with `@callback`s in the reader's layer or in Platform, whose `@moduledoc` has the line
`Inversion (DEC-SP-4): config :cadence_<layer>, :<key>`. A port that another layer implements lives under the
owning feature's `Contracts` (DEC-ORCH-19). The plane-side ports for Reads SQL (for example
`Configuration.Contracts.GenerationBuilder`) follow it.

## Composition

Composition modules (`Cadence.Application`, `Cadence.ExtensionCatalog`, `Smoke.*`, Mix tasks) wire the
layers together. No plane, Reads or Platform module may reference one, except `Cadence.RootComposition`.
A layer reaches an extension registry through a Platform port with a config key
(`Platform.ExtensionPorts`). Mix enforces this: no layer app depends on the root app, so a reference
does not compile.

## Contracts purity

A `Contracts` module references only other `Contracts` modules, libraries and Platform top modules, and
reads no application or system environment (`Application.get_env/2`, `System.get_env/1`, ...). A
configured value reaches it from the feature's top module as an argument (for example
`Management.Commanding.fleet_reach_threshold/0` passes the threshold to `CommandPolicy`). Clock and id
calls such as `DateTime.utc_now/0` stay allowed as defaults (DEC-ORCH-20, DEC-ORCH-26).

## Libraries

A package has no Repo, processes, ETS or schemas, and depends on nothing in `apps/`. A package module
defined under `Cadence.<Layer>.` is a violation.

## Executable enforcement

```bash
mix workspace.run -t cadence.architecture.check -p cadence --env-var MIX_ENV=test
```

(`scripts/gate backend` runs it.) The check compiles `apps/cadence_web` and its dependencies, reads
the compiler manifests for one module index across projects, and fails closed when the inventory is
stale, incomplete or duplicated. It reports:

1. **direction**: an edge the table above forbids;
2. **schema internal**: a feature referencing another feature's schema (Reads excepted);
3. **reads write**: Reads naming a foreign schema together with a `Repo` write, within one function
   clause, or calling a plane or Platform write-verb function not on the allow-list;
4. **public surface**: a reference into any plane or Platform feature that is neither its top module
   nor a `Contracts.*` module;
5. **library purity**: a package using a Repo, process, ETS or schema, or naming `apps/`;
6. **unclassified**: a module with no layer;
7. **raw SQL tables**: a table name in a SQL string or `x in "table"` source owned by another feature
   (Reads excepted);
8. **config inversion**: a config-held module without a documented port behaviour;
9. **composition reference**: a layer module referencing a composition module other than
   `Cadence.RootComposition`; and
10. **source size** and the other structural checks.

There is no tolerated-debt baseline: a finding fails the gate. Fix the dependency in the change that introduces it.
