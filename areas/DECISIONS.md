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

## DEC-S4-1: the attention contract lives in `Cadence.Platform.Attention`
- Context: Reads has no authority, so an action must run in the owning plane feature; Attention may depend only on Platform.
- Options: contract in Reads, in Control, in a new app now. Choice: Platform (area map `{:attention, :platform}`); E2 moves it to the Attention app as `Cadence.Attention`.
- Consequence: any area implements `Contracts.Source` (read side) and `Contracts.Actor` (act side); the root lists them under `:attention_sources`, `:attention_actors`, `:attention_directory`.

## DEC-S4-2: two behaviours, generic `act`
- `Attention.act/6` resolves the source, authorizes `:operate_mission`, finds the issue as it was (`Source.issue/2`), has the registered actor write and the source build the answer (`outcome/4`, `error/3`). Reads writes nothing; web names no source.

## DEC-S4-3: the console wire shape is preserved (Option A)
- The per-kind keys stay in `ActionQueueJSON`, taken from `issue.fields`; the attention routes, bodies and errors are unchanged. Option B (nested `detail`, about 12k lines of `features/now`) is a follow-up. `actions` per item is added in S4b.

## DEC-S4-4: sources by owning area
- ingress_backpressure, archive_quarantine, listener_refusal, job_outcome_unknown and station issues are `contacts` (they name the pass; Mission runtime may depend only on Platform and Telemetry not on Contacts); setup is `workspace`. The rest follow `S4-design.md` section 4. The generic builders `Reads.AttentionIssue` / `AttentionObject` sit in `contacts` until S4b and E2.

## DEC-S4-5: a load derives its counts from the issues
- `Attention.load` no longer asks every source for counts (nothing read them); `Attention.counts/2` stays the cheap `/counts` path with `superseded_by/0` for the hidden runtime count.

## DEC-S4-6: `Directory` stands in for the fleet directory
- `Reads.AttentionDirectory` names spacecraft (id, name, scid) in one batched read; S6 repoints `:attention_directory` at the fleet directory.
