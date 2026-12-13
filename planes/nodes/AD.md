# AD Extract `cadence_data`
Status: DONE
## What changed
- New app `apps/cadence_data` (`mod: Cadence.Data.Application`, `layer: :data`): all of `Cadence.Data.*` (369 lib files), `priv/repo/data` (baseline unchanged), `priv/questdb/migrations`, 157 test files and 22 support modules, the ten no-start `plane_test/data` tests, and the Mix tasks `cadence.profile`, `cadence.questdb.migrate`, `cadence.questdb.smoke`. Directory moves are `planes/scripts/AD/paths.txt` (first commit, nothing else in it).
- Deps: `cadence_platform` plus the five libraries and `ccsds`, hex `ecto_sql`, `postgrex`, `jason`, `req`, `libcluster`, `phoenix_pubsub`. `MIX_ENV=dev mix compile --warnings-as-errors` in the app passes: no Data module references a higher layer, no edge was missed. `cadence`, `cadence_web` and `cadence_simulator` (test only) depend on it.
- Boot: `Cadence.Data.Application` starts the new `Cadence.Data.Supervisor` (DEC-AD-1), which owns `WatermarkCoalescer`, `SemanticSnapshotNotifier`, `ConnectionStateSupervisor`, `Data.Runtime.Supervisor` (unchanged root, composition and restart behaviour), Data's seven retention rules and the QuestDB retention job. The root keeps Platform's two retention rules.
- Config: key table `planes/scripts/AD/config_keys.tsv`, rewriter `rewrite_config.py` (51 files); `data_job_handlers` is `config :cadence_data, :job_handlers`; the app has its own `config/{config,dev,runtime,test}.exs`; the root config imports Data's (which imports Platform's). `grep '(:cadence,' apps/cadence_data`: 0.
- Test database `cadence_test_data_<p>` (Platform and Data schemas). Data's `config/test.exs` names `Cadence.Platform.TestPorts` (new Platform test support) and Data's six event vocabularies; the root config names the real ones after it.
- Wiring: root `mix.exs` (`@app_layers`, `@no_start_layers`, `child_path`, `test.data` runs the app suite then the no-start tests), `.workspace.exs` (`data` tag and boundary check), `planes/gate` project loop, CI (Data suite step, scale path lists), `.dockerignore`, chaos Dockerfile, dev reloadable apps, `Repo.@layer_apps`, `CompiledGraph.@projects`, `config/test_partition.exs`, `check_homes.exs` header.
- `git diff --shortstat planes/integration...HEAD`: see the final message.
## Findings fixed
- None: no wrong-way edge existed. Compile `-W` in the app was clean on the first run.
## Re-homed files
- None. `Cadence.Data.BootTest` moved from `plane_test/data` to `test/cadence/data/boot_test.exs` (an ordinary test of the live app, as Platform's, DEC-AP-7).
## Gate
`planes/gate backend`: every step exit 0 (format, compile --force -W, credo --strict, workspace.check, extensions, architecture 0, dev scripts, test files compile in every project).
## Targeted tests
- `mix test` in `apps/cadence_data`: 775 passed (three seeds), 2 excluded; no-start set (`CADENCE_TEST_PLANE=data`) 36 passed. `apps/cadence_platform`: 310 passed.
- From the root, one at a time: `test.planes` (platform 2, data 2 + 36, management 5, control 2, reads 2), `test.management` 595, `test.control` 1110, `test.reads` 1958/1960 (two Data source-scan tests pointed at the old path; fixed and re-run: 10 passed), `test.root` 86.
- Web `single_bookings`, `single_booking_api`, `archive_quarantine_api` (9); simulator `provider_delivery_tls_integration`, `contact_scheduling_integration`, `cop1/loopback_integration` (12). Journal off (`CADENCE_TEST_INGRESS_JOURNAL=off --only ingest_journal_matrix`) on three matrix files: 9 passed. `check_homes.exs`: 0 in platform, data and cadence.
## Out-of-scope edits
- Tests of other homes that named a moved path, key or app: `plane_supervision_test` (Data's runtime root is under `Cadence.Data.Supervisor`), the observable tripwire and vocabularies root tests (scan the layer apps), two reads source-scan tests, the three other layers' boot tests (start `:cadence_data` as an application, exclude it from the setup list), `compiled_graph_test` fixture (a data project), `LayerJobRunner`, `RootComposition.job_handlers/0`, `contact_settlement_test` restore helper, `scale.run` rpc key, `dev/` scripts and web/simulator runtime config (key rewrite).
## Bugs logged
None.
## Decisions logged
DEC-AD-1 to DEC-AD-4.
## Follow-ups / notes for downstream nodes
- A config file can be imported once per load: AM/AC/AR import the layer below, not each lower layer; the root imports the highest. Same for each extraction's key table.
- Each extraction: `Repo.@layer_apps`, `CompiledGraph.@projects`, `.workspace.exs` tag and boundary, root `mix.exs` lists, `test_partition.exs` stack, a test port/vocabulary block in the app's `config/test.exs` if it reads a port, `check_homes` run, CI step.
- `scripts/ci/run_scale_tests.py` selects tags in `apps/cadence` only; Data's two `:scale` tests run by file path. AZ decides tag selection across apps.
- The `questdb-integration` and `ingest-journal-off` CI jobs stay in `apps/cadence` (the tagged tests are Control, Reads and root); the QuestDB tasks run there through the dependency.
- Stale local databases: `cadence_test_data_<p>` is new; drop the old `cadence_test<N>` ones (AP note).
- A fresh full `mix test.reads` after the two path fixes was not run (the two files were).
