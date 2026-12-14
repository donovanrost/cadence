# AR Extract `cadence_reads`
Status: DONE
## What changed
- New app `apps/cadence_reads` (`mod: Cadence.Reads.Application`, `layer: :reads`): all of `Cadence.Reads.*` (lib), `priv/repo/reads` (baseline unchanged), the Reads tests and support, and the no-start `plane_test/reads`. Directory moves are `planes/scripts/AR/paths.txt` (first commit, nothing else in it). The Reads boot test is now an ordinary test of the app (`test/cadence/reads/boot_test.exs`).
- Deps: `cadence_platform`, `cadence_management`, `cadence_control`, `cadence_data` and the libraries (plus `sgp4`, `req`). `MIX_ENV=dev mix compile --warnings-as-errors` in the app passed on the first run: Reads reaches neither the root nor the web.
- Boot (DEC-AR-1): `Cadence.Reads.Application` starts `Cadence.Reads.ApplicationSupervisor`: `DurableReceiptCache`, `RevisionPlans`, `PointParameters`, `Reads.Supervisor`, `Reads.Dashboards.Supervisor`, in the order the root started them. The root's `Cadence.Application` starts no Reads child.
- Config (DEC-AR-2): key table `planes/scripts/AR/config_keys.tsv` (13 keys), rewriter `rewrite_config.py` (21 files), `reads_job_handlers` is `config :cadence_reads, :job_handlers`, the source-adapter policy (`data_source_adapters`) moved into Reads' `layer.exs` (the root's `ExtensionCatalog` compile-reads it from `:cadence_reads`). `ephemeris_pairs`, `provider_delivery_generations`, `derived_point_catalog` stay in the root's composition block under their reader's namespace. `config/{config,layer,test,runtime}.exs` follow DEC-AM-2; the root imports Reads' `layer.exs` after Control's. `grep '(:cadence,' apps/cadence_reads`: nothing left.
- Wiring: root `mix.exs` (`@app_layers` holds every layer, `@plane_layers` is gone, `test.reads` runs the app suite then the no-start test, `@child_apps`, `child_path`), `.workspace.exs` (`reads` tag, `reads_boundaries`, domain and application may use it), `planes/gate`, CI (Reads suite step, config/lock path lists, the QuestDB and journal-off jobs loop over control, reads and the root), `.dockerignore`, chaos Dockerfile, dev reloadable apps, `Repo.@layer_apps`, `CompiledGraph.@projects` (+ fixture), `config/test_partition.exs` (stack `reads`, database `cadence_test_reads_<p>`), `check_homes` header, `LayerJobRunner`, `RootComposition`, `cadence`, `cadence_web` and `cadence_simulator` mix deps, docs path links.
- `git diff --shortstat planes/integration...HEAD`: see the final message.
## Findings fixed
- None: no wrong-way edge existed.
## Re-homed files
- `Cadence.Management.TestPorts` (AM's leftover) and the new `Cadence.Reads.TestPorts` are pinned (`# planes:home management|reads`): the files need only a lower app but are their layer's double (DEC-AR-3). `check_homes` reports 0 in platform, data, management, control, reads and cadence.
- `plane_supervision_test` stays a Reads test; it now asserts Reads' two supervisors under `Cadence.Reads.ApplicationSupervisor`.
## Gate
`planes/gate backend`, re-run on the final tree: all 23 steps exit 0 (format, compile --force -W every project, credo --strict, workspace.check, extensions, architecture 0 on every count, dev scripts, test files compile in every project).
## Targeted tests
- `mix test` per app: `cadence_reads` 1962 passed (10 excluded: `:questdb`, `:scale`); `cadence_control` 1070; `cadence_management` 588; `cadence_data` 775; `cadence_platform` 310.
- From the root, one at a time: `test.planes` (platform 2, data 2 + 36, management 2 + 4, control 2 + 1, reads 2 + 1), `test.root` 137.
- Web console API sample (attention, dashboards, directory, channel, fleet, passes, telemetry latest/point/source, spacecraft passes, dashboard request cost): 63 passed. Web and simulator test files compile (gate).
- First Reads run had 94 failures: Reads' tests resolved the four logical sources through the root catalog. Fixed by `Cadence.Reads.TestPorts` and the adapter policy living in Reads' config (DEC-AR-2), not by moving tests.
## Out-of-scope edits
- `cadence_web` `dashboard_show_request_cost_test` (sets `:data_sources`, now a Reads key), root `root_composition_test` (job handler key), the `compiled_graph_test` fixture, `check_homes.exs` header, `contact_settlement_test` (it restored `:contact_settlement` under `:cadence`; AC's rewrite missed it, now `:cadence_control`).
## Bugs logged
None.
## Decisions logged
DEC-AR-1 to DEC-AR-3.
## What is left in `apps/cadence`
- lib: `Cadence.Application`, `RootComposition`, `ExtensionCatalog`, `Smoke.DataSources.BYOQuestDB`, Mix tasks `cadence.extensions.check`, `cadence.data_sources.byo_questdb_smoke`, `cadence.scale.run`.
- config: `config.exs` (layer imports and the composition block), `dev.exs` (empty), `prod.exs`, `runtime.exs`, `test.exs` (empty).
- test: 137 root/integration tests under `test/cadence/root/{platform,management,control,integration}` (no `test/support`); `test_helper.exs`. No `plane_test`.
- priv: `dashboard_document.schema.json` (referenced by nothing; AZ decides). The app is still tagged `layer: :domain` in `.workspace.exs`.
## Follow-ups / notes for downstream nodes
- AZ: `scripts/ci/run_scale_tests.py` selects tags in `apps/cadence` only, and the root now owns no `:scale` test: every scale test (Reads' four plus Control's, Data's) runs by file path only. `--only scale` finds nothing. DEC-ORCH-27 already hands this to AZ; it is now urgent.
- AZ: root keys still on `:cadence`: `semantic_algorithm_implementations`, `generators`. Docs prose naming `config :cadence, :<moved key>` is not rewritten.
- AZ: a `test/cadence/root/control/reads/dashboards` test dir name is historic (DEC-AC-3); `test.root` runs it.
- Stale local databases: `cadence_test_reads_<p>` is new; `cadence_test_full_<p>` is the root, web and simulator database.
