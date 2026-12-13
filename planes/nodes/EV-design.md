# EV design: the operational event store moves into Platform

Status: DESIGN (awaiting orchestrator approval). Written against post-PF1 names, with PF2 merged
before implementation (nothing here depends on `Platform.Auth.Scope`; the store only uses
`Platform.Persistence.*`, `Platform.Repo` and `Platform.Retention`).

## 1. What the store is today

One table, `operational_events`, read and written through ~4,500 lines in 11 files under
`lib/cadence/operational_events/`:

| File | Lines | What it really is |
|---|---|---|
| `operational_events.ex` | 821 | `persist_event(s)`, `fetch_event`, `list_events` (store) **plus ~600 lines of interval projections** (`binding_set_intervals`, `application_binding_intervals`, `catalog_revision_intervals`, `source_binding_intervals`, `source_health_intervals`, `transport_execution_intervals`) |
| `event.ex` | 851 | the envelope struct and `new/1` (store) **plus 16 `from_*` builders** that turn plane structs into envelopes (plane logic), plus the closed vocabularies `@categories`, `@subject_kinds`, `@source_record_kinds` |
| `event/kind.ex` | 102 | a closed list of 69 kinds written by every plane, and the string-to-atom decode |
| `event/normalization.ex` | 107 | pure field helpers (`compact`, `text_value`, `fetch_required`, `scoped_event_id`, `known_atom!`) |
| `event/runtime_events.ex` | 746 | builders for runtime records (`Transport*`, `Managed*`) and for operational-observable snapshots/samples |
| `event/source_events.ex` | 558 | builders for dashboard lifecycle, data-binding, source-health, source-watermark events and the source capability posture |
| `event_query.ex` | 243 | SQL filters for lists and fetch (store), with two leaks: a `kind == "binding_set_activated"` literal and the console's "housekeeping" kind patterns (`source\_%`, `%watermark%`) |
| `event_row.ex` | 196 | the Ecto schema for the table and its `to_domain` decode (store) |
| `observable_projections.ex` | 614 | interval/sample projections over observable events (reader logic) |
| `effective_interval.ex` | 90 | the read struct the projections return (consumed by dashboards) |
| `retention.ex` | 207 | the retention rule: **hard-coded kind lists** of six classes plus a `@kept` list |

The envelope itself is already opaque: `payload`, `previous`, `current`, `metadata`, `scope` are
maps stored as JSON documents. Persisted payload keys come back as strings and the readers already
read them with an atom-or-string `map_value`. So the store is not the problem; four kinds of plane
knowledge have accreted around it:

1. **Builders (14 baseline edges + 6 + 1).** `Event.from_*`, `RuntimeEvents` and `SourceEvents`
   pattern-match plane structs (`ContactAction`, `ManagedTimerEvent`, `Dashboards.LifecycleEvent`, ...)
   to fill the envelope. Why: it was convenient to have one place that knew every fact's shape. Each
   builder has one or two callers, always the plane that owns the struct.
2. **Interval projections (1 edge).** `application_binding_intervals` calls
   `Governance.fetch_binding_set` (management) to expand a binding set into rules. This is a read
   assembled from events plus a plane lookup: Reads logic.
3. **Vocabularies.** `Kind`, `@subject_kinds`, `@source_record_kinds`, the `Retention` class lists and
   the housekeeping patterns name flight facts (`managed_timer_fired`, `source_watermark_settled`).
   They are not module references, so the checker is silent, but they are the same coupling: a plane
   cannot add a fact without editing platform, and the retention test exists only to catch drift.
4. **Interval kinds in `EffectiveInterval`'s `@type`** (documentation-level only).

The 22 baseline entries are all of kind 1 and 2:

