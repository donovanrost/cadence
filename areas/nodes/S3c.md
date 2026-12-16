# S3c Runtime: semantic-runtime re-home, seeds, generation hook
Status: DONE

## What changed
- Moves (move tool, manifests `areas/scripts/S3c/moves-1-semantic-runtime.txt`, `moves-2-current-value-seed.txt`, one pure-move commit each): `Data.Semantics.{Store,Snapshot,Terms,Carry,Writer,CachedPlan,HeadRow}` -> `Data.SemanticRuntime.*` (+ their tests, `TestProbe`); `Data.Runtime.PartitionOwner.CurrentValueSeed` -> `Data.Telemetry.Runtime.CurrentValueSeed`. Area map: `Data.SemanticRuntime` = mission_runtime/runtime. `schema_map.tsv` owner column followed the tool.
- Hand edits after the move: `Terms.runtime_modules/0` filters `Elixir.Cadence.Data.SemanticRuntime.` (a string the tool cannot see); `terms_test` builds the probe name from a string (no `term_to_binary` golden holds a moved name, so none re-encoded); the probe support file moved to `test/support/data/semantic_runtime/probe.ex`.
- `OutputSink` + `Sinks`: optional `partition_started/2` and `recovered_monitoring_states/4`. Telemetry sink: `partition_started` runs `CurrentValueSeed.start(policy, ctx)`. Semantics sink: `recovered_monitoring_states` is `Observations.latest_states_in/3` (same query). `PartitionOwner` calls `Sinks.partition_started/2` where it started the seed and passes `sinks` to `MonitoringSeed` (`maybe_seed/5`, `entries/3`). Owner option `:current_value_seed` is now `:partition_started`.
- `Control.Missions.Contracts.GenerationObserver` (`generation_applied/1`), `Control.Missions.GenerationObservers` (reads `config :cadence_control, :generation_observers`, in `layer.exs`), `Control.Alarms.GenerationObserver` (the retire-dropped-rules logic and `live_groups/3`, verbatim). The reconciler no longer aliases Semantics, MissionModels, ExtensionPorts or PlanDecoder.
- `git diff --shortstat areas/integration...HEAD`: 41 files changed, 451 insertions(+), 208 deletions(-) (before this report).

## Area findings
Base (S3b report) 159 cross-area edges, 3 role edges, 1 cycle, 0 unmapped -> now 105, 1, 1, 0 (the base also moved with S1c/S4b; the edges this node owns are all gone). Removed: `Data.Runtime -> Data.Semantics` (owner, plan cache, snapshots, monitoring seed), `Data.Runtime -> Data.Telemetry` (`CurrentValueSeed`), `Control.Missions -> Data.Semantics`, and the role edges `Data.Runtime -> Data.Telemetry/Semantics`. No `mission_runtime -> telemetry|data_connections` edge remains on the Data side. Left, not mine: role edge `Data.Telemetry -> Data.SourceWatermarks` (DEC-S3-6), `Control.Supervisor -> Control.DataSources`, the Control.Missions edges to fleet/contacts/ground_network/models.

## Behaviour
Replay equality and snapshot/carry encodings untouched (same code, new names; `Terms` still decodes `:safe`). The seeds run at the same points with the same inputs; the generation gate, the `:unknown` doubt rule and the warning log are verbatim in the observer. One difference: a runtime composed with no semantics sink seeds no monitoring state (the default composition has it).

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN (format, forced compile with warnings as errors, credo --strict, architecture check 0 new, test-file compiles all exit 0), run at b7ec9514; the report commit added only this file.

## Targeted tests
cadence_data: `runtime/`, `telemetry/`, `semantic_runtime/`, `semantics/`, `alarms/`, `capabilities/` (496 pass); `source_watermarks`, `capability`, `commanding`, `ingress`, `ingress_journal`, `replay`, `provider_adapters`, `boot_test`, `retention_test` (111 pass). cadence_control: `data/` and `missions/` (209 pass), including the new `generation_observers_test`, `rule_retired_compositions_test` (calls the observer's `live_groups/3`) and the monitoring replay e2e (option renamed). `current_value_seed_test` and `monitoring_seed_test` changed only in how they build the sink context / pass sinks.

## Out-of-scope edits
`docs/apogee/domain/recovery-from-archive.md` (module name).

## Bugs logged
None.

## Decisions logged
DEC-S3-7.

## Follow-ups / notes for downstream nodes
- `config :cadence_control, :generation_observers` and `config :cadence_data, :runtime_plugins` both move to the root composition block at E1.
- `Control.Missions` still reaches fleet/contacts/ground_network/models (S2/S5/S6 scope).
