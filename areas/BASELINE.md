# Baseline at the base (develop 640fb087c + the ADR-026 commit)

Everything was green at the base, measured on 2026-12-13/15 in this session:
- `scripts/gate backend` passed at 4c62715aa (docs-only commits since). The architecture check
  reported 0 on every count.
- Full suites passed:
  - at 4c62715aa: control 1070, Reads 1962;
  - at d5e3821f3: platform 310, data 775, `cadence_boundary` 6;
  - at a2d54309d: web 900;
  - at 366ae2fe4 (MS3): management 590, root 137, simulator 217, ccsds 295, catalog 89, semantics 25,
    capabilities 7, sgp4 20, xtce 11.
- `GATE_ALL_TESTS=1 scripts/gate all` (31 steps) passed at b9206bbdc (X1 merge).

Known intermittent failures (in `docs/architecture/plane-split-decisions.md`, BUG-ORCH-1, still open):
- two unnamed `apps/cadence` tests;
- `ContactSettlementTest` "a TSDB outage across one contact's LOS…" (its 5 s bound) under heavy CPU
  load.
