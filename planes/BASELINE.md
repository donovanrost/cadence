# Plane split: baseline

The full gate (`GATE_ALL_TESTS=1 planes/gate all`) on `planes/integration` at 7cf42cf0c (tree = develop e2f5de614), 2026-12-12: **22/22 green.**

- Architecture: 0 on every count (schema, cross-context row, reverse-context, reverse-plane, cross-plane internal, unclassified plane, unclassified context).
- Test-file compile warnings (existing; not counted against a node): apps/cadence 14, apps/cadence_web 1, packages/cadence_catalog 1, the rest 0.
- Every gate step is green at the base, so any red step is the node's.
