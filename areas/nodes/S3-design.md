# S3 design: runtime plug-ins
Status: DESIGN

Read at `areas/integration` 3eea9ebbd (worktree `areas-s3`). Paths are under `apps/cadence_data/lib/cadence/data/`
unless they say otherwise. Line numbers were re-checked on this tree.

## 0. Summary

The engine (`Data.Runtime` and its neighbours, area `mission_runtime`) reaches into the telemetry area
through four different kinds of coupling. Only one of them (the output sink) is what ADR-026 S3 names; the other
three had to be found before the sink could be designed, because removing the sink edges alone leaves most of
the 50 file pairs in place.

| # | Coupling | Where | Fix |
|---|---|---|---|
| 1 | The family registry names `DefinitionBoundTelemetryHandler` and `UplinkGateway` | `capabilities/registry.ex:14-22`, `runtime/capability_registry.ex:367` | plug-in manifest supplied by config (S3a) |
| 2 | The engine's output type is telemetry's `Sample` (12 files) and its stage timer is telemetry's `Profiler` (8 files) | `runtime/*`, `ingress.ex`, `replay*`, `ingress_journal/ingest_telemetry.ex` | **move both into the engine** (S3b) |
| 3 | Persistence calls `Storage`, `Observations`, `AlarmRules`; the hot path calls `CurrentValueStore`/`Storage`; the supervisors start telemetry processes | `runtime/persistence.ex:182-183,473-474`, `provider_ingress_executor.ex:978-1029`, `ingress_persistence_projector.ex:489-505`, `runtime/supervisor.ex:116-131`, `supervisor.ex:24-73`, `composition.ex` | **output sink behaviour + plug-in children** (S3b) |
| 4 | The partition owner hosts the semantic runtime (evaluation state, snapshots, carry, plan cache, monitoring seed, current-value seed) | `runtime/partition_owner.ex` (148 lines mention it), `partition_owner/{semantic_snapshots,monitoring_seed,current_value_seed,derived_samples}.ex`, `monitoring_plan_cache.ex`, `semantics/{store,snapshot,carry,cached_plan,terms,writer,head_row}.ex` | **re-home the semantic-runtime state into the engine; invert only the two reads of telemetry data** (S3c) |

Plus `UplinkGateway` to Commanding, and `Data.Contacts` folded into the runtime (both S3a).

**Recommendation: split S3 into three sequential nodes, S3a, S3b, S3c** (section 9). Each ends gate-green.
Four decisions need the orchestrator before S3b starts (section 10).

## 1. The plug-in manifest (S3a)

One registration per runtime feature, not four parallel lists.

```elixir
# Contracts, so a plug-in implements it without naming engine internals.
defmodule Cadence.Data.Runtime.Contracts.Plugin do
  @callback families() :: %{atom() => module()}                       # capability families it provides
  @callback output_sinks() :: [module()]                              # S3b: modules implementing OutputSink
  @callback children(group :: :observers | :backends, composition :: map()) :: [Supervisor.child_spec() | module() | {module(), keyword()}]
  @callback retention_rules() :: [module()]                           # S3b: the rules Data.Supervisor sweeps
  @callback compose(opts :: keyword(), shared :: map()) :: map()       # S3b: the plug-in's captured policy
  @optional_callbacks output_sinks: 0, children: 2, retention_rules: 0, compose: 2, families: 0
end
```

Registration is configuration, in the layer file, like `job_handlers` (`cadence_data/config/layer.exs`):

```elixir
config :cadence_data, :runtime_plugins, [
  Cadence.Data.Capabilities.BuiltIns,            # cfdp_receive, packet_counter, heartbeat_monitor (engine's own)
  Cadence.Data.Telemetry.Runtime.Plugin,         # definition_bound_telemetry; storage sink; children; retention
  Cadence.Data.SourceWatermarks.Runtime.Plugin,  # watermark sink; coalescer child; retention
  Cadence.Data.Semantics.Runtime.Plugin,         # observations sink (alarm episodes); generation_applied
  Cadence.Data.Commanding.Runtime.Plugin         # uplink_gateway
]
```

