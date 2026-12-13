# L1 Library design
Status: DESIGN

Scope: the 96 rows MAP.tsv assigns to L2, the pure helpers they call, and the plan for L2. No
production code moves in L1. Names are written for the tree as it is today; where PF1 will rename a
module (`Cadence.Ids` -> `Cadence.Platform.Ids`) the manifest in section 9 states the rule for
either case.

## 1. Decision in one page

1. **Four new packages**, not two:

   | Package | Namespace | Purpose |
   |---|---|---|
   | `cadence_boundary` | `Cadence.Boundary.*` | Stable ids, content digests, fingerprints, key/atom normalisation and secret-key detection: how a value is identified and decoded when it crosses a boundary. No dependencies. |
   | `cadence_semantics` | `Cadence.Semantics.*` | Pure ordered evaluation of parameters, algorithms, monitoring and derived-telemetry expressions, and the decoder from a mission-model runtime plan. |
   | `cadence_capabilities` | `Cadence.Capability.*` | Capability definitions (descriptors, validation, the five managed definitions) and the dispatch value types they configure (binding rules, binding sets, capability instances, selectors). |
   | `cadence_flight_types` | `Cadence.Flight.*` | Data-source, raw-evidence, listen-endpoint and provider-response vocabulary that management and data both hold. |

   `cadence_catalog` stays as it is (portable catalog vocabulary for external peers). Nothing is
   merged into it, because the pure code does not belong to "command and telemetry catalog models".
   It gains a dependency on `cadence_boundary`.

2. **Only 50 of the 96 files become library files.** 46 are not library files: 3 are impure or
   ADR-listed elsewhere (`Facts`, `DeploymentStatus`, `JSONBoundary`), 43 are used by a single plane (plus Reads/web/composition), where
   ADR-025 section 4 already gives the answer (the owning plane, with the type under `Contracts.*`
   where another layer reads it). This departs from DEC-ORCH-1's premise ("96 are used by both
   management and data"); the compiled graph says otherwise (section 3). Fallback if the
   orchestrator wants DEC-ORCH-1 literally: section 4.6 names the package for each of the 46.

3. **Four helpers move into `cadence_boundary` from outside the 96** (`Cadence.Ids`,
   `Platform.ContractNormalization`, `Platform.Fingerprint`, `Platform.SecretMetadata`), because 23 of
   the 25 baseline edges point at them and they are pure.

4. **L2 becomes four nodes**: L2a (wiring, all four package skeletons, `cadence_boundary`, the
   MAP re-homes), then L2b, L2c, L2d in parallel (section 10).

## 2. Method and evidence

- Reference graph: `Mix.Compilers.Elixir.read_manifest/1` on `apps/cadence/_build/test` (the data
  `CompiledGraph.load_with_modules!` reads), runtime + export + compile references per source
  file. For each of the 96 files: references to modules outside the 96, and the layers of every
  file that references it (layer = MAP `target_layer`, `web` for `cadence_web`).
- Compile probe: the 96 files copied into a scratch Mix project with `cadence_catalog`, `ccsds`,
  `jason`, `nimble_parsec`, `decimal`, `compile` only. It produced exactly these undefined
  modules and no others: `Cadence.Ids`, `Platform.ContractNormalization`, `Platform.Fingerprint`,
  `Platform.RedactedJson`, `Platform.SecretMetadata`, `Platform.EventBus`, `Jobs.Job` (struct),
  `SemanticRuntime.PlanIndex`. That agrees with the manifest scan and shows no hidden typespec or
  struct references.
- Purity scan of the 96 files for `Repo`, `Ecto`, `use Ecto.Schema`, `GenServer`/`Process`/`Task`/
  `Agent`/`Registry`, `:ets`, `:persistent_term`, `Application.*`, `PubSub`/`EventBus`, `Logger`,
  `:telemetry`, `System`/`File`/`IO`. No Ecto schema, no process, no ETS, no Logger. The
  heuristic that selected the 96 missed three impure files (`Facts`, `AdapterRegistry`,
  `RegisteredRegistry`, section 5).
- Allowed in a library, stated once: `DateTime.utc_now/0` and `System.unique_integer/1` (clock and
  counter reads), `:crypto`, `:inet` parsing, `:code.get_object_code/1` and `Code.ensure_loaded?/1`
  (VM introspection, used by `RegisteredRegistry` and `AdapterDefinition`), and one
  `:persistent_term` boot nonce in `Ids` (precedent: `Cadence.Catalog.Ids` in `cadence_catalog`
  already does it). Forbidden: Repo/Ecto schemas, spawning or messaging processes, ETS, any other
  `:persistent_term`, `Application` env reads (get/fetch/compile_env), PubSub/EventBus, Logger.

## 3. Which files are library files

Rule (the layer table in ADR-025 section 2 decides it): a file is a **library file** when

1. management **and** data both reference it (they may not depend on each other, and a type
   needed by both cannot live in either), or
2. a library file references it (closure; a library may depend only on libraries), or
3. it is a pure helper that platform and the planes both need (the `cadence_boundary` four).

Otherwise it belongs to the plane that owns it, because control, Reads and web may reference a
plane's public surface and `Contracts.*` (section 4). References from `operational_events`
(platform, 2 each on four event types) are not counted: EV removes them.

