# AM Extract `cadence_management`
Status: DONE
## What changed
- New app `apps/cadence_management`: a library application with no `mod:` (DEC-AM-1). It holds all of `Cadence.Management.*` (lib), `priv/repo/management`, the Management tests and support (incl. `ActivationGovernanceFixtures`, new `Cadence.Management.TestPorts`), the three no-start tests in `plane_test/management`, the dashboard fixtures, and the Mix tasks `cadence.config.framing_drift` and `cadence.dashboards.validate`. Directory moves: `planes/scripts/AM/paths.txt` (first commit, nothing else in it).
- Deps: `cadence_platform` plus the libraries and hex packages Data uses. `MIX_ENV=dev mix compile --warnings-as-errors` in the app passes on the first run: Management reaches no Data, Control or Reads module. `cadence`, `cadence_web` and `cadence_simulator` (test only) depend on it.
- Config: key table `planes/scripts/AM/config_keys.tsv` (20 keys), rewriter `rewrite_config.py` (65 files), `management_job_handlers` is `config :cadence_management, :job_handlers`. Import chain for siblings: DEC-AM-2 (`config/layer.exs` per layer; Data's `config.exs` was split the same way). `grep '(:cadence,' apps/cadence_management`: 0.
- Wiring: root `mix.exs` (`@app_layers`, `@plane_layers`, `test.management` runs the app suite then the no-start tests, `child_path`), `.workspace.exs` (`management` tag, boundary that excludes Data), `planes/gate` project loop, CI (Management suite step, lock/config path lists), `.dockerignore`, chaos Dockerfile, dev reloadable apps, `Repo.@layer_apps`, `CompiledGraph.@projects` (+ `compiled_graph_test` fixture), `config/test_partition.exs` (stack `management`, database `cadence_test_management_<p>`, no ingress-journal path), `check_homes` header, `Platform.ConfigKind` marker, docs path links.
- `git diff --shortstat planes/integration...HEAD`: see the final message.
## Findings fixed
- None: no wrong-way edge existed.
## Re-homed files
- `DecisionRecordRetentionTest` and `DevSeedGuardTest` move to the root (`test/cadence/root/management/`, pinned): they need Control's tables and modules (DEC-AM-4).
- `apps/cadence/test/fixtures/dashboards` moves to `apps/cadence_management/test/fixtures` (lowest user); Reads and Web paths follow.
## Gate
`planes/gate backend`, re-run on the final tree: all 21 steps exit 0 (format, compile --force -W every project, credo --strict, workspace.check, extensions, architecture 0, dev scripts, test files compile in every project). The first run failed `format.all` on lines the key rewrite made longer; formatted.

## Targeted tests
- `mix test` in `apps/cadence_management`: 588 passed; no-start `plane_test/management`: 4 passed. `apps/cadence_data`: 775 passed. `apps/cadence_platform`: 310 passed (after the `compiled_graph_test` fix).
- From the root, one at a time: `test.planes` (all pass: platform 2, data 2 + 36, management 4, control 2, reads 2), `test.control` 1110, `test.reads` 1960, `test.root` 95.
- Web `activation_request_api`, `catalog_api`, `config_api`, `dashboard_show_request_cost`, `dashboard_library`: 36 passed. Web and simulator test files compile (gate).
## Out-of-scope edits
- Root `RootComposition`, `LayerJobRunner`, `root_composition_test`, the vocabularies root test, the Control and Reads boot tests (exclude `:cadence_management` from the start list), web `runtime.exs`/`dev.exs`, the Control/Reads/Web tests that set a moved key, dashboard fixture paths in Reads and Web, `Platform.Repo.@layer_apps`, `CompiledGraph`, `compiled_graph_test`, `docs/` links to moved paths.
## Bugs logged
None.
## Decisions logged
DEC-AM-1 to DEC-AM-4.
## Follow-ups / notes for downstream nodes
- AC and AR: add their `config/layer.exs` and import Platform's `config.exs` once, then every layer's `layer.exs` below them (DEC-AM-2). Their keys follow `provider_confirmation_window_ms` and the Management keys to `:cadence_management`.
- Stale local databases: `cadence_test_management_<p>` is new.
- `LayerJobRunner` still serves the root tests of every layer; no Management test needs it.
- Docs prose that names `config :cadence, :<moved key>` was not rewritten (AZ's docs pass).
