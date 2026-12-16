# CI Per-area suites and CI
Status: DONE

## What changed
- `mix test.<area>` for all twelve area apps already came from `@area_apps` (X1); verified each runs that app's
  suite (counts below). `mix test.planes` kept (DEC-CI-1).
- `.github/workflows/ci.yml`: `test-core` steps for every area app run even when an earlier one failed
  (`id: setup`, `if: !cancelled() && setup succeeded`), with a comment justifying the grouping from measured
  timings; new `Test homes` step in `quality` (check_test_homes in the root and every area app).
- `scripts/gate backend`: the same test-homes step per app.
- Four `ground_network` tests carry `# planes:home ground_network` (they were `too_high`; DEC-CI-2).
- Dev reloadable apps (`apps/cadence_web/config/dev.exs`): added `cadence_attention`, `cadence_models`,
  `cadence_contributions`.
- `dev/chaos/Dockerfile`: copies `cadence_mission_runtime`, `cadence_attention`, `cadence_models`.
- Already correct, verified, no edit: `scripts/ci/run_scale_tests.py` (dry-run selection of `--only scale`:
  cadence, commanding, contact_planning, ground_network, telemetry, workspace; each carries a `:scale` test),
  the CI migration-version step (`last_baseline=20261217003811` equals DB's last baseline; no duplicates),
  `scale-tests.yml`/`scale-scorecard.yml` (no plane-app names).
- `git diff --shortstat areas/integration...HEAD`: see final message.

## Area findings
Not touched (no product code).

## Behaviour
No product code changed. YAML parsed (Ruby `YAML.load_file`; `actionlint` is not installed). CI cannot run here.

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: see the final message for the result.

## Targeted tests
`mix test.<area>` (compile included): platform 375 (48 s), mission_runtime 325 + 16 no-start (32 s), attention 19
(7 s), models 31 (6 s), fleet 312 + 1 (23 s), data_connections 55 (9 s), ground_network 359, 2 excluded (18 s;
rerun after the pins), contacts 341 + 2 (30 s), contact_planning 339, 2 excluded (33 s), telemetry 638, 6
excluded + 18 (33 s), commanding 458, 3 excluded + 4 (45 s), workspace 1188, 1 excluded + 1 (76 s).
`mix test.root` 556 passed (13 excluded). `mix test.planes` all pass. `check_test_homes` 0 in all 13 apps.

## Out-of-scope edits
The four test-file pin comments in ground_network.

## Bugs logged
None.

## Decisions logged
DEC-CI-1, DEC-CI-2.

## Follow-ups / notes for downstream nodes
- DOC: CLAUDE.md and `docs/ci/plan.md` still describe the old layer test aliases; `docs/ci/plan.md` row `test-core`.
- Selective CI by area is deferred (DEC-CI-1).
- The ingress-benchmark Dockerfile builds only the simulator and packages, so it needs no area apps.