Result: 24 seeds + 25 by closure = 49, plus `GroundNetworks.Validation` (a field-decoding toolkit
that management and control both call, see 4.4) = **50 library files**; 46 re-homed.

## 4. Per-file table (96 files)

Columns: lines/kind, layers that reference it today (`lib` = another of the 96), references out of
the 96 into `apps/` (module names without `Cadence.`).

### 4.1 `cadence_semantics` (18 files)

| File (module) | Lines | Referenced by | Out-refs | New name / note |
|---|---|---|---|---|
| `SemanticRuntime` | 486 | data, mgmt | `Platform.ContentBasis` (package), `PlanIndex` (baseline) | `Cadence.Semantics`. Fix: PlanSource protocol (section 5.1) |
| `SemanticRuntime.AlgorithmPlan` | 91 | data, lib | none (catalog `MissionModel.Expression`) | `Cadence.Semantics.AlgorithmPlan` |
| `SemanticRuntime.ExpressionEvaluator` | 157 | lib | none | `Cadence.Semantics.ExpressionEvaluator` |
| `SemanticRuntime.IdBasis` | 81 | lib | none (`Decimal`, `ContentBasis`) | `Cadence.Semantics.IdBasis`; needs `:decimal` |
| `SemanticRuntime.MonitoringEvaluator` | 294 | data, lib | none (catalog `MissionModel.Canonical`) | `Cadence.Semantics.MonitoringEvaluator` |
| `SemanticRuntime.MonitoringPlan` | 136 | data, reads, lib | none | `Cadence.Semantics.MonitoringPlan` |
| `SemanticRuntime.MonitoringResult` | 15 | lib | none | `Cadence.Semantics.MonitoringResult` |
| `SemanticRuntime.PlanDecoder` | 98 | control, data, mgmt, reads, lib | none; default arg `RegisteredRegistry.configured()` reads app env | `Cadence.Semantics.PlanDecoder`. Fix 5.2 |
| `SemanticRuntime.RegisteredImplementation` | 24 | lib | none (behaviour) | `Cadence.Semantics.RegisteredImplementation` |
| `SemanticRuntime.RegisteredRegistry` | 111 | data, lib | `Application.get_env(:cadence, :semantic_algorithm_implementations)` in `configured/0` | `Cadence.Semantics.RegisteredRegistry`. Fix 5.2. `:code.get_object_code` allowed |
| `SemanticRuntime.Result` | 6 | data, mgmt, lib | none | `Cadence.Semantics.Result` |
| `SemanticRuntime.Scope` | 51 | data, lib | none | `Cadence.Semantics.Scope` |
| `SemanticRuntime.State` | 27 | data, mgmt, lib | none | `Cadence.Semantics.State` |
| `SemanticRuntime.Update` | 36 | data, mgmt, lib | none | `Cadence.Semantics.Update` |
| `DerivedTelemetry.Definition` | 78 | data, mgmt | `Ids` (baseline) | `Cadence.Semantics.Derived.Definition` |
| `DerivedTelemetry.ExpressionEvaluator` | 163 | data, lib | none | `Cadence.Semantics.Derived.ExpressionEvaluator` |
| `DerivedTelemetry.ExpressionParser` | 364 | mgmt, lib | none (`NimbleParsec`) | `Cadence.Semantics.Derived.ExpressionParser`; needs `:nimble_parsec` |
| `Runtime.MissionModelPlanDecoder` | 373 | control, data, mgmt, reads | none (catalog `Command.Compiler.*`, `Telemetry.*`) | `Cadence.Semantics.MissionModelPlanDecoder`; its only app edge is via `PlanDecoder` |

### 4.2 `cadence_capabilities` (19 files)

| File | Lines | Referenced by | Out-refs | New name / note |
|---|---|---|---|---|
| `ApplicationDispatch.BindingRule` | 151 | data, mgmt, platform, web | `Ids` | `Cadence.Capability.Dispatch.BindingRule` |
| `ApplicationDispatch.BindingSet` | 217 | control, data, mgmt, platform, reads, web | `Ids` | `...Dispatch.BindingSet` |
| `ApplicationDispatch.BindingSetMembership` | 44 | data, mgmt | none | `...Dispatch.BindingSetMembership` |
| `ApplicationDispatch.CapabilityConfig` | 83 | mgmt, lib | none | `...Dispatch.CapabilityConfig` |
| `ApplicationDispatch.CapabilityInstance` | 162 | data, mgmt, reads, platform | `Ids` | `...Dispatch.CapabilityInstance` |
| `ApplicationDispatch.Selector` | 45 | mgmt, lib | none | `...Dispatch.Selector` |
| `ApplicationDispatch.SelectorMatch` | 30 | lib | none | `...Dispatch.SelectorMatch` |
| `ApplicationDispatch.SelectorScope` | 41 | lib | none | `...Dispatch.SelectorScope` |
| `Capabilities.DefinitionRegistry` | 137 | data, mgmt, composition | none | `Cadence.Capability.DefinitionRegistry` |
| `Capabilities.Descriptor` | 133 | control, data, mgmt, composition | none | `Cadence.Capability.Descriptor` |
| `Capabilities.ValidationContext` | 27 | data, mgmt | none | `Cadence.Capability.ValidationContext` |
| `Capabilities.Definitions.CFDPReceive` | 117 | data | none | `Cadence.Capability.Definitions.CFDPReceive` |
| `Capabilities.Definitions.DefinitionBoundTelemetry` | 83 | data | none (catalog `Telemetry.PacketDefinition`) | `...Definitions.DefinitionBoundTelemetry` |
| `Capabilities.Definitions.HeartbeatMonitor` | 46 | data | none | `...Definitions.HeartbeatMonitor` |
| `Capabilities.Definitions.PacketCounter` | 59 | data | none | `...Definitions.PacketCounter` |
| `Capabilities.Definitions.UplinkGateway` | 31 | data | none | `...Definitions.UplinkGateway` |
| `Capabilities.TransportExtensions.UplinkGateway.Configuration` | 271 | data | none | `Cadence.Capability.TransportExtensions.UplinkGateway.Configuration` |
| `Applications.PacketInputDefinition` | 115 | mgmt, lib | none | `Cadence.Capability.PacketInputDefinition` (closure of `Descriptor` and `DefinitionBoundTelemetry`) |
| `Catalog.TelemetryBinding` | 46 | data, mgmt | `Ids.managed_source_endpoint_id/1` (baseline) | `Cadence.Capability.Dispatch.TelemetryBinding`; the persisted id format is unchanged |

