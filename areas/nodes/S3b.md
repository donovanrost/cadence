# S3b Runtime plug-ins: Sample/Profiler moves, output sinks, composition
Status: DONE

## What changed
- Moves (move tool, manifests `areas/scripts/S3b/moves.txt`, one commit each, pure renames):
  `Data.Telemetry.Contracts.Sample` -> `Data.Runtime.Contracts.Sample` (119 files), `Data.Telemetry.Profiler` -> `Data.Ingress.Profiler` (23), `Data.Telemetry.Storage.WatermarkCoalescer` -> `Data.SourceWatermarks.WatermarkCoalescer` (7). No string-literal changes; `docs/ci/credo-out-of-scope.txt` held no path.
- `Data.Runtime.Contracts.OutputSink` (new behaviour: `init/1`, `accepts?/1`, `annotate/1`, `persist/4`, `publish/3`, `hot_path?/1`, `record_hot_path/3`) and `Data.Runtime.Sinks` (engine side: `init_all`, `accepts?`, `annotate_all`, `persist_all`, `hot_path?`, `record_hot_path`, `state`). `Contracts.Plugin` gained `compose/2`, `output_sinks/0`, `children/2`, `retention_rules/0`; `Plugins` gained `compose_all/2`, `sinks/0`, `children/2`, `retention_rules/0`.
- Three sinks, in `config :cadence_data, :runtime_plugins` order: `Data.Telemetry.Runtime.OutputSink` (storage, current values, hot path, facts), `Data.SourceWatermarks.Runtime.OutputSink` (watermark merge), `Data.Semantics.Runtime.OutputSink` (`Observations.persist_many/1`, `AlarmRules` annotation); plug-ins `Data.SourceWatermarks.Runtime.Plugin`, `Data.Semantics.Runtime.Plugin`; the telemetry plug-in now composes the telemetry policies, starts RuntimeHealth/FactConsumer/stores/writer and the QuestDB retention job, and names `ObservationIdentityStates.Retention`.
- Engine: `Persistence` no longer names `Storage`, `Observations` or `AlarmRules` (policy key `:sinks`; `telemetry_samples/2` accepts what some sink accepts; timer path annotates then persists through the sinks); `ProviderIngressExecutor` and `IngressPersistenceProjector` use `persistence_policy.sinks` for the hot path (their `current_value_store_policy`/`telemetry_storage_policy` options and `PathCoordinator`'s are gone); `PartitionOwner` annotates through the sinks; `Runtime.Supervisor`, `Data.Supervisor` and `Data.Composition` start and compose through plug-ins (`Composition.plugins`, `plugin_policy/2`, `:node`/`:observers`/`:backends`/`:maintenance` groups; retention rules = engine's plus plug-ins').
- `Storage`: `write_prepared_results/3` and `publish_written/3` (the sink's halves); `persist_prepared_results/3` and `persist_samples/3` keep the whole write path for callers with no sinks. `flush_source_watermark(s)` left `Storage` and `Data.Telemetry` for `SourceWatermarks.flush_key/1`, `flush_mission/1` (callers in Control and Reads changed); `SourceWatermarks.observe_many/2` added.
- `Data.Telemetry.composed_policies/1` gives the Reads and root compositions the telemetry policies.
- Tests: new `runtime/sinks_test.exs` (order, publish after all persists, failure stops the chain, unsupported output before any write, annotate, hot path, configured sink order) and `runtime/output_sinks_order_test.exs` (real telemetry and watermark sinks, a probe after them sees the merged watermark before any publish); `persistence_policy_test` rebuilt on `Composition`; test construction lines changed in 14 files (see DEC-S3-5).
- `git diff --shortstat areas/integration...HEAD`: see the final message.

## Area findings
`166 cross-area edges, 7 role edges, 1 cycle, 0 unmapped` (after S3a) -> `159 cross-area edges, 3 role edges, 1 cycle, 0 unmapped`.
Removed: `mission_runtime -> data_connections` (`Data.Supervisor -> SourceWatermarks`); the `Data.Runtime -> Data.Telemetry` pairs for Persistence, Composition, Supervisor, Ingress, IngressJournal, Replay and the executors (one `Data.Runtime -> Data.Telemetry` edge remains: `PartitionOwner.CurrentValueSeed`, 3 references, S3c); `Control.Commanding -> Data.Telemetry` via `Sample`; role edges `Data.Runtime -> Data.Telemetry` (now only the seed). Remaining in the neighbourhood: `Data.Runtime -> Data.Semantics` (5 files: owner, plan cache, snapshots, monitoring seed; S3c), `Control.Missions -> Data.Semantics` (S3c), role edge `Data.Telemetry -> Data.SourceWatermarks` (`Storage`'s no-sink write path, DEC-S3-6).

## Behaviour
- Order in the engine: canonical archive -> sinks persist (telemetry write, identity states, current values; watermark merge; `Observations.persist_many`, where the alarm episodes are steps of its one transaction, untouched) -> sinks publish -> `ProcessingResultsPersisted`. `{:unsupported_output, o}` is still returned from `prepare_processing_results`, before any write. The hot path records current values under the same profiler component and trace stage, gated by the same `hot_path_safe?`.
- Deliberate change (DEC-S3-4): the observation facts are published after `Observations.persist_many` instead of before it, and a multi-mission batch writes all groups before announcing. The watermark merge still precedes the publish (pinned by two tests). Tests that watch the facts (fact_publication_isolation, storage_test) pass unchanged.
- Everything else (envelopes, facts, error shapes, child order, boot error text) is unchanged; verified by the targeted suites below.

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: see the final message (green before the last commit; credo --strict exit 0; architecture check 0 on every blocking count).

## Targeted tests
cadence_data: `runtime/` (all, incl. new sink tests, executor, projector, partition owner, supervision, path journal isolation), `telemetry/`, `source_watermarks/`, `semantics/`, `alarms/`, `boot_test`, `retention_test`, `capabilities/`, `capability/`, `commanding/`, `ingress/`, `ingress_journal/`, `provider_adapters/`, `replay/`, `telemetry_query_test`, plane suite `CADENCE_TEST_PLANE=data` (15): pass. cadence_control: `platform/persistence`, `fact_publication_isolation`, `data/runtime`, `data/telemetry`, `data/replay_test`, process namespace tests (183 incl. the persistence ones fixed after the helper change): pass. cadence_reads: `data/`, `telemetry_test`, `dashboards`, `composition_reads_test`, `contacts`, `fleet_status_database_test` (822): pass. root: `root_composition_test`, `root_lifecycle_test`, `extension_ports_test`: pass. One unrelated timing flake once (`packet_definition_cache_test:140`), green on rerun.

## Out-of-scope edits
- Reads: `reads/composition.ex` (reads the telemetry policies through `Data.Telemetry.composed_policies/1`), `reads/data_sources.ex` (flush through `SourceWatermarks`). Control: `contacts/contact_settler.ex` (same flush). Root: `root_composition.ex`. Smallest changes to keep the build; S4 may touch the Reads files.

## Bugs logged
None.

## Decisions logged
DEC-S3-4 (persist then publish), DEC-S3-5 (sink states in the policy; compositions hold plug-in policies), DEC-S3-6 (`Storage` keeps the no-sink write path).

## Follow-ups / notes for downstream nodes
- S3c: `CurrentValueSeed` still reads the telemetry sink state (`Sinks.state(sinks, TelemetrySink)`) and `Storage.seed_current_values`; move it into the sink (`partition_started/2`). `MonitoringSeed` still calls `Observations.latest_states_in/3`. `Control.Missions` reconciler still calls `Semantics.retire_rules`. The `OutputSink` behaviour lacks the S3c callbacks (`partition_started/2`, `recovered_monitoring_states/4`) on purpose.
- `Storage.persist_samples/3` (QuestDB history store) and `persist_prepared_results/3` (tests only now) keep the whole write path; routing the history store through the sinks would remove the last `Data.Telemetry -> Data.SourceWatermarks` role edge and let `persist_prepared_results/3` go.
- `Persistence.configured_policy/0` is now `Composition.from_application().runtime_persistence_policy`.
- At E1 the `config :cadence_data, :runtime_plugins` key moves to the root block (port line in `Plugin`'s moduledoc, as S3a noted).
- A manifest replay: `areas/scripts/S3b/moves.txt` lists the three rules; the moves were done one per commit (`moves-1-sample.txt`, `moves-2-profiler.txt`, `moves-3-coalescer.txt`).