| # | Edge (source -> sink) | Fix |
|---|---|---|
| 1 | `OperationalEvents` -> `Governance` | `application_binding_intervals` moves to `Cadence.Reads.OperationalIntervals.BindingSets` (Reads may call management) |
| 2 | `Event` -> `Activations.BindingSetActivation` | `from_binding_set_activation` moves to `Cadence.Activations.Contracts.OperationalEvents` |
| 3 | `Event` -> `Catalog.Revision` | `from_catalog_revision` -> `Cadence.Catalog.Contracts.OperationalEvents` |
| 4-6 | `Event` -> `Contacts.ContactAction`, `RealizedContact`, `ScheduledContact` | `from_contact_action`, `from_realized_contact_interval`, `from_scheduled_contact_interval` -> `Cadence.Contacts.Contracts.OperationalEvents` |
| 7 | `Event` -> `Dashboards.LifecycleEvent` | `from_dashboard_lifecycle_event` -> `Cadence.Dashboards.Contracts.OperationalEvents` |
| 8 | `Event` -> `Limits.DefinitionLifecycleEvent` | `from_limit_definition_lifecycle_event` -> `Cadence.Limits.Contracts.OperationalEvents` |
| 9-11 | `Event` -> `Runtime.ManagedActionRequest`, `ManagedCapabilityRecord`, `ManagedTimerEvent` | `from_managed_*` -> `Cadence.Runtime.Contracts.ManagedOperationalEvents` |
| 12-14 | `Event` -> `Runtime.TransportActionRequest`, `TransportCapabilityRecord`, `TransportTimerEvent` | `from_transport_*` -> `Cadence.Runtime.Contracts.OperationalEvents` |
| 15 | `Event` -> `Telemetry.Storage.ObservationIdentityDecisionEvent` | `from_observation_identity_decision_event` -> `Cadence.Telemetry.Contracts.OperationalEvents` |
| 16-21 | `Event.RuntimeEvents` -> the same six runtime structs | file dissolves into the two Runtime builder modules above (the builders were the only users of those aliases) |
| 22 | `Event.SourceEvents` -> `Dashboards.LifecycleEvent` | file dissolves; dashboard builder goes to the Dashboards module (#7), the rest to the DataSources modules below |

Not baselined today but they would become edges when C7/L2 land (`SourceHealthEvent`,
`SourceWatermarkEvent`, `DataBindingEvent` are library only until L1's re-homing, which makes them
data/management types): the builders for them leave the store in the same move, so EV never creates a
deferred edge.

## 2. Target

`Cadence.Platform.OperationalEvents` is a sealed feature (add `Platform.OperationalEvents` to
`planes/sealed_features.txt`): a top module plus `Contracts.*`.

```
Cadence.Platform.OperationalEvents                       top: persist_event/1,2, persist_events/2,
                                                          fetch_event/1,3, list_events/2,3,
                                                          list_all_events/1, max_read_window_days/0,
                                                          registered_kinds/0
Cadence.Platform.OperationalEvents.Contracts.Event       envelope struct + new/1 (validates against the registry)
Cadence.Platform.OperationalEvents.Contracts.EffectiveInterval   read struct (dashboards consume it)
Cadence.Platform.OperationalEvents.Contracts.Vocabulary  behaviour a plane implements to register facts
Cadence.Platform.OperationalEvents.Contracts.Fields      pure helpers (was Event.Normalization), public
internal: EventRow (schema), EventQuery, Registry, Retention
```

### 2.1 Registration: a behaviour, listed once in config

```elixir
defmodule Cadence.Platform.OperationalEvents.Contracts.Vocabulary do
  @callback kinds() :: [%{kind: atom(), retention: atom()}]   # retention: a class name, or :kept
  @callback subject_kinds() :: [atom()]                          # optional
  @callback source_record_kinds() :: [atom()]                    # optional
  @callback retention_classes() :: [%{name: atom(), floor_window?: boolean(),
                                       keep_newest_per_subject?: boolean()}]   # optional
end
```

- Every `kind` is declared with its retention, so "a new kind can't be added without deciding"
  (the old retention test's job) becomes a compile-shape fact instead of a drift test.
- Planes implement it on the same module that builds their events (section 3).
- The list of vocabulary modules is composition: `config :cadence, :operational_event_vocabularies,
  [...]` in `apps/cadence/config/config.exs`. The platform reads only its own key. Config is outside
  the layers, so naming plane modules there is allowed and the checker does not see it.
- `Registry.snapshot/0` merges the declared lists into maps (`"kind" => :kind`, the subject and source
  record sets, the retention classes). It raises on a duplicate kind declared by two modules.
  `Contracts.Event.new/2` and `EventRow.to_domain/2` take a snapshot argument (default
  `Registry.snapshot()`); list decoding takes one snapshot per call so a 1,000-event page does one
  merge, not 1,000.
- Unknown kinds raise `ArgumentError` exactly as today (`unsupported kind: ...`); this keeps the
  "decodes persisted kinds without producer module load order" guarantee, because the registry names
  the atoms itself.
- A test in `cadence_web` (composition-level, may see every layer) asserts every module implementing
  `Vocabulary` in the `:cadence` app is listed in the config, and every listed module exports the
  required callbacks, and that no two declare the same kind.

Category (12 values), severity and actor kinds stay in the store: they are the envelope's own facets
the timeline groups by, closed and tiny, and adding one is a deliberate cross-plane act. (Question 1.)

### 2.2 Decoding payloads

The store returns the envelope with `payload`/`previous`/`current`/`metadata` as plain maps. Readers
(Reads) interpret them by `kind`, reading keys through the atom-or-string helper that already exists.
The payload shape is the producer's contract, documented in the producer module's `@moduledoc` and
pinned in two places: the producer's builder test (asserts the exact map) and the reader's test, which
builds its input events through the real builder, so a key rename breaks the reader test.

### 2.3 Existing kinds on the new design

All 69 kinds keep their names and their persisted shape. The registry owners:

| Vocabulary module (registers) | Layer / owner | Kinds |
|---|---|---|
| `Cadence.Activations.Contracts.OperationalEvents` | control / C5 | `binding_set_activated`, `activation_resumed`, `activation_superseded` (the latter two are written inline by `Control.Activations.Resume` and `Management.Activations.Lifecycle` through `Event.new`) |
| `Cadence.Contacts.Contracts.OperationalEvents` | control / C2 | `scheduled_contact_interval`, `realized_contact_interval`, `scheduled_contact_canceled`, `realized_contact_ended_early`, `contact_window_moved`, `contact_scid_mismatch` |
| `Cadence.Catalog.Contracts.OperationalEvents` | management / M1 | `catalog_revision_registered` |
| `Cadence.Dashboards.Contracts.OperationalEvents` | dashboards (B0) | 8 `dashboard_*` lifecycle kinds, `dashboard_config_changed`, `dashboard_limit_selected_clock`, `source_capability_{native,fallback,unsupported,unknown}` (class `capability`) |
| `Cadence.DataSources.Contracts.OperationalEvents` | management / C7 | `source_binding_{registered,changed,enabled,disabled,superseded}`, `source_credential_material_{resolved,resolution_denied,resolution_failed}` |
| `Cadence.DataSources.Contracts.SourceStateEvents` | data-or-reads / C7 | `source_health_*` (class `health`), `source_watermark_*` (class `watermark`, and `settled` with `keep_newest_per_subject?`) |
| `Cadence.Limits.Contracts.OperationalEvents` | data / D1 | `limit_definition_*` (6) |
| `Cadence.Telemetry.Contracts.OperationalEvents` | data / D1 | `telemetry_observation_marked_*` (4) |
| `Cadence.Runtime.Contracts.OperationalEvents` | data / RN | `transport_*` (class `runtime`) |
| `Cadence.Runtime.Contracts.ManagedOperationalEvents` | data / RN | `managed_*` (class `runtime`) |
| `Cadence.Runtime.Contracts.ObservableOperationalEvents` | data / RN | `operational_observable_{state_changed,metric_sampled}` (class `observable`) |
| `Cadence.GroundNetworks.Contracts.OperationalEvents` | management / C4 | `provider_audit_recorded` (written inline by `GroundNetworks.ProviderAudit`) |

Subject kinds and source-record kinds follow their kind (e.g. `source_binding`, `source_credential`
and `data_source_binding_event` with the data-binding module). Entries with no writer today
(`routing_rule_event` as a source record kind, `spacecraft` / `source_endpoint` as subject kinds if a
grep at implementation time shows no writer or test) are dropped, not ported (greenfield, "delete,
don't port"). Retention classes (`runtime`, `watermark`, `settled`, `health`, `capability`,
`observable`) and their days settings are unchanged; only their declaration moves to the owner.

### 2.4 Modules and the layers

- Builders live in each plane's `Contracts.*` (ADR-025 section 4: a read edge or a sibling plane
  that needs the same fact, e.g. Reads' mission-event projection building a binding-set-activation
  event, and Replay re-persisting managed records, may reference it). Each keeps today's function
  names and arities (`from_contact_action/1`, `from_transport_timer_event/2`, ...), so moved tests keep
  their assertions and only the module changes. They call `Contracts.Event.new/1` instead of taking a
  `build_event` closure.
- Builders are placed at today's legacy feature names (`Cadence.Contacts.Contracts...`), not in
  not-yet-existing `Cadence.Control.*` namespaces, because the owning node (C2, C5, M1, C7, D1, RN,
  C4, B0) will move the feature with a prefix rule and the new module rides along. Each new file gets a
  MAP row with the **owner's node id and layer**, so EV leaves no namespace disagreement among its own
  rows, and the owner's move manifest carries it. (Question 2 on whether to prefer pre-creating the
  final namespaces instead.)