The working proposal put capability definitions into `cadence_semantics`. They are not semantic
evaluation: they are the managed-application contract and reference no semantic module, and no
semantic module references them. Keeping them apart keeps each package's reason to change single.

### 4.3 `cadence_flight_types` (13 files)

| File | Lines | Referenced by | Out-refs | New name / note |
|---|---|---|---|---|
| `DataSources.AdapterDefinition` | 62 | composition, lib | none; `Code.ensure_loaded?` allowed | `Cadence.Flight.DataSources.AdapterDefinition` |
| `DataSources.AdapterRegistry` | 184 | composition, control, data, mgmt, reads | `Application.compile_env(:cadence, :data_source_adapters)` | `...DataSources.AdapterRegistry`. Fix 5.3 |
| `DataSources.DataBinding` | 50 | composition, data, mgmt, reads | none | `...DataSources.DataBinding` |
| `DataSources.DataBindingEvent` | 148 | mgmt, reads, platform (EV) | `Ids` | `...DataSources.DataBindingEvent` (closure: `DataBindingInterval` uses it) |
| `DataSources.DataBindingInterval` | 175 | data, mgmt, reads | none | `...DataSources.DataBindingInterval` |
| `DataSources.DataSource` | 280 | composition, control, data, mgmt, reads | `Platform.SecretMetadata` | `...DataSources.DataSource` |
| `DataSources.ResolvedSourceCredential` | 108 | control, data, mgmt | none | `...DataSources.ResolvedSourceCredential` |
| `DataSources.SourceCredentialMaterial` | 115 | composition, control, data, mgmt | none | `...DataSources.SourceCredentialMaterial` |
| `DataSources.SourceCredentialReference` | 115 | mgmt, reads, lib | none | `...DataSources.SourceCredentialReference` (closure) |
| `Ingress.RawEvidence` | 117 | control, data (42), mgmt, web | `Ids`; `DateTime.utc_now/0` default | `Cadence.Flight.Ingress.RawEvidence` |
| `Comms.ListenEndpoint` | 36 | data, mgmt | none (`:inet`) | `Cadence.Flight.Comms.ListenEndpoint` |
| `Comms.PeerAddresses` | 143 | data, mgmt | none (`:inet`) | `Cadence.Flight.Comms.PeerAddresses` |
| `GroundNetworks.Validation` | 98 | control, mgmt (`ProviderAuditEntry`), lib | `Platform.RedactedJson` via `defdelegate sanitize/1` | `Cadence.Flight.GroundNetworks.Validation`. Fix 5.4: delete the delegate |

### 4.4 Helpers that join `cadence_boundary` (not among the 96)

| Module today | Lines | New name | Why |
|---|---|---|---|
| `Cadence.Ids` | 64 | `Cadence.Boundary.Ids` | 16 of the 25 baseline edges; 191 files reference it; pure but for the boot nonce |
| `Platform.ContractNormalization` | 74 | `Cadence.Boundary.ContractNormalization` | `SourceCapabilities`, `SourceWatermark` (baseline); 18 files |
| `Platform.Fingerprint` | 55 | `Cadence.Boundary.Fingerprint` | `SourceHealthEvent`, `SourceWatermarkEvent` (baseline); 7 files |
| `Platform.SecretMetadata` | 35 | `Cadence.Boundary.SecretMetadata` | `DataSource` (baseline); 10 files |
| `Cadence.Platform.ContentBasis` (in `cadence_catalog`) | - | `Cadence.Boundary.ContentBasis` (optional, section 8) | a `Cadence.Platform.*` module inside a package breaks the naming rule |
| `Cadence.Catalog.Ids` (in `cadence_catalog`) | - | deleted, callers use `Boundary.Ids` | duplicate of `Ids` (3 call sites) |

