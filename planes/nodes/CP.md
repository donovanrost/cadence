# CP Layer compositions
Status: DONE
## What changed
- Four new layer values, each in its own layer: `Cadence.Platform.Composition`, `Cadence.Data.Composition`, `Cadence.Control.Composition`, `Cadence.Reads.Composition` (`new!/1` without config, `from_application/1` from config). Field names are the old `RootComposition` ones; values from lower layers (`event_bus`, Data's namespace, session policy and telemetry policies) come in as options.
- `Platform.Supervisor`, `Data.Runtime.Supervisor`, `Control.Supervisor`, `Reads.Supervisor` and `Reads.Dashboards.Supervisor` take `composition: <layer value>` and no longer name `RootComposition`. Same children, order and strategies.
- `Cadence.RootComposition` is the aggregate `%{platform, data, control, reads}` (`new!/1`, `from_application/1`, plus `job_handlers/0` and `job_runner/0`). Only `Cadence.Application` uses it in `lib`.
- `Management.Supervisor` deleted; `Application` no longer starts it. `BootIsolation` has `management: []`, the management boot test asserts Management owns no supervisor, and the `Process.whereis(Cadence.Management.Supervisor) == nil` lines in plane tests are gone.
- Job handlers: `config/job_handlers.exs` deleted; `:management_job_handlers`, `:data_job_handlers`, `:control_job_handlers`, `:reads_job_handlers` in config, merged by `RootComposition.job_handlers/0`. `Jobs.Runner.default/0` and `run_job/1` deleted, `Jobs.Supervisor` requires `:runner`; 21 test call sites use `RootComposition.job_runner()`.
- Wrong-way config reads: new `Cadence.Data.Retention` owns the Data windows and replay horizon; `Platform.Retention.children/3` and `Sweeper` take `passed:` settings (`observation_days`); `ScaleSampler` takes `:journal` from `mix cadence.scale.run`, which reads it from the sampled node.
- Inversion keys: one commented block in `apps/cadence/config/config.exs`; `SessionQualification` carries the `Inversion (DEC-SP-4)` line (Data.Composition reads the key now that it is not exempt as `RootComposition`).
- Tests: `session_test_support.ex` builds `Data.Composition` directly (S0 edge 6); `root_composition_test`, `root_lifecycle_test`, `facts_test` read the layer fields; retention test split into platform and data; new tests for the layered build, the job handler merge and passed retention settings.
- `git diff --shortstat planes/integration...HEAD`: see the final message.
## Findings fixed
- 5 supervisors matching `%RootComposition{}` (S0 edges 1-5): each takes its own layer value.
- Platform.Retention reading `:telemetry_observation_retention` and `:ingress_journal`: Data computes them (`Data.Retention`), Platform is passed `observation_days`.
- ScaleSampler reading `:ingress_journal`: passed in by the runner.
- Data.Composition reading `:uplink_session_policy` (checker: config inversion): documented port line added.
## Re-homed files
- None. New `Data.Retention` holds functions that were in `Platform.Retention` (DEC-CP-3).
## Gate
`planes/gate backend`: every step exit 0 (format, compile --force -W, credo --strict, workspace.check, extensions, architecture check with 0 on every count and 0 composition references, test files compile in all projects).
## Targeted tests
`mix test.planes` (platform 1, management 5, data 49, control 2, reads 2), `test.platform` 509, `test.data` 1032, `test.control` 839, `test.reads` 1301, `test.management` 990 (all passed; one flaky run of `monitoring_plan_cache_test` failed once under `test.data` and passed alone and on the rerun), the five `RootComposition` files, retention and jobs tests, three web files and the simulator loopback file.
## Out-of-scope edits
- Test callers of the removed default runner in `cadence_web` (3 files) and `cadence_simulator` (1 file).
- `Platform.Jobs.Supervisor` requires `:runner` (was `Runner.default()`).
## Bugs logged
- None.
## Decisions logged
- DEC-CP-1 to DEC-CP-6.
## Follow-ups / notes for downstream nodes
- TS: the tests that call `RootComposition.job_runner()` / `job_handlers()` (about 14 files under data, control, management, reads, platform, web, simulator) belong in the root app; `session_test_support.ex` no longer needs the root.
- AD: Data's own root keeps `WatermarkCoalescer`, `SemanticSnapshotNotifier` and `ConnectionStateSupervisor` as `Application` siblings (DEC-CP-2); decide whether the app's `mod:` supervisor owns them. `Data.Runtime.Supervisor` was not renamed.
- AP/AD/AM/AC/AR: rename the four job handler keys to `config :cadence_<layer>, :job_handlers` and the `Data.Composition`/`Reads.Composition`/`Control.Composition`/`Platform.Composition` `Application.get_env(:cadence, ...)` reads to the layer's namespace.
- Docs still mention `Management.Supervisor` and the old RootComposition shape (`docs/architecture/management-control-data-plane-target.md`, `docs/multi-node-runtime-plan.md`, ADR-025 text); left as history.
- The root still reads `:telemetry_observation_retention`, `:telemetry_storage`, `:pass_prediction_maintenance`, `:ephemeris_upload_retries` and `:data_sources` itself in `Application` (root-owned until AZ).
