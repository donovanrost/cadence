# AC Extract `cadence_control`
Status: DONE
## What changed
- New app `apps/cadence_control` (`mod: Cadence.Control.Application`, `layer: :control`): all of `Cadence.Control.*` (316 lib files), `priv/repo/control` (baseline unchanged), the Control tests and support, the no-start `plane_test/control` test, and the Mix tasks `cadence.data_sources.managed_questdb_provision` and `cadence.repairs.backfill_pairing`. Directory moves are `planes/scripts/AC/paths.txt` (first commit, nothing else in it).
- Deps: `cadence_platform`, `cadence_management`, `cadence_data` and the libraries (plus `sgp4`). `MIX_ENV=dev mix compile --warnings-as-errors` in the app passes on the first run: Control reaches no Reads module.
- Boot (DEC-AC-1): `Cadence.Control.Application` validates the outbound allowlist, builds the Control composition and starts `Cadence.Control.ApplicationSupervisor` (Control's root, the pass-prediction sweeper, the ephemeris-upload retrier). The root no longer starts them; its drain terminates Control's root under the new parent.
- Config (DEC-AC-2): key table `planes/scripts/AC/config_keys.tsv` (18 keys), rewriter `rewrite_config.py` (26 files), `control_job_handlers` is `config :cadence_control, :job_handlers`, `ephemeris_pairs` stays in the root composition block under `:cadence_control`. `config/{config,layer,dev,test,runtime}.exs` follow DEC-AM-2; the root imports Control's `layer.exs` after Data's and Management's. `grep '(:cadence,' apps/cadence_control`: only telemetry event names and `semantic_algorithm_implementations` in a root test.
- Wiring: root `mix.exs` (`@app_layers`, `@no_start_layers`, `@child_apps`, `child_path`, `test.control` runs the app suite then the no-start test), `.workspace.exs` (`control` tag and boundary), `planes/gate`, CI (Control suite step, lock/config path lists, the QuestDB and journal-off jobs run both apps, DEC-AC-4), `.dockerignore`, chaos Dockerfile, dev reloadable apps, `Repo.@layer_apps`, `CompiledGraph.@projects` (+ `compiled_graph_test` fixture), `config/test_partition.exs` (stack `control`, database `cadence_test_control_<p>`), `check_homes` header, `cadence`, `cadence_web` and `cadence_simulator` mix deps, docs path links.
- `git diff --shortstat planes/integration...HEAD`: 584 files changed, 786 insertions(+), 259 deletions(-).
## Findings fixed
- None: no wrong-way edge existed. Compile `-W` in the app was clean on the first run.
## Re-homed files
- Five Control-named tests to the root (`test/cadence/root/control/`, pinned): they reach Reads or the root through a configured port (DEC-AC-3).
- `Cadence.TestSupport.LayerJobRunner` to Platform's test support; new `Cadence.Data.TestPorts` in Data's test support (DEC-AC-3, DEC-AC-2).
## Gate
`planes/gate backend`: all steps exit 0 on the tree before the last two small commits (format, compile --force -W every project, credo --strict, workspace.check, extensions, architecture 0 on every count, dev scripts, test files compile in every project); re-run on the final tree, see the last commit message.
## Targeted tests
- `mix test` in `apps/cadence_control`: 1070 passed (15 excluded: `:questdb`, `:scale`); `apps/cadence_management` 588; `apps/cadence_data` 775; `apps/cadence_platform` 310.
- From the root, one at a time: `test.planes` (platform 2, data 2 + 36, management 4, control 2 + 1, reads 2), `test.root` 137, `test.reads` (first run 1959/1960: `ContactSettlementTest` timed out in `assert_eventually` under load, passed alone and twice with its directory; see Follow-ups).
- `:ingest_journal_matrix` with the journal off: control 21 passed, root 30 passed (5 skipped by design). The `:questdb` and matrix grep gates resolve in `apps/cadence_control` and `apps/cadence`.
- Web command-group, command-draft, contact-plan submit/approve, mission-providers, provider-account, provider-ephemeris, attention and planning-policy API tests: 82 passed. Simulator contact scheduling, delivery TLS and COP-1 loopback integration: 12 passed. `check_homes.exs`: 0 in platform, data, control and cadence.
## Out-of-scope edits
- Root `Cadence.Application`, `RootComposition` (job handler key), `plane_supervision_test`, the Reads boot test (starts `:cadence_control` as an application), `architecture_runtime_guard_test`, `root_composition_test`, `operational_event_vocabularies_test`, `dev_seed_guard_test` (they name Control's app, keys or files), the Reads-home and web tests that set a moved key, `dev/ingress-benchmark` and web `runtime.exs` (key rewrite), the simulator's `provider_delivery_tls_integration_test` (it set `:cadence, :provider_delivery_issuer`, an AM key; AM's key rewrite missed the helper).
## Bugs logged
None.
## Decisions logged
DEC-AC-1 to DEC-AC-4.
## Follow-ups / notes for downstream nodes
- AR: read `:reads_job_handlers` from its own app (`LayerJobRunner.for_layer(:reads)` and `RootComposition` still read `:cadence`); `ephemeris_pairs`, `provider_delivery_generations` and the other Reads-valued inversion keys stay in the root block.
- Start-order change accepted needs the orchestrator's nod (DEC-AC-1): Control before the root's Reads caches; the two Control sweepers before the job supervisor.
- `Cadence.Management.TestPorts` is reported `too_high` by `check_homes` in `apps/cadence_management` (it needs only Platform); AM's leftover, not touched.
- `ContactSettlementTest` (`test/cadence/reads/control/contacts`) is timing-sensitive under a full `test.reads` run; it is a Reads-home test only because it needs the dashboard read model.
- `scripts/ci/run_scale_tests.py` still selects a tag in `apps/cadence` only; Control's `:scale` tests run by file path (AZ).
- Stale local databases: `cadence_test_control_<p>` is new; the old `cadence_test_full_<p>` carries Control's tables for the root's tests as before.
- Docs prose that names `config :cadence, :<moved key>` was not rewritten (AZ's docs pass).