`Platform.RedactedJson` stays in Platform (it needs `Persistence.JsonDocument`, 239 references);
the library edge to it is removed instead (5.4).

### 4.5 Not library files (46): owner, reason, owning node

"Referenced by" is again today's layers. Each re-home edits the MAP row (`target_layer`, `node`) in
L2a. None is pure-wrong for a library; they simply have one owner.

| File | Referenced by | Owner (node) | Reason |
|---|---|---|---|
| `JSONBoundary` | control, mgmt | platform (PF1) | ADR-025 lists the JSON boundary under Platform; no data use; Jason is a platform dependency |
| `DataSources.Facts` | mgmt, reads | management (C7) | Impure: publishes and subscribes through `Platform.EventBus`. Publisher is management's store; Reads subscribes |
| `DataSources.DeploymentStatus` | control | control (C7) | `from_job/1` matches `%Cadence.Jobs.Job{}` (platform schema); control-only |
| `GroundNetworks.ProviderError` | control | control (C4) | control-only |
| `GroundNetworks.DeliveryPolicy` | control, mgmt | management (C4) | policy authored in management; control reads it |
| `DataSources.DataSourceEvent` | mgmt, reads | management (C7) | event of a management write |
| `DataSources.SourceCredentialEvent` | mgmt | management (C7) | same |
| `DataSources.ProbePolicy` | mgmt | management (C7) | same |
| `DataSources.SourceProbe` | control, mgmt | management (C7) | control calls a management type: allowed |
| `DataSources.SourceCapabilities` | control, data, reads | data (C7) | derived at runtime by data; uses `AdapterRegistry` (library) |
| `DataSources.SourceHealthEvent` | control, data, reads, platform(EV) | data (C7) | produced by data's probes |
| `DataSources.SourceHealthStatus` | data, reads | data (C7) | |
| `DataSources.SourceWatermark` / `SourceWatermarkEvent` / `SourceWatermarkStatus` | data, reads (+platform EV) | data (C7) | DAG text for C7 says "health and watermarks -> Reads"; data references them 16+ times and may not depend on Reads, so they cannot live there |
| `Replay.Scope` | control, data | data (D2) | a replay spec; ADR section 6 puts spec types in `Data.*.Contracts` |
| `CFDP.TransactionEvent` | data | data (D2) | data-only |
| `SemanticRuntime.AlarmLevel` | data, reads | data (D1) | Reads reads data through its surface |
| `SemanticRuntime.ThresholdLimits` | data | data (D1) | data-only (`Limits`, dashboards limits) |
| `Applications.ApplicationDefinition`, `ApplicationInstallation`, `ConsoleContext`, `MissionBindingContribution`, `PacketBinding`, `PacketBindingConfiguration`, `PacketBindingResource`, `ResourceClaimDefinition`, `ResourceContract`, `SettingsProvider`, `SettingsSectionDefinition` (11) | management (+reads, web, composition) | management (M2) | ADR-025: application definitions and installations are management. Reads and web use the types that cross (`ConsoleContext`, `ApplicationDefinition`, `ApplicationInstallation`) through `Management.Applications.Contracts.*` (M2 and R1 do this) |
| `Applications.Status` | reads | reads (R1) | only `Reads.Applications*` use it |
| `Catalog.SpacecraftConfigurationInput` | control, mgmt, reads (+lib) | management (M2) | spacecraft configuration input |
| `Catalog.SpacecraftModelBindings` | mgmt | management (M1) | `Catalog.FleetSnapshot` only |
| `Commanding.AuthoringIdentity` | control, mgmt, reads | management (C1) | command authoring evidence digest; 11 lines |
| `Extensions.*` (12: `ApplicationContribution`, `CapabilityContribution`, `CatalogImporterContribution`, `ExtensionPackage`, `PackageDependency`, `ProviderConnectorContribution`, `SourceAdapterContribution`, `TransportKindContribution`, `WidgetTypeContribution`, `Presentation.ConfigurationDefinition`, `Presentation.FieldDefinition`, `Presentation.SectionDefinition`) | mgmt, composition; `Presentation.*` also control | management (M2) | extension manifests loaded by `ExtensionCatalog` and `Extensions.Registry`; ADR-016: first-party packages. No data use. Control uses `Presentation.*` through a `Contracts` type |

Count: `JSONBoundary` 1, DataSources 12 (`Facts`, `DeploymentStatus`, `DataSourceEvent`,
`SourceCredentialEvent`, `ProbePolicy`, `SourceProbe`, `SourceCapabilities`, `SourceHealthEvent`,
`SourceHealthStatus`, `SourceWatermark`, `SourceWatermarkEvent`, `SourceWatermarkStatus`), GroundNetworks 2,
`Replay.Scope` 1, `CFDP.TransactionEvent` 1, semantic 2, `Applications` 12, `Catalog` 2,
`AuthoringIdentity` 1, `Extensions` 12 = **46**.

### 4.6 Fallback: if DEC-ORCH-1 is taken literally

