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

## DEC-S1-1: the authored layer and the monitoring generation stay with models and fleet
- Context: the DAG listed `MonitoringGeneration` with the monitoring kinds as moving to Telemetry, and asked whether
  `Management.AuthoredHead` and `AuthoredLayer` are Telemetry's authoring role.
- Options: (a) move the kinds and the generation to telemetry; (b) move only the two monitoring kinds.
- Choice (b), approved by the orchestrator for now. `AuthoredHead`, `AuthoredLayer`, `AuthoredVersions`,
  `MonitoringGeneration` and `at_head/3` stay where they are and stay mapped `models`/`fleet`: they are the
  version chain of mission-model compositions, and fleet's `Generation.at_head` and `Configuration.committed/1`
  call them in the generic apply, so moving them would add fleet to telemetry edges or two more callbacks.
- Consequence: S1c moves only `LimitDefinitionKind` and `MonitoringPolicyKind` (to `Control.Monitoring`); the
  monitoring kind calls `MonitoringGeneration.compositions_in_use/2` (telemetry to fleet, allowed). X0 decides
  their final area.

## DEC-S1-2: participant order is ground network, fleet, contacts, commanding, telemetry
- Context: the one global kinds list put `FramingCompatibility` (ground network) before `CatalogCompatibility`
  (fleet) among the HOLDs, and the entity kinds of three areas interleaved.
- Choice: the composition lists the participants in that order; a stable sort by phase (`:entity`, `:derived`,
  `:holds`) then gives the same finalize order and the same HOLD order as the list did. Pinned by
  `participants_order_test`.
- Consequence: a new participant is placed by the order of the HOLDs it must keep.

## DEC-S1-3: three after-activation stages, and the delta's endpoints
- Context: the strict after-commit order (contacts kick, the kinds' `after_commit`, commanding's settle, the runtime
  converge, the decom hook) needs a hook before and after `after_commit_kinds`.
- Choice: `after_activation/3` is called with `stage` `:committed`, `:announced` and `:converged` (a third stage
  beyond the design's two, as the orchestrator ruled "two registry calls around `after_commit_kinds`").
  `FleetDelta` changes also carry `display_name` (a hold names Name + SCID).
- Consequence: S1b's scheduler kick is `after_activation(:committed)`; S1c's decom hook is `:converged`.
