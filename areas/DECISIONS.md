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
