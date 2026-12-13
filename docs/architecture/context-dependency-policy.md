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

Every module in `apps/cadence/lib` is named `Cadence.<Layer>.<Feature>...`.

| Layer prefix | Role |
| --- | --- |
| `Cadence.Management` | what is allowed and wanted: authoring, approval, policy, audit |
| `Cadence.Control` | what happens now or next: execution, scheduling, reconciliation, building runtime specs |
| `Cadence.Data` | live execution: runtime, ingress, protocol, telemetry, delivery adapters |
| `Cadence.Platform` | tenancy, identity, and infrastructure; no flight logic |
| `Cadence.Reads` | the read edge: screen queries, projections, dashboard engine; no authority |

Also classified by where they live, not by prefix:
- **Libraries** are `packages/*` (`ccsds`, `xtce`, `sgp4`, `cadence_catalog`, `cadence_boundary`,
  `cadence_semantics`, `cadence_capabilities`, `cadence_flight_types`). They name themselves
  `Cadence.Boundary`, `Cadence.Semantics`, `Cadence.Capability`, `Cadence.Flight`, and so on,
  never with a layer prefix.
- **Web** is `cadence_web` (`CadenceWeb.*`).
- **Composition** is a fixed list outside the layers: `Cadence.Application`,
  `Cadence.RootComposition`, `Cadence.ExtensionCatalog`, smoke checks and Mix tasks. It may
  reference any layer.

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

A feature whose rule the checker enforces is **sealed**; the list is `planes/sealed_features.txt`
and is being widened to every feature. Edges into unsealed features are reported as information.

## Schemas are private to their feature

An Ecto schema (`use Ecto.Schema`) belongs to one layer and one feature, and no other feature may
reference it, in its own layer or another. Hand rows across a boundary as `Contracts.*` values.

The exception is Reads, which may use any feature's schemas for queries and never for writes. A
query that serves a screen and needs several features' tables is a Reads query: one statement, joining
the tables, not several owners' results merged in Elixir (DEC-ORCH-8). Reads may also write a Platform
audit event from the dashboard resolve path, which is not plane state.

## Sanctioned data-owned behaviour

Data may call a behaviour that another layer implements only when: the behaviour module lives in data;
the data call site names only the behaviour, never the implementing module; and any config key that
holds a module of another layer is documented in the behaviour's moduledoc. The one case is
`Data.Runtime.SessionQualification` (`:uplink_session_policy`). Everything else flows as specs, pushes
and leases built by control.

## Libraries

A package has no Repo, processes, ETS or schemas, and depends on nothing in `apps/`. A package module
defined under `Cadence.<Layer>.` is a violation.

## Executable enforcement

```bash
mix workspace.run -t cadence.architecture.check -p cadence --env-var MIX_ENV=test
```

(`planes/gate backend` runs it.) The check compiles `apps/cadence_web` and its dependencies, reads
the compiler manifests for one module index across projects, and fails closed when the inventory is
stale, incomplete or duplicated. It reports:

1. **direction**: an edge the table above forbids;
2. **schema internal**: a feature referencing another feature's schema (Reads excepted);
3. **reads write**: Reads naming a foreign schema together with a `Repo` write, within one function
   clause;
4. **public surface**: a reference into a sealed feature that is neither its top module nor a
   `Contracts.*` module;
5. **library purity**: a package using a Repo, process, ETS or schema, or naming `apps/`;
6. **dashboard boundary**: dashboard source, registry and evidence code reaching management, control
   or the Repo directly instead of Reads or a configured provider;
7. **unclassified**: a module with no layer; and
8. **source size** and the other structural checks.

There is no tolerated-debt baseline: `planes/wrong_way_baseline.tsv` is empty and a finding fails the
gate. Fix the dependency in the change that introduces it.

Transitional pieces still in the tree and removed by node Z1: the `planes/MAP.tsv` fallback
(`PlaneMap`), `LegacyContext` and `LegacyRowLedger` (the old path-keyed context matrix, applied only
between files that have not moved), and `SealedFeatures`.