- Size: no file over 400 lines. `RuntimeEvents` (746) splits into transport records (~330), managed
  records (~260) and observable state/metric (~330) as the three Runtime modules above. `SourceEvents`
  (558) splits by owner.

### 2.5 Reader logic moves to Reads

`Cadence.Reads.OperationalIntervals.*`, each under 400 lines, all calling `OperationalEvents.list_events`:

- `BindingSets` (`binding_set_intervals`, `application_binding_intervals`, the Governance lookup)
- `CatalogRevisions`, `SourceBindings`, `SourceHealth`, `Transport` (`transport_execution_intervals`)
- `Observables` (the 614-line `ObservableProjections`, split into state/connection/link intervals and
  metric samples if over 400)
- `Filters` (the shared `maybe_filter_*`, `order_intervals`, `event_sort_key`, `map_value`)

`Reads.OperationalEvidence` and `Reads.OperationalState(.Snapshots)` call these modules directly
(R1 owns those files and may fold them later; EV changes only the call targets). No delegate
facade is left in the store. `EffectiveInterval` stays in Platform's `Contracts` because dashboards
(management/data) consume the struct and may not depend on Reads; its `@type kind` becomes `atom()`,
since the kinds are the projecting reader's tags.

Store query changes (so `EventQuery` names no plane fact):
- `list_binding_set_interval_events/3` goes; `list_events/3` gains `kind:` (already there) and
  `select: :envelope` (omit `metadata_document`, the activation-metadata size optimisation that
  function existed for).