Same packages, no re-homing: `Applications.*` and `Extensions.*` -> `cadence_capabilities`
(`Cadence.Capability.Applications.*`, `Cadence.Capability.Extensions.*`); data-source, watermark,
health, `Replay.Scope`, `AuthoringIdentity`, `SpacecraftConfigurationInput`, `DeliveryPolicy`,
`ProviderError` -> `cadence_flight_types`; `AlarmLevel`, `ThresholdLimits` -> `cadence_semantics`;
`CFDP.TransactionEvent` -> `cadence_capabilities`. `Facts` and `DeploymentStatus` are impure and
cannot be library files under either choice; `JSONBoundary` is Platform under either. The cost of
the fallback: management-owned authority types sit in packages that data also compiles, and L2 grows
by about 44 files. The benefit: Reads and web need no new `Contracts.*` modules for them.

## 5. References into `apps/` and their fixes

Library files may depend on nothing in `apps/`. The 25 baseline edges and the three impure files
come to these fixes:

### 5.1 `SemanticRuntime` -> `PlanIndex` (library -> data)

`PlanIndex` has two forms: a map form (`from_plan/1`, `wrap/1`, lookups on maps) and an ETS form
(`from_cache/3`, `lookup/2` reads the node's `MonitoringPlanCache` table; `entries/3` fills it).
Fix: the library owns `Cadence.Semantics.PlanSource`, a protocol with `monitoring_for/3`,
`algorithms_for_input/2`, `algorithms_with_id/2`, `empty?/1`, and `Cadence.Semantics.PlanIndex` (the
map form) which implements it. `Semantics.process/3` and friends accept a plan map (wrapped by
`PlanIndex.wrap/1`) or any struct implementing the protocol. Data (D1) owns the ETS form as
`Cadence.Data.Semantics.CachedPlan` (`defimpl PlanSource`) and `entries/3` (which calls the public
`MonitoringPlan.resolve/2`). The row `SemanticRuntime.PlanIndex` is D1's today and stays D1's;
L2b makes the split and leaves the ETS half in place under a name D1 will move. Protocol dispatch
is consolidated in releases and the call count per update is unchanged.
Tests: `monitoring_plan_cache_test` (uses `PlanIndex.from_cache`) stays in apps and changes
module names only.

### 5.2 `RegisteredRegistry.configured/0` reads `:semantic_algorithm_implementations`

Delete `configured/0`. `RegisteredRegistry.bind/2`, `PlanDecoder.decode/2`, `validate/2` and
`registered_execution_basis/2` take the registry as a required argument. Callers (data 4, control 1,
mgmt 1, reads 1 plus tests) obtain it from `Cadence.ExtensionCatalog.registered_algorithms/0`
(composition may be referenced from every layer; the config key stays). Needs an orchestrator
decision (question 4): the alternative is a `Cadence.Platform` accessor returning the opaque map.
`mission_runtime_reconciler_test` sets the app env and keeps working.

### 5.3 `AdapterRegistry`: `Application.compile_env(:cadence, :data_source_adapters)`

`policy/1`, `fetch_definition/3`, `logical_sources/1`, `resolve/3`, `materialize/2` are pure over a
policy value. Only `default_policy/0` and the policy-less arities read config. Delete those;
`Cadence.ExtensionCatalog.adapter_policy/0` builds the policy from the config
(`apps/cadence/config/config.exs:167`) and the five callers that wrote
`Keyword.get_lazy(opts, :data_source_adapter_policy, &AdapterRegistry.default_policy/0)`
(`dashboards/widget_def.ex`, `dashboards/frame.ex`, `dashboards/source_registry/adapter_selection.ex`,
`control/data_sources/source_operations.ex`, `data_sources/source_capabilities.ex`) use it. Tests
calling `AdapterRegistry.list_definitions()` / `fetch_definition/1,2` / `default_policy/0`
(`extensions/registry_test`, `dashboards/extension_definition_test`,
`dashboards/planned_source_request_test`) pass `ExtensionCatalog.adapter_policy()`.

### 5.4 `GroundNetworks.Validation.sanitize/1` -> `RedactedJson`

A `defdelegate` (ADR-025 and the guide: delete, do not port). Callers (control 18 files) call
`Platform.RedactedJson.sanitize/1` directly. The other `Validation` functions are pure map decoders.

### 5.5 Ids, normalisation, fingerprint, secret metadata

Moved into `cadence_boundary` (4.4). 16 `Ids` baseline entries (constructors defaulting an id with
`Ids.new/1`, `valid_identifier?/1` in `SpacecraftConfigurationInput`, `managed_source_endpoint_id/1`
in `TelemetryBinding`), 2 `ContractNormalization`, 2 `Fingerprint`, 1 `SecretMetadata`. After
the move the targets are library modules, so the edges are allowed and the entries are pruned.
The alternative, passing ids into 16 constructors, was rejected: it changes every `new/1` caller
(191 files reference `Ids`).

### 5.6 Files re-homed because of an edge

`DeploymentStatus` -> `Jobs.Job` (control may reference platform) and `Facts` ->
`Platform.EventBus` (management may) disappear as library edges by re-homing.

### 5.7 Hidden hazards found

- `SemanticRuntime.Terms` (D1) preloads modules with
  `:application.get_key(:cadence, :modules)` filtered on the prefix `Elixir.Cadence.SemanticRuntime.`.
  After the move the semantic modules are in application `:cadence_semantics` under
  `Elixir.Cadence.Semantics.`; the filter finds nothing and snapshot recovery in an interactively
  loaded VM breaks (its test builds the atoms by hand). L2b changes it to read `:cadence_semantics`
  and the new prefix. The same prefix string appears in `dev/reflect_orbital/live_contacts.exs` and
  `dev/chaos/scripts/semantic_sequence_audit.exs`.
- Persisted snapshots carry `%Cadence.SemanticRuntime.State{}` and friends by module name; the
  rename breaks old rows. ADR-025 stage 1 already requires `dev/stack reset`; nothing to migrate.
- `apps/cadence/lib/cadence/architecture/legacy_context.ex` and `legacy_row_ledger.ex` list the
  files by path. L2 removes entries for moved paths.

## 6. Module naming rule and the checker

Rule: a library module's name is `Cadence.<Domain>...` (or the package's own product name, like
`CCSDS`, `XTCE`, `Sgp4`) and **never starts with a layer segment** (`Cadence.Management`, `Control`,
`Data`, `Platform`, `Reads`). Packages keep `Cadence.Catalog.*` and `Cadence.Telemetry.*` as they
are. New roots are disjoint from every application namespace (`Cadence.Semantics`,
`Cadence.Capability`, `Cadence.Flight`, `Cadence.Boundary`), so a later prefix rule such as
`Cadence.Capabilities.* -> Cadence.Data.Capabilities.*` cannot catch a library module. (Keeping the
old names would have been zero rewrites but exposes every later prefix manifest to that hazard.)
Existing violation: `Cadence.Platform.ContentBasis` lives in `cadence_catalog`; renamed in L2a
(section 8). Existing hazard, out of scope: `Cadence.Catalog.*` and `Cadence.Telemetry.*` exist both
in `cadence_catalog` and in `apps/cadence`; M1 and D1 manifests must use exact rules for those.

