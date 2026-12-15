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