The list **order is the sink order** (section 3). After E1 the root's composition block supplies the same list,
which is why it is config and not a function in the engine. `config :cadence_data` naming `Data.*` modules is
inside one layer today, so there is no config-inversion finding; at E1 the key moves to the root's block and the
check then requires the documented port (`Inversion (DEC-SP-4): config cadence_data, :runtime_plugins` in the
behaviour's `@moduledoc`) — X0/E1 note, not S3's.

The engine reads it through one module, `Cadence.Data.Runtime.Plugins` (new, in `Data.Runtime`, not public):
`all/0` (the configured list, validated: each module exports its callbacks), `families/0` (merged map; a duplicate
key raises at boot), `sinks/0`, `children/2`, `retention_rules/0`. It is read once at
`CapabilityRegistry.init/1` and `Composition.new!/1`, not per call.

### Registry

- `Data.Capabilities.Registry.default/0` stays as the name the engine and `Dispatcher` call (a function, not a
  facade: it now returns `Plugins.families()` instead of a literal map). `transport_family_keys/0` filters the
  same map. No other function changes; `fetch/2`, `fetch_descriptor/2`, `validate_*` are untouched.
- `capabilities/registry.ex` loses its aliases of `DefinitionBoundTelemetryHandler`, `UplinkGateway`,
  `CFDPReceive`, `PacketCounter`, `HeartbeatMonitor`. The three engine-owned families are listed by
  `Cadence.Data.Capabilities.BuiltIns` (new, ~25 lines), registered like any plug-in, so the registry holds no
  literal and the engine names no family from another area.
- `DefinitionRegistry.default()` in `packages/cadence_capabilities` (Management's pure descriptor map) is
  **not changed**: it is a library naming library descriptors, outside the layer apps, and the existing
  `definition_registry_test.exs` asserts it agrees with the runtime registry. Follow-up for X0 (a composition
  could supply it, too).
- Test seam: `cadence_data` tests get the list from `layer.exs` (imported by the app's `config.exs`), so
  no per-test config is needed; `Cadence.Data.TestPorts` keeps reading `Registry.transport_family_keys/0`.

## 2. UplinkGateway to Commanding (S3a)

Answers the ADR open question **"is COP-1 Commanding's or the runtime's protocol"**: the gateway family (the
COP-1/FOP state machine and its send policy, 959 + checkpoint lines) is Commanding's; the generic
**session-checkpoint machinery** (`TransportSession`, `SessionReadiness`, `ProtocolCheckpoint` envelope) is the
engine's, because any transport extension can have a protocol state.

| From | To |
|---|---|
| `Data.Capabilities.TransportExtensions.UplinkGateway` (`capabilities/transport_extensions/uplink_gateway.ex`) | `Cadence.Data.Commanding.Runtime.UplinkGateway` (`commanding/runtime/uplink_gateway.ex`) |
| `...UplinkGateway.Checkpoint` | `Cadence.Data.Commanding.Runtime.UplinkGateway.Checkpoint` |
| new | `Cadence.Data.Commanding.Runtime.Plugin` (`families/0 -> %{uplink_gateway: UplinkGateway}`) |

- It references only engine modules (`Data.Capabilities.{ExecutionContext, ExecutionResult}`,
  `Data.ActionRequests`), `CCSDS.*` and the package `Cadence.Capability.*` descriptors, so the plug-in rule
  (commanding may reference `mission_runtime`) holds. The family key, descriptor and behaviour (`TransportExtension`)
  are unchanged, so the descriptor-equality test and every checkpoint on disk stay valid.
- Residue, **left in place and logged as a follow-up (not a checker finding, they name the CCSDS package, not
  another area)**: `runtime/protocol_checkpoint.ex:40,265` (`cop1_mode: :fop`, `%{cop1: fop}`, timer key
  `cop1:t1:`), `protocol_checkpoint/data.ex:12,33,68` (`%FOP{}` packing), `uplink_sessions.ex:25-36`
  (`clcw_report` reads `cop1_*` state keys) and `provider_adapters/tcp_socket.ex:1598` (CLCW ingress family).
  Generalising them needs three new optional `TransportExtension` callbacks (`automatic_checkpoint?/1`,
  `checkpoint_timer_keys/1`, a term codec) and is behaviour-sensitive (checkpoint documents are versioned
  `cop1_fop_v1`); that is a separate node if wanted. Decision D3.
- Tests move with the module: `test/cadence/data/capabilities/transport_extensions/uplink_gateway/**`
  -> `test/cadence/data/commanding/runtime/uplink_gateway/**`; `test/cadence/data/runtime/cop1_checkpoint_test.exs`
  stays (it tests the checkpoint machinery) with its alias changed.

## 3. The output sink (S3b)

### 3.1 What the engine does with telemetry today

`Persistence.persist_prepared_processing_results/4` (`runtime/persistence.ex:466-476`) runs, in this order:

1. canonical archive transaction (raw evidence, protocol records, anomalies) — engine, stays;
2. `Storage.persist_prepared_results(policy.telemetry_storage, prepared, opts)` — telemetry;
3. `Observations.persist_many(prepared)` — semantics; **its own `Repo.transaction`**
   (`semantics/observations.ex:75-79`), in which the alarm-episode steps run;
4. `Facts.publish(ProcessingResultsPersisted)` — engine.

`Persistence.persist_semantic_timer_result/5` (`:155-185`) does 2 and 3 for a timer commit.
`Storage.persist_prepared_results` writes through its configured writer (Postgres or QuestDB) in transactions of
its own, then the identity states, the current values, and **the source-watermark observation**
(`storage.ex:305-347`, an ETS merge, no database), then publishes observation facts.

### 3.2 How alarm episodes keep opening in the same transaction as the observation

**Nothing about that transaction changes, because it never crossed the engine.** The "same transaction" is
inside `Observations.persist_many`: the transition insert and the `{:alarm_episode, evidence_id, index}` step
(`Multi.run` calling `Alarms.Episodes.record`, `observations.ex:557-566`) are steps of one `Multi`, as are the rule
changes and the fleet summary refresh. Storage and Observations are two separate transactions today (and stay
two), so the engine's order is the only thing to preserve.

After S3b the engine calls a registered sink, `Cadence.Data.Semantics.Runtime.OutputSink`, whose `persist/4`
is literally `Observations.persist_many(prepared_results)`. The episodes stay steps of that `Multi`; the
engine names neither `Observations` nor `Alarms`. **Answer to the ADR question: yes, alarm episodes keep opening
inside the observation transaction**, because the sink is the transaction's owner. Tests that prove it
(`alarms/*`, `semantics/observations/*`, `observations_test.exs`) run unchanged against `Observations`.

### 3.3 The behaviour

```elixir
defmodule Cadence.Data.Runtime.Contracts.OutputSink do
  @type state :: term()
  @type prepared :: map()      # the engine's per-result map, today's keys

  @callback init(opts :: keyword()) :: state                       # captures the policy (replaces X.configured_policy())
  @callback accepts?(output :: term()) :: boolean()                # which engine outputs the sink consumes

  # Runs in the partition owner when a result is built, and in the timer path (pure). The returned
  # map is merged into the result under the sink's own keys (Observations: %{alarm_rules: ...}).
  @callback annotate(ctx :: %{result: Cadence.Semantics.Result.t() | nil, plans: term(), runtime_spec: term()}) :: map()

  # Persist time. `persisted` is what earlier sinks returned; the return is merged into it.
  @callback persist(state, [prepared], opts :: keyword(), persisted :: map()) :: {:ok, map()} | {:error, term()}

  # Hot path (before the journal-backed persistence): make the batch's outputs visible early.
  @callback hot_path?(state) :: boolean()
  @callback record_hot_path(state, ctx :: map(), outputs :: [term()]) :: :ok | {:error, term()}

  # Partition start: a sink may seed its own read model (replaces CurrentValueSeed's call).
  @callback partition_started(state, ctx :: map()) :: :ok | {:error, term()}

  # Partition recovery: a sink may answer the live monitoring states it holds (replaces MonitoringSeed's read).
  @callback recovered_monitoring_states(state, mission_id :: binary(), policy_ids :: [binary()], states :: [binary()]) :: [tuple()]

  @optional_callbacks annotate: 1, hot_path?: 1, record_hot_path: 3, partition_started: 2, recovered_monitoring_states: 4
end
```

It lives under `Contracts` (a behaviour is pure), so it survives the sealing at E1. The engine's side is
`Cadence.Data.Runtime.Sinks` (new, not public): `init_all/1` (one state per sink, captured at composition),
`persist_all/4`, `accepts_all?/2`, `annotate_all/1`.

### 3.4 Sinks and their order

| Order | Sink module | Wraps | Feature / area |
|---|---|---|---|
| 1 | `Cadence.Data.Telemetry.Runtime.OutputSink` | `Storage.persist_prepared_results/3`, `Storage.enrich_samples`, `CurrentValueStore.{hot_path_safe?, record_samples}`, partition-start current-value seed | Data.Telemetry / telemetry |
| 2 | `Cadence.Data.SourceWatermarks.Runtime.OutputSink` | `WatermarkCoalescer.observe/2` | Data.SourceWatermarks / data_connections |
| 3 | `Cadence.Data.Semantics.Runtime.OutputSink` | `AlarmRules.for_result/2` (annotate), `Observations.persist_many/1`, `Observations.latest_states_in/3` | Data.Semantics / telemetry |

The order is the order of `:runtime_plugins`, so it is exactly today's `Storage` then `Observations`. The
watermark observation used to happen inside `Storage`, after envelopes and projections and before the observation
facts publish; sink 1 now returns the watermark attributes in `persisted` (`%{source_watermarks: [attrs]}`, shaped
by `Data.SourceWatermarks.Contracts.SourceWatermarkEvent`, which the telemetry plug-in may reference as a
`Contracts` module) and sink 2 observes them. It runs before Observations as before, so a retried batch that fails
in Observations has already counted its watermarks, as today. This removes the two `Data.Telemetry ->
Data.SourceWatermarks` role edges. Risk R3.

`WatermarkCoalescer` moves with its feature: `Data.Telemetry.Storage.WatermarkCoalescer` ->
`Data.SourceWatermarks.WatermarkCoalescer` (it only writes `SourceWatermarks.record_source_watermarks`), and
`Storage.flush_source_watermarks/1`, `flush_source_watermark/1` (`storage.ex:92,97`) become
`SourceWatermarks.flush_mission/1` and `flush_key/1`; their callers (`ContactSettler` and the read paths, found by
grep) change with them.

### 3.5 Outputs and the `Sample` contract

`Persistence.telemetry_samples/1` rejects any output that is not a `Sample` with `{:unsupported_output, output}`
(`persistence.ex:127,350-365`), before any write. After S3b: an output is valid when **some registered sink
accepts it** (`accepts?/1`); the first that none accepts returns the same `{:error, {:unsupported_output,
output}}`; the prepared map keeps the `telemetry_samples` key (the telemetry sink's `accepts?` is
`match?(%Sample{}, _)`), so every test that builds a prepared map is untouched.

`Data.Telemetry.Contracts.Sample` -> `Cadence.Data.Runtime.Contracts.Sample`. It is the engine's output record
(decoded engineering value, frame ref, journal frame, packet ids); the engine builds derived ones
(`partition_owner/derived_samples.ex`), serialises them into runtime records (`runtime_records.ex:206`), stores
them for replay (`replay/store*`) and carries them in `ProcessingResultsPersisted`. It is self-contained (no
Telemetry references; one doc mention of `Protocol.Contracts.Origin`). 106 files reference it, in Control, Reads, web
and the root; the move tool rewrites all of them, and every referrer is in an area that may depend on
`mission_runtime` (telemetry, commanding, fleet, workspace) or is Reads (read-only). It also removes the three
`Control.Commanding -> Data.Telemetry` file pairs that are only about `Sample`.
`DerivedTelemetry.Contracts.Sample` is a different module and is not touched.

### 3.6 Profiler

`Data.Telemetry.Profiler` (950 lines) is the ingress stage timer (`:resolve | :runtime | :persistence`,
repo-query counters); 8 engine files call it and nothing in Telemetry does. It moves to
`Cadence.Data.Ingress.Profiler` (feature `Data.Ingress`, mission_runtime). Event names
(`[:cadence, :runtime, :telemetry_ingress, ...]`) are strings/atoms, not module names, and stay, so the metrics
catalog and dashboards are unaffected. Other referrers (found by grep): `Data.Composition`, `Mix.Tasks.Cadence.Profile`,
`dev/ingress-benchmark/lib/full_flow_runner.ex`, `dev/sre_observability_demo.exs`, `docs/ci/credo-out-of-scope.txt`,
`docs/telemetry-ingress-evaluation-harness.md`, and the tests listed in section 7. The move tool handles all of
them (docs and dev scripts are in its sweep). `docs/ci/credo-out-of-scope.txt` is a path list: check it by hand.

### 3.7 Children, retention, composition

- `Runtime.Supervisor.resource_children/3` (`runtime/supervisor.ex:105-135`) stops naming `Telemetry.RuntimeHealth`,
  `Telemetry.FactConsumer`, `CurrentValueStore`, `HistoryStore`, `Storage`: it starts the Profiler (engine) and
  then the plug-in groups. Today's order is profiler, health, fact consumer, ingress archive, record archive,
  backends, so `children/1` takes a group name: `:observers` (RuntimeHealth, FactConsumer; started before the
  archives) and `:backends` (CurrentValueStore, HistoryStore, Storage; after them). `Plugin.children/2`
  replaces the `children/1` in section 1. Order matters under `:one_for_all`; `mission_supervision_test.exs`
  plus a new child-order assertion cover it.
- `Data.Supervisor` (`supervisor.ex:24-73`): `WatermarkCoalescer` moves into the SourceWatermarks plug-in's
  children (it must stay first and stop last, #690), the QuestDB retention job into the telemetry plug-in's,
  and `@retention_rules` becomes the engine's own rules plus `Plugins.retention_rules()`
  (`ObservationIdentityStates.Retention` from telemetry, `SourceWatermarks.Retention` from watermarks).
- `Data.Composition` loses `current_value_store_policy`, `telemetry_storage_policy`, `history_store_policy`,
  `runtime_health_child_opts`, `telemetry_fact_consumer_opts`, `ensure_current_values_have_packet_records!/2`
  and the `Storage`/`CurrentValueStore`/`HistoryStore` aliases. It gains `plugins :: [{module(), map()}]`: each
  plug-in's captured policy, built by an optional `Plugin.compose(opts, shared) :: map()` callback that reads the
  **same option keys the tests already pass** (`:telemetry_storage_policy`, `:current_value_store_config`, ...).
  The Postgres-latest-values check moves into the telemetry plug-in's `compose/2` and still raises at boot with
  the same message. `runtime_persistence_policy` keeps its keys but `telemetry_storage` becomes
  `sinks: [{sink_module, state}]`; the spec of `Persistence.policy/4` changes accordingly, and the 8 test files
  that build it (section 7) change their construction line, not their assertions.

## 4. Data.Contacts folds into the runtime (S3a)

`Data.Contacts` (222 lines) is a facade over `Data.Runtime` plus journal-disk helpers; its only caller outside
the data app is `Control.Contacts.Runtime`. Contracts: `Data.Contacts.Contracts.{DownlinkObservation,
CombinedDownlinkRecord, DownlinkDiagnostic}` are used by `Runtime.*` (persistence, downlink combiner, rows) and one
Reads projection.

| Today | After |
|---|---|
| `Contacts.Contracts.{DownlinkObservation, CombinedDownlinkRecord, DownlinkDiagnostic}` | `Cadence.Data.Runtime.Contracts.*` (same names; the mutual dependency goes) |
| `start/stop/stop_sync/quiesce/terminate/running_ids/running?/snapshot/path_snapshot` (pure delegates to `Runtime.*_realized_contact*`) | deleted; callers call `Data.Runtime.start_realized_contact/1`, `stop_realized_contact/2`, ... (existing functions) |
| `backlog/2`, `incomplete_at_end/2`, `scid_checks/2` (call `ContactBacklog`) | `Data.Runtime.contact_backlog/2`, `contact_incomplete_at_end/2`, `contact_scid_checks/2` |
| `listener_refusals/1,2` (+ private helpers, ~50 lines; uses `Cluster`, `ProfileAcceptor`, `OwnListenerRefusals`, `TCPSocket.refusals`) | `Data.Runtime.listener_refusals/1,2` (body in a new internal `Data.Runtime.ListenerRefusals`, so `runtime.ex` does not grow by 50 lines) |
| `journal_enabled?/0`, `journaled_ids/1`, `journal_volume/1`, `stored_journals/1`, `journal_open?/2`, `stored_journal_drain/1`, `reclaim_stored_journal/1` | `Data.IngressJournal` (its top module, 19 lines now): `enabled?/0`, `journaled_stream_ids/1`, `volume/1`, `stored_streams/1`, `open?/2`, `stored_stream_drain/1`, `reclaim_stored_stream/1` (the journal's own API; the bodies move as they are) |

`runtime.ex` is already 864 lines, so the bodies of the contact functions go into internal modules
(`Runtime.ContactApi`) and the top-module functions stay one-liners over them; that is a public top module over
internal modules, not a delegate facade, and it is how `Runtime` already forwards to `MissionExecution`. The
feature `Data.Contacts` disappears from `area_map.exs`; `Data.IngressJournal` is already mission_runtime. Callers:
`control/contacts/runtime.ex` (the only lib caller), its tests (`control/test/.../contact_runtime_test.exs`,
`root/.../inbound_delivery_tls_test.exs`), `reads/mission_events/projection.ex` (+ test), `mission_records.ex`,
`dev/` scripts; grep is part of the node.

## 5. Semantic-runtime state: re-home, then invert two reads (S3c)

The partition owner (2,140 lines) holds a `Cadence.Semantics` state machine per partition and persists its
snapshots: `semantic_state`, `semantic_writer`, `plan_index`, snapshot ticks, carry across runtime bases, replay-safe
effect ids, and fenced ownership. This is **partition-state infrastructure**, not telemetry storage: it is keyed
by `MissionRuntimeSpec.runtime_plans`, it runs only inside `PartitionOwner`, and its tables
(`semantic_runtime_heads`, `semantic_runtime_snapshots`) are read by nothing but the owner and the journal consumer
(`SemanticSnapshotNotifier`). Inverting it behind a "stage" behaviour would thread the owner's state through
callbacks and risk partition-replay equality (docs `semantic-runtime-replay.md`). So:

**Decision D2 (recommended): move the semantic-runtime state into the engine; keep the observation store
(`Observations`, alarms) in telemetry behind the sink.**

| From (`Data.Semantics.*`) | To (`Data.SemanticRuntime.*`, new feature, area `mission_runtime`, role `runtime`) |
|---|---|
| `Store`, `Snapshot`, `Terms`, `Carry`, `Writer`, `CachedPlan`, `HeadRow` | same short names |
| `runtime/partition_owner/semantic_snapshots.ex`, `runtime/monitoring_plan_cache.ex`, `runtime/semantic_snapshot_notifier.ex` | stay where they are (already engine); they stop naming `Data.Semantics` |

`Data.Semantics` keeps `Observations` (+ its rows, `FleetAlarms`, `LivePolicies`), `LivePolicyRow`,
`AlarmRules`, `Contracts.{AlarmLevel,ThresholdLimits}` and the top module (`retire_rules`, alarm reads), so the
many Reads references (`Semantics.Observations.*Row`, `Contracts.AlarmLevel`) are untouched. Tests that move with
the state: `test/cadence/data/semantic_runtime_{store,snapshot}_test.exs`, `semantics/carry_test.exs`,
`semantics/terms_test.exs`, `runtime/monitoring_plan_cache_test.exs` (alias only), `partition_owner/semantic_snapshots_test.exs`
(alias only), `test/support/data/semantic_runtime_probe.ex`, `cadence_control/test/.../semantics/effective_policies_test.exs`
(alias). `scripts/db/schema_map.tsv` gets the table-owner change (two rows).

Two reads of telemetry data remain in the engine and are inverted through the sink:

1. **Monitoring seed** (`partition_owner/monitoring_seed.ex:70`, `Observations.latest_states_in/3`): the engine
   asks the registered sinks (`recovered_monitoring_states/4`, the first that implements it answers); the semantics
   sink answers with the same query. Same rows, same order.
2. **Current-value seed** (`partition_owner/current_value_seed.ex`, 126 lines, reads `HistoryStore`, calls
   `Storage.seed_current_values`): its body moves into the telemetry sink (`partition_started/2`), a file under
   `Data.Telemetry.Runtime`; the owner calls `Sinks.partition_started(ctx)` where it called `CurrentValueSeed.run`.

And one write that is telemetry-shaped but sits in Control's reconciler:

3. **Retiring dropped rules** (`control/missions/reconciler.ex:349-400`, Management model reads, `Semantics.retire_rules`,
   the `live_groups/3` computation) is monitoring logic running in the mission-runtime reconciler. It becomes a
   Control-side registered hook: a behaviour `Cadence.Control.Missions.Contracts.GenerationObserver`
   (`generation_applied/1`, ctx `%{activation, runtime_spec, applied_at, previous_basis}`), registered by
   `config :cadence_control, :generation_observers, [Cadence.Control.Alarms.GenerationObserver]`; the reconciler
   calls each after `record_receipt/3`, best-effort exactly as now (the `is_nil(basis) or basis.durable != ...`
   gate, the `:unknown`-plan doubt rule, the warning log, never failing the generation stay in the
   observer, verbatim). `live_groups/3` (public `@doc false`, used by tests) moves with it. `Control.Alarms` is
   telemetry orchestration, so the plug-in is `Cadence.Control.Alarms.GenerationObserver` and the hook is Control's, not a `Plugin` callback.

## 6. Area map edits and expected findings

- `Data.Contacts` removed.
- `Data.SemanticRuntime` added: `{:mission_runtime, :runtime}`.
- `Data.Capabilities` (entry exists), `Data.Commanding` (entry exists, plug-in modules under `...Commanding.Runtime`).
- `Data.Profiler` is a module of `Data.Ingress`: no entry.
- Checked against `areas/integration` (167 cross-area, 8 role, 1 cycle, 0 unmapped):

| Finding group | Before | After S3a | After S3b | After S3c |
|---|---|---|---|---|
| `mission_runtime -> telemetry` (Runtime, Composition, Supervisor, Capabilities, Ingress, IngressJournal, Replay, Control.Missions), 10 pairs / ~50 files | 10 / ~50 | 9 (Capabilities gone) | 1 | 0 |
| `mission_runtime -> data_connections` (`Supervisor -> SourceWatermarks`) | 1 | 1 | 0 | 0 |
| role edges (8) | 8 | 7 | 1 (`Runtime -> Semantics`, 8 files) | 0 |
| `commanding -> telemetry` via `Sample` | 3 pairs | 3 | 1 | 1 (the `TelemetryQuery`/other uses are S2) |

Expected after S3c: 0 role edges and no `mission_runtime -> {telemetry, data_connections}` edge; the cycle count
stays 1 (other nodes' edges). The implementer reports the real numbers. Edges that remain in this
neighbourhood and are **not** S3's: `Reads.IngressBackpressureAttention -> Data.Ingress` (S4); `Control.Commanding ->
Data.TelemetryQuery` and `Control.Contacts/DataSources -> Data.Telemetry` (S2, S7).

## 7. Files, tests, and how behaviour stays identical

### Moves (manifests `areas/scripts/S3a|S3b|S3c/moves.txt`)

S3a
```
Cadence.Data.Capabilities.TransportExtensions.UplinkGateway   -> Cadence.Data.Commanding.Runtime.UplinkGateway
Cadence.Data.Capabilities.TransportExtensions.UplinkGateway.* -> Cadence.Data.Commanding.Runtime.UplinkGateway.*
Cadence.Data.Contacts.Contracts.*                              -> Cadence.Data.Runtime.Contracts.*
```
(Plus the hand edits for Registry, BuiltIns, Plugin, Plugins, the folded Contacts functions, `area_map.exs`.)

S3b
```
Cadence.Data.Telemetry.Contracts.Sample          -> Cadence.Data.Runtime.Contracts.Sample
Cadence.Data.Telemetry.Profiler                  -> Cadence.Data.Ingress.Profiler
Cadence.Data.Telemetry.Storage.WatermarkCoalescer -> Cadence.Data.SourceWatermarks.WatermarkCoalescer
```
S3c
```
Cadence.Data.Semantics.{Store,Snapshot,Terms,Carry,Writer,CachedPlan,HeadRow} -> Cadence.Data.SemanticRuntime.*
Cadence.Data.Runtime.PartitionOwner.CurrentValueSeed -> Cadence.Data.Telemetry.Runtime.CurrentValueSeed
```
Module `Data.Semantics.Observations.*` and `Data.Alarms.*` do not move.

### Tests (each node runs these, plus the gate; no full suites)

- cadence_data `test/cadence/data/`: `runtime/{persistence_policy,ingress_persistence_projector,provider_ingress_executor,
  semantic_timer_schedule,monitoring_seed,monitoring_plan_cache,mission_supervision,transport_runtime,cop1_checkpoint,
  path_journal_instance_isolation,ingress_journal_*,journal_ack_after_projector_retry}_test.exs`, `runtime/partition_owner/**`,
  `runtime/mission_coordinator/**`, `runtime/contracts/**`, `capabilities/**`, `capability/**`, `commanding/**`, `alarms/**`,
  `semantics/**`, `semantic_runtime_*_test.exs`, `telemetry/**`, `source_watermarks/**`, `retention_test.exs`,
  `boot_test.exs`, `ingress/**`, `ingress_journal/**`, `provider_adapters/**` (the TCP peers test builds a registry),
  `plane_test/data/*` (profiler_disabled, mission_model_semantic_runtime, realized_contact_runtime_spec,
  telemetry_fact_consumer, replay_session).
- cadence_control: `test/cadence/control/data/runtime/contact_runtime_test.exs`, `.../data/process_namespace_test.exs`,
  `.../platform/process_namespaces_test.exs`, `.../data/telemetry/profiler_test.exs`, `.../data/semantics/effective_policies_test.exs`,
  `missions/reconciler_test.exs` (and the live-groups tests), the commanding tests that build `Sample` (verifier, constraint).
- cadence_reads: `.../data/telemetry/runtime_health_test.exs`, `.../platform/observability/metrics/catalog_test.exs`,
  `mission_events_test.exs`, the point-history/fleet-status tests that build `Sample`.
- root (`apps/cadence`): `root/platform/root_lifecycle_test.exs`, `root/integration/root_composition_test.exs`,
  `root/control/missions/reconciler_test.exs`, `root/platform/extension_ports_test.exs`.
- New tests: `Data.Runtime.PluginsTest` (list validation, duplicate family key raises, order), `Data.Runtime.SinksTest`
  (an unaccepted output returns `{:unsupported_output, o}` before any write; sinks run in order; a failing sink
  stops the chain and later sinks do not run; `persisted` threads), a **two-sink order test** with a fake sink
  recording calls, an **alarm-episode atomicity test** (force the episode step to fail: the transition row does
  not exist afterwards, and the storage sink's rows do, as today), and the generation-observer tests moved
  from the reconciler's retire tests.

### Behaviour that must not change

| Property | How it is kept |
|---|---|
| Order storage -> watermarks -> observations -> publish | sink order = plug-in list order; asserted by the order test and `persistence_policy_test.exs` |
| Alarm episode in the observation transaction | `Observations.persist_many` is unchanged and is the semantics sink's `persist/4` (3.2) |
| `{:unsupported_output, o}` raised before any write | `accepts?/1` check runs in `prepare_processing_results`, first |
| Error shapes (`{:error, changeset}`, `:invalid_processing_results_batch`) | the sink returns the callee's error unchanged; the engine only passes it up |
| `alarm_rules` computed in the owner against the owner's plan index | `annotate/1` runs at the same point (`process_decoded`, `persist_semantic_timer_result`) with the same inputs |
| Hot path: current values recorded before the journal-backed persist, gated by `hot_path_safe?` | `hot_path?/1` and `record_hot_path/3` wrap the same two calls; the executors branch on `Sinks.hot_path?/1`; opts `record_current_values?` and `organization_id` pass through `opts` |
| Child start/stop order under `:one_for_all`, and the coalescer starting first and stopping last | plug-in children are listed in today's order; supervision test asserts it |
| Boot failure for Postgres latest values with a non-Postgres record archive | same check, same message, in the telemetry plug-in's `compose/2` |
| Events, facts and metrics names | strings and atoms, not module names; `Facts` structs unchanged (`ProcessingResultsPersisted.telemetry_samples` keeps its key) |
| COP-1 checkpoints on disk | no change to family key, descriptor, state shape or documents |

## 8. Risks

- **R1 Composition and test fan-out.** `Data.Composition` and `Persistence.policy/4` are built by many test files and by
  `dev/` runners (`ingress-benchmark`, `cadence.scale.run`, `cadence.profile`). Mitigation: `compose/2` reads the
  same option keys; the new `sinks:` key is built in one place; grep `telemetry_storage_policy|current_value_store_policy|history_store_policy`
  across `apps dev scripts` before the first commit.
- **R2 `Sample` rename touches 106 files in four apps and the root.** Mechanical through the move tool, but a merge
  with S1/S4 (which also touch Reads/Control files) may conflict by hunk. S3b should land before MS1; a
  manifest replay (`merge_assist.sh`) handles the rename part.
- **R3 Watermark sink.** The only change in observable ordering is that the watermark ETS merge now runs as its own
  step between storage's facts publish and `Observations`. Storage's `publish_observation_facts` used to run after
  the watermark merge; it now runs before it. The merge is in-memory and facts do not read watermarks, but a
  test asserting the sequence would show it: `telemetry/storage*_test.exs` and `source_watermarks/**` are in the
  list. If this proves visible, sink 1 can return a continuation to run before the publish; the implementer logs it.
- **R4 Engine compile cycles.** `Plugins` reads config at boot, never aliases a plug-in, so there is no compile
  dependency; the checker's `config inversion` stays 0 because all modules are in the Data layer for now.
- **R5 `runtime.ex` / `partition_owner.ex` size.** Both are already over the size pressure limit; new bodies go in
  internal modules, and nothing in S3 grows them by more than a few lines.
- **R6 Hidden string references** (`schema_map.tsv`, `docs/ci/credo-out-of-scope.txt`, `docs/*` mentions of
  `Data.Telemetry.Profiler`, golden terms): grep after each move (AGENT_GUIDE rule 3); no `term_to_binary` golden
  is known to hold these names.

## 9. Split

**Yes: S3a, S3b, S3c, run in that order in separate worktrees, each gate-green** (they all edit `cadence_data/runtime`,
so no parallelism among them).

| Node | Scope | Size | Depends |
|---|---|---|---|
| S3a | Plugin behaviour and `Plugins`, `BuiltIns`, registry from config, UplinkGateway move + commanding plug-in, `Data.Contacts` fold + contracts move, area-map edits | M | AM1 |
| S3b | `Sample` and `Profiler` moves, `OutputSink`, `Sinks`, three sinks, `WatermarkCoalescer` move, children/retention/composition through plug-ins | L | S3a |
| S3c | `Data.SemanticRuntime` re-home, monitoring-seed and current-value-seed through sinks, `GenerationObserver` hook, area-map and schema-map edits | M | S3b |

S3a alone removes 1 of the 10 mission_runtime -> telemetry edges, the registry hard-coding, the Contacts <->
Runtime cycle and the `uplink_gateway` residence; it is worth landing even if S3b is deferred.

## 10. Decisions needed

- **D1 Split.** Approve S3a/S3b/S3c as three nodes (renumber DAG rows 05 -> 05a/b/c).
- **D2 Semantic runtime is the engine's** (section 5): re-home `Data.Semantics.{Store,Snapshot,Terms,Carry,Writer,CachedPlan,HeadRow}`
  into a new mission_runtime feature `Data.SemanticRuntime`, rather than invert the partition owner's semantic
  stage. Alternative: a `Stage` behaviour over the owner's state (larger, replay-sensitive; not recommended).
- **D3 COP-1 residue** in `ProtocolCheckpoint`, `UplinkSessions.clcw_report` and the TCP adapter stays in the
  engine for now (section 2). Alternative: three generic `TransportExtension` callbacks in S3a (adds risk to
  checkpoint documents).
- **D4 `Sample` and `Profiler` into the engine** (3.5, 3.6). Alternative for `Sample`: leave it in Telemetry and
  have the checker exempt `Contracts` from the cross-area rule for `mission_runtime` (changes AM1's rules, so not
  recommended; ADR section 2 says the engine "names no other area").

## 11. Decisions this node will log if approved

DEC-S3-1 plug-in manifest is a config list, order = sink order. DEC-S3-2 alarm episodes stay inside the observation
transaction (the sink owns it). DEC-S3-3 `Sample` and `Profiler` are engine contracts. DEC-S3-4 semantic-runtime
state is the engine's; the observation store is telemetry's. DEC-S3-5 COP-1: gateway is Commanding's, the
checkpoint machinery the engine's. DEC-S3-6 generation observers are a Control-side registered hook.