The checker needs nothing from `layer.ex`. It classifies by prefix and `CompiledGraph.@projects`
holds only `apps/cadence` and `apps/cadence_web`, so package modules are never graph members and
edges into them are never findings (P1 design 2.1, rule 3). After L2 the 96 MAP rows are stale
(ignored). L2a:
- edits the MAP `target_layer` and `node` of the 46 re-homed rows (4.5) and the baseline;
- adds `Cadence.Architecture.LibraryPurity`, called by `mix cadence.architecture.check`, which scans
  `packages/*/lib/**/*.ex` for the forbidden constructs in section 2 and for module names starting with a
  layer segment, with no baseline. This is the only way a package's purity is enforced, because
  nothing in Mix stops a package calling `Application.get_env`.

## 7. Tests

Only tests with no application dependency move (checked by parsing aliases of every test file that
mentions one of the 96 modules: 187 files, 16 have no app-module reference). The rest use
`DataCase`/`RuntimeCase`/`ConfigCase` or app modules and stay, unchanged but for module names; they
keep running in `apps/cadence` and cover the library through it.

| To package | Test files | Support |
|---|---|---|
| `cadence_semantics` | `semantic_runtime_test`, `semantic_runtime/{empty_start,algorithm_vocabulary,input_order,monitoring_rule_digest}_test`, `runtime/mission_model_plan_decoder_test`, `catalog/xtce_alarm_ranges_test` (uses catalog and semantics, both in the dependency set) | `support/positional_semantic_algorithm.ex` (only `input_order_test` uses it) |
| `cadence_capabilities` | `applications/packet_input_definition_test`, `capabilities/transport_extensions/uplink_gateway/configuration_test` | none |
| `cadence_boundary` | `ids_test` (its subject moves), plus `platform/stored_hash_guard_test` only if it has no app reference (check in L2a) | none |
| `cadence_flight_types` | none: every data-source type is tested through DataCase tests | |
| stay in apps | `semantic_runtime_registered_test` (its fixture `Test.RegisteredSemanticAlgorithm` is also used by `control/mission_runtime_reconciler_test`; a module cannot be defined in two test trees that compile together), `definition_registry_test` (needs `Capabilities.Registry`, data), `alarm_level_test`, `threshold_limits_test`, `console_context_test`, `delivery_policy_test`, `json_boundary_test` (they follow their re-homed modules) | |

- A moved test asserts exactly what it asserted before; `Cadence.UnitCase` (5 lines,
  `@moduletag :unit`) is copied to each package's `test/support/unit_case.ex`.
- Every package follows `ccsds`/`sgp4`: `elixirc_paths(:test) -> ["lib", "test/support"]`,
  `test/test_helper.exs` = `ExUnit.start()`. Dependents list the package without `env: Mix.env()`
  so a package's `test/support` is not compiled into the application's test build.
  `cadence_catalog` is the only package with `env: Mix.env()`; the new ones follow `ccsds`.
- No Repo, no sandbox: a package test that needs one is a test that stays in apps.
- `cadence_catalog`'s `platform/content_basis_test.exs` moves to `cadence_boundary` with `ContentBasis`
  if section 8 is accepted; the `content_basis_canary.exs` helper stays at the repo root.
- `cadence_flight_types` has no tests of its own at the start. It is checked by compile and by the
  application suites. Writing new tests is not part of L2 (a moved test asserts what it did).

## 8. Package contents summary and optional catalog tidy

