# Research: Reads, dashboards and attention under product areas

Investigation of 2026-12-15 at develop 640fb087c (read-only). Feeds S4, S5, E2 and E11, and every
extraction node, because each area takes its own screen queries out of Reads.

## 1. Classification (165 modules, 83.5k lines; a module = top file plus its directory)

| Class | Modules | Lines |
|---|---|---|
| Dashboard engine: `dashboards/` + `operational_state`, `operational_evidence`, `operational_intervals` | 4 | 46,824 |
| Screen queries for one area | 113 | 24,864 |
| Workspace core: `attention`, `action_queue`, `event_log` (with sentences and density), `mission_timeline`, `organization_audit`, counts, cursors, name lookups | 13 | 4,982 |
| Attention sources (`*_attention`) | 19 | 3,519 |
| Event-log sources (`*_events`, `event_contacts`) | 7 | 709 |
| Projections and processes: `mission_events` + `fact_consumers`, `durable_receipt_cache`, `mission_health_sampler`, `point_parameters`, `revision_plans`, supervisor, composition | 9 | 2,649 |

The 113 single-area query modules split as: fleet 37 (7.2k lines), ground network 31 (6.4k),
telemetry 17 (3.8k), commanding 6 (4.1k), contact planning 13 (1.8k), data sources 3 (0.9k),
platform 5 (0.8k), mission runtime 1.

The per-module classification (`mods.json`) was in the session scratchpad and is lost. Re-derive it
from `areas/research/assignment.tsv` and the table owners in `scripts/db/schema_map.tsv`.

**Single statements that span areas are almost absent** (every Ecto `from` and raw SQL in Reads was
mapped to owning features):
- **Truly cross-area:**
  - `ephemeris/pairs.ex:42-113`: ground network tables plus fleet's `mission_source_endpoints`.
  - `event_density.ex`: `platform.operational_events` plus `reads.mission_events`.
- **Multi-feature but inside one area:**
  - `provider_delivery_generations.ex`, `contacts/uplink_passes.ex`, `provider_change_attention.ex`
    (ground network);
  - `spacecraft/configuration_catalogs.ex`, `catalog_diff.ex` (fleet);
  - `command_groups/go_unreleased.ex`, `waiting.ex` (commanding);
  - `platform_directory`.
- **Separate single-table queries merged in Elixir:** `command_request_history/evidence.ex:68,119,151`,
  `console_sample.ex:150,169`.
- The other "cross" screens call plane top modules and merge in Elixir (`FleetStatus`,
  `OperationalState`). `OperationalState` is a pure delegate facade over 8 features
  (`operational_state.ex:9-17`).

## 2. Attention today

One concept with sources from every area, wired by hand in four places across three layers:
1. Each source module in Reads. There is no `@behaviour`; it is a four-function convention
   (`attention.ex:20`).
2. The hard-coded `@sources` list (`attention.ex:51`), with special cases per source
   (ProviderArchive, ProviderChange, the MissionRuntime/ActivationApply suppression).
3. The write side in web: `CadenceWeb.Console.AttentionActions` (`attention_actions.ex:35`) dispatches
   acknowledge, resolve and retry per source string to Control.Contacts, Control.CommandGroups,
   Data.Ingress, Data.Protocol and Platform.Jobs.
4. The console vocabulary in `features/now/attentionVocab.ts` and `attentionWords.ts`.

The 19 sources by area: ground network about 11, commanding 2 (uplink_blocked, expired_group), fleet 2
(activation_apply, withdrawn_approval), telemetry 2–3 (ingress_backpressure, relay_refusal), contact
planning 1, mission runtime 1.

Acknowledgement state lives in each area's own tables. `load` costs a fixed number of queries per
source under a `ReadMemo` (`attention.ex:141`).

`Reads.ActionQueue` (console Now, ranking per ux U11) is the main consumer. It ranks P1/P2/P3 and
groups by cause across `ActionQueue.AlarmItems`, `ContactItems`, `ChangeSetItems`, failed commands,
stale spacecraft, setup gaps, and `AttentionItems` (the attention sources).

## 3. Dashboard plug-in point

- **A registry exists:**
  - logical sources are keyed by atom in `apps/cadence_reads/config/layer.exs:14-66`;
  - `Cadence.Flight.DataSources.AdapterRegistry` (`packages/cadence_flight_types`) resolves them
    through `ExtensionCatalog.adapter_policy/0`;
  - built-in contributions are declared in `management/extensions/registry.ex:185-191`;
  - widget types are a hard-coded, area-neutral list in
    `Management.Dashboards.Contracts.WidgetRegistry` (`widget_registry.ex:74-477`).
- **The problem:** `operational_observables` is one logical source with a hard-coded table of kinds
  (`sources/operational_observables.ex:131-145`). It mixes ground network kinds (contact phase,
  antenna pointing, link RF, connection), telemetry/runtime kinds (transport bitrate, ingress latency,
  runtime activity) and commanding (command queue depth). The per-area plug-in point is an
  **observable-kind registry**, one level below the logical source.

## 4. Recommendation (adopted in ADR-026)

**Each area owns its screen queries.** The console features map onto the areas:

| Area | Console features |
|---|---|
| Fleet | fleet, spacecraft, catalog, profiles, changes, activations, apps, readiness |
| Ground network | contacts, stations, providers, comms, resolutions, review |
| Contact planning | planning, replan, scheduling |
| Commanding | commands |
| Telemetry | telemetry, alarms, protocol |
| Data connections | sources |
| Platform | admin, people, account, audit, settings |
| Workspace | now, dashboards, timeline, investigate, palette, mobile |

- An area may join any of its own features' tables in one statement.
- **Workspace** holds dashboards, the event log, timeline, org audit and search. It composes through
  declared contributions:
  - **Event log and audit:** areas publish facts and Workspace projects them. `FactConsumers.Domain`
    already does this for activations, contacts and limits (`fact_consumers/domain.ex:24-26`); extend
    it, rather than merging 8 audit sources per request (`organization_audit.ex`).
- **Identity joins** (Name + SCID, in 48 non-dashboard Reads files) use Fleet's directory views. The
  same views cover ephemeris pairs.

**`Management.Dashboards`** is not management: it has no approvals and no policy, and depends only on
Platform plus one `Management.Spacecraft` reference. 73 Reads files use its contracts. It moves to
Workspace beside the engine.

One coupling to check: the engine resolves bindings through `Reads.DataSources`
(`source_registry.ex:44`), which links Data connections and Workspace.
