# TS Test homes
Status: DONE
## What changed
- Every test file and support module sits in the folder of its home app, the lowest app that can compile it: `test/cadence/<home>/`, `test/support/<home>/`, `plane_test/<layer>/` (DEC-TS-1). Root-app tests are in `test/cadence/root/`; the old `integration/` folder is split by home (`<home>/integration/`). 223 test files and 92 support modules moved (`planes/scripts/TS/moves.tsv`, replayable with `plan_moves.py` logic; plain `git mv`, because no module name changed). Paths built from `__DIR__` were rewritten for the new depth.
- `planes/scripts/TS/check_homes.exs` (run in `apps/cadence`, `MIX_ENV=test mix run --no-start`): compiles every test file with a tracer, reads support modules from the compile manifest, joins the homes of every referenced module. Findings: too_low, too_high, unplaced, uncompiled; `--tsv`, `--explain`, `--why`. Result: `homes violations: 0`, one pin.
- Cases split (DEC-TS-2): `DataCase` is Platform's and has no plane mode; `ensure_cadence_started!` became `ensure_started!` (the project under test). `RuntimeCase`, `ConfigCase`, `ProcessDataCase`, `RuntimeTestSupport` are Data's; new `ControlRuntimeTestSupport` adds Control's missions and settlers, passed as `support:` by the 122 Control, Reads and root tests that use a case.
- `BootIsolation`, `runtime_layers:` and `RuntimeCase layers:` deleted; `plane_test/<layer>/boot_test.exs` is the per-layer boot check (hand-started supervisors, application down).
- Rewrites against ports: `ExtensionPorts.registered_algorithms/adapter_policy` for 22 tests and `TelemetryDecomFixtures`; `LayerJobRunner.for_layer/1` replaces `RootComposition.job_runner()` in 10 layer tests and `GroupReleaseFixtures`; `MissionModelBuilders` (pure) takes `compile_empty_model`/`command_id!` out of `MissionModelFixtures`; `NotRunning.assert_not_running/1` names higher modules as strings in `plane_test`. `RelayMissionFixture`, `UplinkSessionFixture`, `SessionTestSupport` end at control, data and data (they no longer need the root).
- Root `mix.exs`: `test.root`, the data plane list without the TLS test (now an ordinary Data test), comment. `docs/developer-architecture-guide.md` 1.1a rewritten.
- `git diff --shortstat planes/integration...HEAD`: 392 files changed, 1370 insertions(+), 623 deletions(-) (before this report).
## Findings fixed
- Test homes: 0 violations (too_low 0, too_high 0, unplaced 0, uncompiled 0). The scan lower bound of S0 (244 files) became 223 moved test files, because `BootIsolation` is gone and `ExtensionCatalog`/`RootComposition` uses were replaced by ports.
## Re-homed files
Counts, tests (845 incl. 20 `plane_test`) / support (93): platform 52 / 24, management 102 / 11, data 157 / 21, control 194 / 19, reads 331 / 18, root 9 / 0.
Root tests: `root_composition_test`, `jobs_test`, `jobs_recovery_test`, `root_lifecycle_test`, `extension_ports_test`, `registry_test` (the extension catalog), `cadence_extensions_check_test`, `scale_sampler_test` (the `scale.run` task), `byo_questdb_test` (smoke). Mix task tests follow S0 2.3's table (`questdb.migrate` to data, `managed_questdb_provision` to control); DEC-TS-4.
## Gate
`planes/gate backend`: every step exit 0 (format, compile --force -W, credo --strict, workspace.check, extensions, architecture check 0, dev scripts, test files compile in every project).
## Targeted tests
One at a time, Postgres at 6 connections: `mix test.platform` 331 + plane 1; `test.planes` (platform 1, management 5, data 37, control 2, reads 2); `test.management` 595; `test.data` 772/773; `test.root` 57; `test.control` 1109/1110; `test.reads` 1945 + plane 2. The two failures are flakes that passed alone (BUG-ORCH-1). Simulator loopback file (2) and two web files (4) passed; web and simulator test files compile (gate).
## Out-of-scope edits
- `cadence_web` `ConnCase` calls `ensure_started!` and `ControlRuntimeTestSupport`; one simulator and three web test files untouched except aliases (`MissionModelBuilders` in the loopback test).
## Bugs logged
- BUG-ORCH-1 extended (RevisionHistoryTest buffers, MonitoringPlanCacheTest message wait).
## Decisions logged
DEC-TS-1 to DEC-TS-4.
## Follow-ups / notes for downstream nodes
- Extraction: `git mv` of `test/cadence/<home>`, `test/support/<home>`, `plane_test/<layer>`; re-run `check_homes.exs` (its folder rule then means "the app's own `test/`"). A test whose folder is `test/cadence/<home>/<other layer>/` tests an `<other layer>` module from the `<home>` app.
- AP..AR: the config namespace pass must also change `LayerJobRunner` (`:<layer>_job_handlers`) and drop `CADENCE_TEST_PLANE` from `test_helper.exs` once `plane_test` files become the apps' own no-start files; `plane_test/<layer>/boot_test.exs` turns into `Application.started_applications/0`. `DataCase.ensure_started!` already follows the project app.
- `SessionTestSupport.install_default_policy!` replaces a child of `Cadence.Supervisor`; AD changes it to the Data app's supervisor.
- Tests the extraction can still lower: those whose only high need is an expensive fixture (`MissionModelFixtures` 18 files, `CommandGroupFixtures` 17, `IngressTestSupport` 22, `ActivationFixtures` 12): splitting a pure part per fixture (as `MissionModelBuilders`) lowers more files.
- Moves were not through `move.exs` (no module renamed); `plan_moves.py` is the record.