| Package | Files | Hex deps | Path deps |
|---|---|---|---|
| `cadence_boundary` | 4 helpers (+ `ContentBasis`) | none (`:crypto`) | none |
| `cadence_semantics` | 18 | `nimble_parsec ~> 1.4`, `decimal` (lock has 3.2.0; use the range the app resolves) | `cadence_catalog`, `cadence_boundary` |
| `cadence_capabilities` | 19 | none | `cadence_catalog`, `cadence_boundary` |
| `cadence_flight_types` | 13 | none | `cadence_boundary` |

Optional in L2a (orchestrator question 3): rename `Cadence.Platform.ContentBasis` ->
`Cadence.Boundary.ContentBasis` (8 source files, one test) and delete `Cadence.Catalog.Ids` (3 call sites),
so `cadence_catalog` depends on `cadence_boundary`. Without it the two duplicates stay and the
`Cadence.Platform.*` name stays in a package; `LibraryPurity`'s layer-prefix check would need an
exception, so I recommend doing it.

## 9. Wiring and the move manifests

The move tool (`planes/scripts/MOVES.md`) renames within a project: lib files go to
`<project>/lib/<underscore(new name)>.ex`, tests likewise. It cannot move a file between projects. So
each L2 node runs the manifest (rename in place, with alias/credo follow-ups), commits it, then
runs a `git mv` script (`planes/scripts/L2/to_packages.sh`, committed) that moves the renamed files
and their moved tests into the package, and commits that separately.

Manifest rules are exact (`old -> new`). Prefix rules would also catch the D1-owned neighbours
(`SemanticRuntime.PlanIndex`, `Terms`, ...). Where PF1 has already renamed a helper, use its
current name on the left (`Cadence.Platform.Ids -> Cadence.Boundary.Ids`); the tool rejects a rule
whose old name does not exist, so the manifest is written against `git grep` at L2a time.

Per project, what changes:

| Place | Change |
|---|---|
| each package `mix.exs` | `workspace: [tags: [{:layer, :foundation}], affected_by: ["../../mix.exs", "../../.workspace.exs"]]`; `.formatter.exs` and `.gitignore` as `cadence_catalog`; a committed `mix.lock` (CI audits every project lock) |
| `.workspace.exs` | no change: `foundation` may depend only on `foundation`, which holds for every edge above |
| `apps/cadence/mix.exs` | deps on all four; `nimble_parsec` stays only if `apps/cadence` still uses it (it does not after the parser leaves: drop it) |
| `apps/cadence_web/mix.exs` | deps on `cadence_boundary` (`Ids`), `cadence_capabilities` (`BindingSet`), `cadence_flight_types` (`RawEvidence`, data-source types) |
| `apps/cadence_simulator/mix.exs` | deps on `cadence_boundary` (`Ids.new`), `cadence_capabilities` (`ApplicationDispatch`) |
| `cadence_catalog/mix.exs` | `cadence_boundary` (if section 8) |
| root `mix.exs` | `@child_apps` gains the four (it drives `format.all`) |
| `.github/workflows/ci.yml` | `test-packages` job: four steps after `cadence_catalog`, same shape; `workspace.check`, compile and hex-audit steps enumerate through `workspace.run` and need nothing |
| `.dockerignore` | allow-list entries for each package (`mix.exs`, `mix.lock`, `lib/**`) as for `ccsds` |
| `dev/ingress-benchmark/Dockerfile` | explicit `COPY` of each package's `mix.exs`, `mix.lock`, `lib` |
| `dev/chaos/Dockerfile` | `COPY packages` already copies all |
| `planes/gate` | already loops `packages/*` (compile of test files). Note: it does not run package suites; L2 nodes run `mix test` in each package they touch |
| `.credo.exs` | already includes `packages/*/lib`, `packages/*/test` |
| `mise`, `hk.pkl` | no per-package lists |
| `apps/cadence/lib/cadence/architecture/legacy_*.ex`, `planes/MAP.tsv` | remove stale paths; MAP via the tool, re-homes by hand |

## 10. L2 split

| Node | Content | Size | After |
|---|---|---|---|
| **L2a** | (1) MAP and baseline: re-home the 46 rows (4.5), prune the entries that become allowed (`DeploymentStatus`, `Facts`). (2) Skeletons and wiring for all four packages, so later nodes only add files (mix.exs, locks, CI, dockerignore, benchmark Dockerfile, root `@child_apps`, app deps). (3) `cadence_boundary`: move `Ids`, `ContractNormalization`, `Fingerprint`, `SecretMetadata` (+ `ContentBasis`, delete `Catalog.Ids`), their tests. (4) `LibraryPurity` check. | M (the `Ids` rename touches 191 files, mechanical) | L1 approval, PF1 |
| **L2b** | `cadence_semantics`: 18 files, `PlanSource` protocol split (5.1), registry argument (5.2), `Terms` prefix fix (5.7), 7 test files + 1 support file | M | L2a |
| **L2c** | `cadence_capabilities`: 19 files, 2 test files | S | L2a |
| **L2d** | `cadence_flight_types`: 13 files, `AdapterRegistry` policy (5.3), `Validation.sanitize` delegate (5.4) | M | L2a |

