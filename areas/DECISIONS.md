# Area split decisions

Decisions made while executing [DAG.md](DAG.md) (format in [AGENT_GUIDE.md](AGENT_GUIDE.md)). The
decisions ADR-026 records are not repeated here. X2 moves this file to
`docs/architecture/area-split-decisions.md`.

## DEC-ORCH-1: extraction moves module and file together
- Context: ADR-026's sequence has phase 2 (namespace moves) and phase 3 (apps) as separate steps.
- Choice: one E node per area does both, moving `Cadence.<Layer>.<Feature>` straight to
  `Cadence.<Area>.<Feature>` in `apps/cadence_<area>`, upstream areas first.
- Consequence: every file moves once. The plane apps shrink with each extraction and E12 removes
  them. The checker's classification moves from module prefix to the area map in X0.

## DEC-ORCH-2: no CI and no push during the DAG
- Context: the user, 12-15: "All this will be merged into develop when the whole DAG is done."
- Choice: the milestones run full local suites and `scripts/gate all`. Nothing is pushed. After X2 the
  orchestrator merges `areas/integration` into local `develop`.

## DEC-AM1-1: the area map lives in `apps/cadence_platform/priv/architecture/area_map.exs`
- Context: the checker needs a checked-in map of `{area, role}` per feature.
- Choice: an Elixir data file (`%{"<Layer>.<Feature>" => {area, role}}`, the key is `Layer.feature_key/1`), read with
  `Code.eval_file` from the repo root by `Cadence.Platform.Architecture.AreaMap`. One line per feature, so it merges
  line by line. A `# planned:` comment marks the five Platform flight features.
- Consequence: a new feature needs its entry in the same commit (an unmapped feature, or an entry whose feature is
  gone, fails the check). X0 moves classification from the module prefix to this map; the file moves with the check.

## DEC-AM1-2: the areas counts are their own summary line, edges are feature pairs, roles are never deduplicated
- Context: `scripts/gate` fails when any number after `dependency boundaries:` on that line is non-zero, so counts
  appended to that line would fail the gate while the findings are informational.
- Choice: `Architecture areas: N cross-area edges, N role edges, N cycles, N unmapped features.` is printed on the
  line after the boundaries line. One finding per (source feature, sink feature), with the number of referencing
  file pairs as its weight. Details:
  - any area may reference `attention`'s top module and `Contracts`; a module `Cadence.<Layer>.<Feature>.Runtime.*`
    (a runtime plug-in) may reference `mission_runtime`;
  - the three role rules apply to every cross-feature edge, so an edge can be both a cross-area and a role finding;
  - a `runtime` feature may reference a `runtime` feature of its own area (sibling plug-ins in one `Runtime`
    namespace), which the DAG text does not say; every other target must be `mission_runtime`, `platform` or a
    `Contracts` module;
  - cycles are the strongly connected components of all cross-area edges (including those into `platform`).
- Consequence: `--areas-strict` (AZ) makes cross-area, role and cycle findings fail. AZ may want to extend the plug-in
  rule to the `Cadence.<Area>.Runtime.*` namespace once the areas exist (phase 2).

## DEC-AM1-3: judgement calls in the area map
- Context: `research/assignment.tsv` is provisional; every feature was re-read against ADR-026 section 1. 155 of the
  340 changed (12 of them only the rename `data_sources` to `data_connections`). The report lists the calls.
- Choice and consequence: see `areas/nodes/AM1.md`, "Judgement calls". They only decide where a feature's findings
  show up; each moves with one line of the map.

## DEC-ORCH-3: AM1 review
- The area counts print on their own line (`Architecture areas: …`), so the gate's
  `boundaries:` parse stays blocking-only. Accepted.
- A runtime feature may reference a runtime feature of its own area (sibling plug-ins). Accepted;
  AZ updates the plug-in module pattern to `Cadence.<Area>.Runtime.*`.
- The layer wiring modules (Application, Supervisor, Composition) go to X0. Monitoring authored layer
  versus models goes to S1.

## DEC-ORCH-4: S4 design review
- The contract lives in `Cadence.Platform.Attention` for now (generic, no flight logic). E2 extracts
  it to the Attention app.
- Read side: the `Reads.*Attention` sources. Act side: Actors in the owning plane features.
- The wire shape is preserved and gains a per-item `actions` field (Option A). Option B, a `detail`
  nesting, is a follow-up.
- Split: S4 (S4a: contract, sources, actors) then S4b (queue kinds, ActionQueue deletion, console).
- Area calls: the ingest-side sources and job-outcome sources go to contacts; setup goes to
  workspace.
- Issue flags `acknowledged?` and `lead?` are accepted.
- The action-queue request is measured at 127 queries (about 103 after S4), above the 50 budget. That
  meets ADR-026 §5's trigger for the projection. Logged as BUG-S4-1 for after the DAG, not built
  now.

## DEC-ORCH-5: S1 design review
- `ActivationParticipant` lives in `Management.Configuration.Contracts`, with a registry wired from
  the root config. It replaces `:configuration_kinds`, `:config_users`, `:spacecraft_traffic` and
  `:scid_sharing`.
- These callback changes are approved because they keep behaviour identical: staged `on_apply/5`,
  `after_activation` at `:committed` and `:converged`, the assess mode in the delta, and `uses` as a
  map.
- The after-commit order stays strict: two registry calls around `after_commit_kinds`.
- DEC-S1-1: only the two monitoring kinds move to `Control.Monitoring` (telemetry). The monitoring
  generation and the authored layer stay for now, and X0 decides their final area.
- Split: S1 (S1a: framework plus commanding), then S1b (contacts and ground network) and S1c
  (telemetry), in parallel.