- `exclude_housekeeping: true` becomes `exclude_kinds_like: [pattern]`; the Reads callers that set it
  pass `["source\\_%", "%watermark%"]` (they own what the console calls "data" housekeeping). `Reads.MissionEvents`
  already carries a private copy of the same filter.
- `Retention` builds its classes from the registry snapshot (kinds grouped by declared class, class
  options from `retention_classes/0`), ordered alphabetically by class name so the sweeper cursor is
  stable; `doomed_sql/1` and the cursor logic are unchanged.

## 3. What I rejected

- **A protocol (`to_event/2`) implemented by plane structs.** The store would stay free of plane
  modules, but the impls must sit in each struct's file, which many nodes still own and will move or
  split; the observable snapshot/sample builders take plain maps, not structs; the replay run id would
  have to ride in an opts argument. Plain functions beside the producer are simpler and keep every
  existing signature.
- **Typed payload structs plus a per-kind decoder registry.** It would make decoding "safe", but the
  readers extract a handful of keys, the JSON round trip already yields string-keyed maps, and ~40
  structs for ~69 kinds is a redesign of the payloads, not of the layering (DEC-ORCH-4, "don't redesign
  features"). The producer-builder plus reader tests give the same drift protection.
- **Kinds as strings in the envelope.** It removes the registry, but every reader filter and pattern match
  (`kind: [:dashboard_config_changed]`, `event.kind == :...`) and the console word maps would change.
- **A runtime registry process or `:persistent_term`.** Not needed (snapshot per call is a small merge) and
  `persistent_term` is restricted to the `Ids` nonce (DEC-ORCH-6.6).
- **Keeping the builders in platform and loading plane modules by `Module.concat`/`apply`.** Hides the
  edges instead of removing them.
- **Keeping the interval projections in the store.** They interpret plane payloads and call management;
  the ADR puts reads of plane facts in Reads.
- **`ExtensionCatalog.operational_event_vocabularies/0` plus passing the list in.** Callers would have to
  thread a registry through ~50 persist/list call sites. A platform config key keeps callers unchanged.

## 4. Behaviour that is really plane logic (moves to the producer)

- Everything in `from_*` (severity choice, subject/scope/causality shape, actor derivation, payload
  maps), `catalog_revision_actor`, `contact_action_*`, `limit_definition_lifecycle_*`,
  `observation_identity_decision_*`, `telemetry_*_scope`, `operational_observable_*`,
  `transport_*`, `managed_*`, `dashboard_lifecycle_*`, `data_binding_*`, `source_health_*`,
  `source_watermark_*`, `source_capability_posture_*`: all to the owning plane's builder.
- `application_binding_*` (rule expansion through Governance and `BindingRule`/`CapabilityInstance`)
  and the observable interval/metric projections: to Reads.
- The retention class lists (which kinds age and how long are "decided per kind by its owner", as the
  moduledoc already says): to each owner's `retention_classes/0` and per-kind `retention`.
- The housekeeping patterns: to Reads.
- Stays in the store: envelope validation (required fields, text and timestamp normalisation, known
  category/severity/actor kind, kind/subject/source-record membership via the registry), upsert on
  `event_id`, `persist_events/2` batching, queries, retention SQL, `max_read_window_days/0`.

## 5. Move manifest (`planes/scripts/EV/moves.txt`)

Step A (the tool; module names only, no splitting yet):

```
Cadence.OperationalEvents                       -> Cadence.Platform.OperationalEvents
Cadence.OperationalEvents.Event                 -> Cadence.Platform.OperationalEvents.Contracts.Event
Cadence.OperationalEvents.EffectiveInterval     -> Cadence.Platform.OperationalEvents.Contracts.EffectiveInterval
Cadence.OperationalEvents.Event.Normalization   -> Cadence.Platform.OperationalEvents.Contracts.Fields
Cadence.OperationalEvents.EventQuery            -> Cadence.Platform.OperationalEvents.EventQuery
Cadence.OperationalEvents.EventRow              -> Cadence.Platform.OperationalEvents.EventRow
Cadence.OperationalEvents.Retention             -> Cadence.Platform.OperationalEvents.Retention
Cadence.OperationalEvents.ObservableProjections -> Cadence.Reads.OperationalIntervals.Observables
Cadence.OperationalEvents.Event.RuntimeEvents   -> Cadence.Runtime.Contracts.OperationalEvents
Cadence.OperationalEvents.Event.SourceEvents    -> Cadence.DataSources.Contracts.OperationalEvents
```

(All exact rules; no chains. `Event.Kind` is not moved: it is deleted when the registry lands. Test
modules follow by the derived `...Test` rule: `OperationalEventsTest`, `Event.RuntimeEventsTest`-style
modules are checked against the dry run.)

Commits: (1) manifest + tool run; (2) registry, `Vocabulary`, `Fields` public, `Event.new` against
the registry, `Kind` deleted, config key, `Retention` from the registry; (3) builders out of `Event`
and `RuntimeEvents`/`SourceEvents` into the twelve vocabulary/builder modules with their tests;
(4) interval projections into `Reads.OperationalIntervals.*`, `EventQuery` option changes, callers;
(5) MAP rows, baseline prune, sealed feature, docs; (6) node report. Step A is replayable alone.

Hand edits after the tool: splitting files (tool does not split), alias collisions it reports, test
files that mix store and builder assertions (`event_test.exs` 807 lines, `event_runtime_test.exs` 727
lines, `operational_events_test.exs`, `operational_events_observable_families_test.exs`), and
`apps/cadence/config/config.exs`.

New MAP rows (path, module, class_today=`platform|control|...`, target layer, node = owner):
the 12 Contracts modules above; `reads/operational_intervals/*` (target `reads`, node EV);
`platform/operational_events/{registry,contracts/vocabulary}.ex` (node EV). The 11 existing EV rows
re-point to their new modules (Retention stays `platform`; `ObservableProjections` re-homes to
`reads`, logged as DEC-EV-1; `RuntimeEvents` and `SourceEvents` dissolve, logged as DEC-EV-2).

## 6. Wrong-way and gate bookkeeping

- Baseline: all 22 `EV` lines deleted (`--prune-baseline`); expected 0 new edges. Reads -> management
  (Governance) is allowed; planes -> `Platform.OperationalEvents.Contracts.*` is allowed; Control ->
  `Cadence.Runtime.Contracts.ManagedOperationalEvents` (Replay) is control -> data public surface,
  allowed (and moot if D2 homes Replay in data, as ADR-025 lists "Replay over evidence" under Data).
- `Reads.MissionEvents` projection calls `Activations.Contracts.OperationalEvents` (a Contracts type,
  allowed for Reads).
- Schema rule (DEC-ORCH-5.5): `EventRow` is referenced only inside the feature (and by Reads, which may).
  Today's non-Reads references to `OperationalEvents.EventRow`: none outside the feature.
- Seal `Platform.OperationalEvents`. After the move no module outside the feature references
  `EventQuery`, `EventRow`, `Registry` or `Retention` except the retention child list in
  `Cadence.Application` (composition, exempt).
- File sizes: every new or touched file under 400 lines; the shrinking top module is well under.

## 7. Test plan

Targeted only (rule 6); check Postgres headroom first (about 55 files):
- Moved/split: `operational_events/*` (5 files), `operational_events_test.exs`,
  `operational_events_observable_families_test.exs`, `operational_events/binding_set_intervals_test.exs`
  (to `Reads.OperationalIntervals.BindingSetsTest`), builder tests per Contracts module, a new registry test
  (duplicate kind raises, unknown kind raises, snapshot load-order independence, the existing
  `event_kind_test` assertions kept), the composition test (all vocabularies listed), the retention test
  (classes built from the registry; the totality test now asserts every registered kind has a declared
  retention; all existing sweep assertions unchanged).
- Producers that persist events: every test file that references `OperationalEvents` (listed by
  `grep -l OperationalEvents apps/*/test`): contacts, commanding, replay, catalog, limits,
  ground_networks, telemetry/storage, provider_adapters, control/activation, dashboards (15 files),
  reads (6 files), runtime (3 files), `cadence_web` console `event_api`, `source_telemetry_api`,
  `activation_lifecycle`.
- Fixtures: `test/support/operational_events_fixtures.ex`, `operational_observables_*_fixtures.ex`,
  `source_registry_fixtures.ex` move to the builders/Contracts names.
- Gate: `planes/gate backend`; no console change, so `planes/gate frontend` only if the gate script wants it.
- Perf check: `Reads.EventLog` / timeline request-cost tests (events decode once per list);
  `Runtime.Persistence` batch writes build one snapshot per batch, not per record.

## 8. Risks and what breaks

- **Persisted data: nothing breaks.** Table, columns, `event_id`s, kind strings, payload keys and
  retention days settings are unchanged. Dropped vocabulary entries had no writer. If a dev database
  holds a row of a dropped kind, decode raises (as for any unknown kind today); data is disposable.
- **API shapes change** (greenfield): module names; `OperationalEvents.binding_set_intervals` etc. move
  to `Reads.OperationalIntervals.*`; `Event.from_*` move to the plane `Contracts` modules;
  `list_binding_set_interval_events/3` and `exclude_housekeeping:` are replaced by generic options.
- **Config coupling.** A plane that adds a kind but forgets to register its vocabulary module fails at
  `Event.new` (loud, in its own test), and the composition test catches an unlisted module.
- **Decode cost.** Fixed by a snapshot per call; measured in the request-cost tests, not by guess.
- **Builder placement before owners move.** Until C2/C5/M1/C7/D1/RN/C4/B0 run, the new `Contracts`
  modules sit at legacy feature names. Their nodes must carry them in their prefix rules (the MAP rows
  and this document say so) and must not re-inline builders.
- **Rebase risk on parallel nodes.** PF2 and L1/L2a rewrite aliases across the tree; EV's tool run is
  replayable and the hand edits are in new files, so conflicts concentrate in the ~25 producer call
  sites (one alias line and one call each).
- **Retention order.** Classes are sorted by name, so the sweeper visits them in a different order than
  today; a test that indexes classes by position would need updating (assertions otherwise identical).
- **Nested `defmodule` / shared test helpers** in `event_runtime_test.exs` may trip the tool's collision
  report; handled by hand and noted in the report.

## 9. Decisions to log on approval

- DEC-EV-1: the interval projections (and `ObservableProjections`) are Reads logic, not store logic.
- DEC-EV-2: plane event builders and vocabulary live in each plane's `Contracts.OperationalEvents`
  module; the store holds only the envelope, the registry behaviour and the generic store.
- DEC-EV-3: the vocabulary registry list is a platform config key assembled in `config.exs`.
- DEC-EV-4: housekeeping and retention classes are declared by the readers/owners, not the store.

## Questions for the orchestrator

1. Categories (`catalog, runtime, contact, ...`), severities and actor kinds stay store-owned envelope
   facets. Acceptable, or should categories also be registered by the planes?
2. Builders at legacy feature names with the owner's node id in MAP (this design) versus creating
   them directly in final `Cadence.<Layer>.<Feature>` namespaces now. The first avoids guessing the owners'
   feature names; the second removes any dependence on owners' prefix rules.
3. Config key in `config.exs` (this design) versus `ExtensionCatalog` plus `Application.put_env` at boot.
4. Replay: if D2 does not move `Cadence.Replay` into data, control calls the Runtime managed builder
   through its public Contracts surface (allowed). Confirm that is acceptable.
5. `EffectiveInterval` as a platform Contracts type (dashboards need it and cannot depend on Reads).
   Confirm, or name the layer you would rather it live in.