L2b, L2c and L2d are independent (no package references another except through `cadence_catalog`
and `cadence_boundary`), so they run in parallel within the three-node cap. The skeletons in L2a
avoid conflicts in `mix.exs`, `ci.yml` and `.dockerignore`.

### The 25 baseline entries (`awk -F'\t' '$1=="L2"' planes/wrong_way_baseline.tsv`)

| Entries | Node | Fix |
|---|---|---|
| 16 x `-> Cadence.Ids` (`BindingRule`, `BindingSet`, `CapabilityInstance`, `ApplicationInstallation`, `PacketBinding`, `PacketBindingConfiguration`, `PacketBindingResource`, `SpacecraftConfigurationInput`, `TelemetryBinding`, `DataBindingEvent`, `DataSourceEvent`, `SourceCredentialEvent`, `SourceHealthEvent`, `SourceWatermarkEvent`, `DerivedTelemetry.Definition`, `RawEvidence`) | L2a | `Ids` moves to `cadence_boundary`; target leaves the graph; `--prune-baseline` |
| `DataSource -> SecretMetadata` | L2a | `SecretMetadata` moves |
| `SourceCapabilities -> ContractNormalization`, `SourceWatermark -> ContractNormalization` | L2a | `ContractNormalization` moves; both files then data-owned |
| `SourceHealthEvent -> Fingerprint`, `SourceWatermarkEvent -> Fingerprint` | L2a | `Fingerprint` moves |
| `DeploymentStatus -> Jobs.Job` | L2a | re-homed to control (control -> platform is allowed) |
| `Facts -> Platform.EventBus` | L2a | re-homed to management |
| `GroundNetworks.Validation -> Platform.RedactedJson` | L2d | delete the `sanitize/1` delegate, 18 callers use `RedactedJson` |
| `SemanticRuntime -> SemanticRuntime.PlanIndex` | L2b | `PlanSource` protocol (5.1) |

Total 16 + 1 + 2 + 2 + 2 + 1 + 1 = 25.

## 11. Risks

- **Reads and web need `Contracts.*` for 4 management types** (`ConsoleContext`, `ApplicationDefinition`,
  `ApplicationInstallation`, `Applications.Status` is Reads-owned) and 4 data types (`AlarmLevel`,
  `SourceHealthStatus`, `SourceWatermark*`). M2, R1, D1, C7 own them. This is the cost of the
  plane re-homes and is smaller than 46 authority types in shared packages, but it is design work
  those nodes did not plan for.
- **The `PlanSource` protocol is on the per-update hot path.** Consolidated protocol dispatch is
  a function-table lookup; D1 owns the ETS form and should benchmark `monitoring_for/3` once.
- **Cross-project moves are manual.** The tool does not do them; the `to_packages.sh` step must be
  replayable (it is a list of `git mv` pairs derived from the manifest).
- **A package depending on `nimble_parsec` and `decimal`** adds them to the package locks; the
  hex-audit CI step covers each lock.
- **`Application.compile_env` in a package** would validate against `:cadence` at boot; removing
  it (5.3) avoids that.
- **Naming**: `Cadence.Capability.*` (singular) next to the application's `Cadence.Capabilities.*`
  (data, M2) is easy to confuse until D1/M2 move the latter; the rename of `Capabilities.*` in the
  application to `Data.Capabilities.*` ends it.
- **PF1 order**: if PF1 renames `Cadence.Ids` -> `Cadence.Platform.Ids` first (191 files), L2a
  renames it again. See question 2.

## 12. Decisions to log if approved

- DEC-L1-1: the 96 split into 50 library files and 46 re-homed rows (4.5); DEC-ORCH-1 applies to the 50.
- DEC-L1-2: four packages and namespaces (section 1, 6).
- DEC-L1-3: `Ids`, `ContractNormalization`, `Fingerprint`, `SecretMetadata` are library modules and leave PF1's scope.
- DEC-L1-4: library purity rule (section 2) and the `LibraryPurity` check.
- DEC-L1-5: `JSONBoundary` is Platform (PF1), `Facts` is management, `DeploymentStatus` is control.

## 13. Questions for the orchestrator

1. **Split vs DEC-ORCH-1.** Approve 50 library / 46 re-homed (recommended), or the all-library
   fallback (4.6)?
2. **PF1 and `Ids`.** Remove `Cadence.Ids` (and any of the three `Platform.*` helpers still
   unmoved) from PF1's manifest so L2a moves it once. If PF1 has merged, L2a moves `Platform.Ids`.
3. **Catalog tidy in L2a**: rename `Platform.ContentBasis` and delete `Catalog.Ids` (recommended)?
4. **Where config reads live**: `ExtensionCatalog.adapter_policy/0` and
   `ExtensionCatalog.registered_algorithms/0` (composition), or a Platform accessor?
5. **C7's text** says health and watermarks go to Reads; I put them in data. Confirm.
6. **`persistent_term` boot nonce** in `Boundary.Ids`: accepted as the one exception (precedent
   `Catalog.Ids`), or rework ids to random-per-call?
7. **Package names**: `cadence_boundary` (not `contract`, to avoid clashing with `Contracts.*`) and
   `cadence_flight_types` (kept from the proposal). Any objection?