## DEC-ORCH-6: S3 design review
- A plug-in manifest (`Contracts.Plugin`, one per feature, listed in `config :cadence_data,
  :runtime_plugins`). The engine's own families go through `BuiltIns`.
- Output sinks: telemetry storage, then source watermarks, then semantic observations. Alarm episodes
  stay in the observation transaction.
- The watermark merge keeps running before storage's observation-facts publish, as today; the sink
  contract gets the hook ordering it needs.
- `Sample` → `Data.Runtime.Contracts.Sample` and `Profiler` → `Data.Ingress.Profiler`: the engine
  owns its output type.
- The semantic-runtime state moves into the engine as `Data.SemanticRuntime`. `Observations` and
  `Alarms` stay in telemetry.
- The COP-1 code left in `ProtocolCheckpoint`, `UplinkSessions` and the TCP adapter stays for now;
  it is tied to ADR-026's COP-1 follow-up.
- Split: S3 (S3a), then S3b, then S3c.

## DEC-S3-1: the runtime plug-in manifest is a config list; its order is the contribution order
- Context: ADR-026 S3, the capability registry was a literal map in `Data.Capabilities.Registry`.
- Choice: `config :cadence_data, :runtime_plugins, [modules]` in `cadence_data/config/layer.exs` (like `job_handlers`); each module implements `Cadence.Data.Runtime.Contracts.Plugin` (S3a: `families/0`). `Cadence.Data.Runtime.Plugins` reads and validates it; a family key provided twice raises. `Registry.default/0` returns `Plugins.families/0`. The engine's own families are the `Cadence.Data.Capabilities.BuiltIns` plug-in.
- Consequence: S3b adds sink, children, retention and compose callbacks to the same behaviour. At E1 the key moves to the root's composition block and needs the DEC-SP-4 port line.

## DEC-S3-2: COP-1: the gateway is Commanding's, the checkpoint machinery the engine's
- Context: ADR-026 open question "is COP-1 Commanding's or the runtime's protocol".
- Choice: `UplinkGateway` (+ `Checkpoint`) is `Cadence.Data.Commanding.Runtime.UplinkGateway`, provided by `Cadence.Data.Commanding.Runtime.Plugin`. `ProtocolCheckpoint`, `UplinkSessions.clcw_report` and the TCP adapter's CLCW ingest keep their COP-1 knowledge for now (D3); they name only the CCSDS package, so the checker does not see them.
- Consequence: a later node may add generic `TransportExtension` callbacks (`automatic_checkpoint?/1`, `checkpoint_timer_keys/1`, a term codec); checkpoint documents are versioned (`cop1_fop_v1`), so it is behaviour-sensitive.

## DEC-S3-3: Data.Contacts is gone; its API is Data.Runtime and Data.IngressJournal
- Choice: contracts to `Data.Runtime.Contracts`; lifecycle calls use the existing `Data.Runtime.*_realized_contact*`; new `Data.Runtime.{contact_backlog, contact_incomplete_at_end, contact_scid_checks, listener_refusals}` (bodies in `Runtime.ContactApi`); the journal-disk functions are `Data.IngressJournal.{enabled?, journaled_stream_ids, volume, stored_streams, open?, stored_stream_drain, reclaim_stored_stream}`.
- Consequence: the `Data.Contacts` area-map entry is removed.

## DEC-S3-4: output sinks persist in plug-in order, then publish after all of them (S3b)
- Context: DEC-ORCH-6: the watermark merge must keep running before storage's observation-facts publish.
- Choice: `OutputSink.persist/4` runs for every sink in plug-in order (telemetry storage, source watermarks, semantic observations); only then `publish/3` runs for every sink in the same order. The telemetry sink's `persist/4` writes the history, identity states and current values and hands the watermark attributes on (`persisted[:source_watermarks]`); the watermark sink merges them; the telemetry sink's `publish/3` announces `ObservationsCommitted`.
- Consequence: one observable change. The facts used to be published before `Observations.persist_many`; they are now published after it, so a batch that fails in Observations announces nothing (it used to announce and then retry). Facts still follow the watermark merge. A multi-mission batch writes every mission group before it announces any (the groups used to write and announce one after the other). Pinned by `runtime/sinks_test.exs` and `runtime/output_sinks_order_test.exs`.

## DEC-S3-5: the sink states live in the persistence policy; Data.Composition holds plug-in policies (S3b)
- Choice: `Persistence.policy/4` takes `sinks :: [{module, state}]` (key `:sinks`) instead of the telemetry storage policy. `Data.Composition` loses its telemetry policy fields and gains `plugins :: [{plugin, policy}]` (`Composition.plugin_policy/2`); each plug-in's `compose/2` reads the option keys tests already pass. `Data.Telemetry.composed_policies/1` hands the telemetry ones to the Reads and root compositions. The executor and projector take `:persistence_policy` only (no `:current_value_store_policy`/`:telemetry_storage_policy`).
- Consequence: tests that built an executor, projector or persistence policy with the telemetry policies build the policy with `TelemetryPersistencePolicies.persistence/4` (test support) or `Composition`.

## DEC-S3-6: Storage keeps its whole write path for callers with no sinks (S3b)
- Choice: `Storage.persist_prepared_results/3` and `persist_samples/3` (the QuestDB history store's path) still write, merge watermarks and announce in one call, over the same `write_prepared_results/3` and `publish_written/3` the sink uses. `Storage` therefore still references `SourceWatermarks` (one `Data.Telemetry -> Data.SourceWatermarks` role edge).
- Consequence: removing that edge needs the history store's write to go through the sinks (a later node).
