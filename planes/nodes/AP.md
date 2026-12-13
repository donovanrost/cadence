# AP Extract `cadence_platform`
Status: DONE
## What changed
- New app `apps/cadence_platform` (`mod: Cadence.Platform.Application`, `layer: :platform`): all of `Cadence.Platform.*`, `priv/repo/platform` (baseline unchanged), 45 test files and 23 support modules, the boot check, the Mix tasks `cadence.db.migrate` and `cadence.architecture.check` (DEC-AP-1). Directory moves are in `planes/scripts/AP/paths.txt`; moves are the first commit, wiring and fixes the second.
- Deps: `cadence_boundary` + hex only; `cadence_catalog`, `cadence_flight_types`, `cadence_semantics` as `only: :test` for test fixtures (DEC-AP-4). `MIX_ENV=dev mix compile --warnings-as-errors` in the app passes: no Platform module references a higher layer (no stage 1 edge was missed). `cadence`, `cadence_web` and `cadence_simulator` (test only) depend on it.
- Boot: the app starts repo tracing and `Platform.Supervisor`; the root no longer starts it. Drain, retention rules and the environment-admin reconcile stay in `Cadence.Application` (DEC-AP-2).
- Config: key table `planes/scripts/AP/config_keys.tsv`, rewriter `rewrite_config.py` (53 files). Platform keys are `config :cadence_platform`; the app has its own `config/{config,dev,test,runtime}.exs`; `apps/cadence` imports it; composition values (`extension_ports`, `derived_point_catalog`, `operational_event_vocabularies`) stay set in `apps/cadence/config/config.exs`. Dynamic-key test helpers fixed by hand (7 files). `grep '(:cadence,' apps/cadence_platform`: 0.
- Test databases: `cadence_test_platform_<p>` and `cadence_test_full_<p>`; `config/test_partition.exs` shared by every `runtime.exs` via `Config.Reader` (DEC-AP-3).
- Wiring: root `mix.exs` (`@child_apps`, `test.platform` runs the app's own suite, `test.planes` runs its boot test), `.workspace.exs` (`platform` tag), `planes/gate` project loop, CI (Platform suite step, scale filters, comments), `.dockerignore`, chaos Dockerfile, dev reloadable apps, `Repo.migration_paths/0` over the apps present, checker (`CompiledGraph`, `DependencyBoundary`, app-aware `ConfigInversion`, DEC-AP-6), `check_homes.exs` (runs per app).
- `git diff --shortstat planes/integration...HEAD`: see the final message.
## Findings fixed
- Elixir 1.20 now reports a dead clause once `Platform` is a dependency: `Management.PlanningPolicies.PlanningPolicy.reject/5` matched `{:ok, policy}`, which `FleetPlanningPolicies.reject` never returns. Clause deleted.
## Re-homed files
- To the root (`test/cadence/root/platform`): six test files that need the composition or other layers' tables/sources (DEC-AP-5). `with_approval_required` to Management support, `LayerJobRunner` to root support, the `Data.Semantics.TestProbe` support module to Data (the peer-VM test finds it through `:cadence`'s module list).
## Gate
`planes/gate backend`: see below, final run.
## Targeted tests
`mix test` in `apps/cadence_platform`: 310 passed (boot test included). From `apps/cadence`, one at a time: `test.management` 595 + plane 5, `test.data` 773 + plane 37, `test.control` 1110 + plane 2, `test.reads` 1959/1960 (the `platform_names_test` source scan, fixed afterwards and re-run), `test.root` 83/86 (the runtime-guard file, fixed afterwards: 3 passed). Web `single_bookings` and `single_booking_api` (6), simulator `provider_delivery_tls_integration` (1). Test files of web and simulator compile (gate). `check_homes.exs`: 0 in both apps.
## Out-of-scope edits
- Management dead clause (above); 20 test files import `ActivationGovernanceFixtures`; plane boot tests of the four other layers start `:cadence_platform` as an application instead of `start_supervised!(Platform.Supervisor)`; `simulator`/`web` runtime and config keys rewritten.
## Bugs logged
None.
## Decisions logged
DEC-AP-1 to DEC-AP-7.
## Follow-ups / notes for downstream nodes
- Each extraction edits: `Repo.@layer_apps`, `CompiledGraph.@projects`, `.workspace.exs` tag, root `mix.exs` (`@app_layers`/`@plane_layers`, `child_path`), `config/test_partition.exs` (stack), `check_homes.exs` (run in the new app), its own `LayerJobRunner`, the `-p`-style CI step, `.dockerignore`, chaos Dockerfile, `reloadable_apps`.
- `mix test.planes`/`test.root` pass `CADENCE_TEST_PLANE` for the layers still in `apps/cadence`; `test_helper.exs` of the root keeps that switch until AZ.
- Landing: drop `cadence_test<N>` databases (names changed); `dev/stack reset` once.
- `Cadence.Platform.Application` could own the retention call for Platform's two rules once AD splits it.
