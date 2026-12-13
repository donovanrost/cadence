# S0 Stage 2 design
Status: DESIGN (approved, DEC-ORCH-25)

Everything below was measured on `planes/integration` at 41893675e (stage 1 complete, `MIX_ENV=test`).
The scripts that produced the numbers are in `planes/scripts/S0/` (README there); the data tables are
`planes/nodes/S0-schema-map.tsv`, `S0-test-homes.tsv` and `S0-support-homes.tsv`.

## 0. Decisions in one table

| Question | Decision |
|---|---|
| Apps | `cadence_platform`, `cadence_management`, `cadence_data`, `cadence_control`, `cadence_reads` (under `apps/`), plus the thin root `cadence` and the existing `cadence_web`, `cadence_simulator`. Deps exactly ADR-025 section 2 (table in 2.1). |
| Composition home | **Thin root `apps/cadence`** (keeps its name). It holds `Cadence.Application`, `Cadence.RootComposition`, `Cadence.ExtensionCatalog`, `Cadence.Smoke.*` and the Mix tasks that need Reads or the catalog. `cadence_web` stays the release entry point and edge; it depends on `cadence`. A headless node (simulator tests, benchmark, scale runs) stays possible. |
| Starting layers | **Each layer is its own OTP application with `mod:`** (Management has none, it owns no process). The layer starts its own supervision tree from its own app env; the root starts nothing but jobs, the post-start steps and the drain hook. OTP's dependency order is the start order, so boot isolation holds by construction. |
| Prerequisite edge | The five layer supervisors take the whole `Cadence.RootComposition` struct. That is the only compile-time blocker in production code. New node **CP** gives each layer its own composition value first. |
| Repo | **One** `Cadence.Platform.Repo`, `otp_app: :cadence_platform`. One pool, one sandbox, no transaction can be split across repos (ADR-015 6.10). |
| Postgres schemas | `platform`, `management`, `data`, `control`, `reads`. **`@schema_prefix` on every schema module, no `search_path`**: an unqualified name must fail loudly. Raw SQL is qualified (`management.contact_requirements`). The checker verifies prefix = layer and the qualifier = the table's owner. |
| Grants | **Follow-up, not now.** A read-only Reads role needs a second Repo (a second pool, sandbox and telemetry prefix). Revisit with a read replica or a TSDB-backed read path. The checker's Reads-writes rule covers the code. |
| Migrations | Squash to **one baseline per layer**, in `priv/repo/migrations` of each app, generated from a database migrated by today's 55 migrations (`ALTER ... SET SCHEMA` and `RENAME` on the scratch DB, then `pg_dump -s -n <schema>`). Versions `20261213000001`..`05` in dependency order. Two renames, two orphan tables dropped (6.4). |
| Config namespace | **Each app owns `config :cadence_<layer>`.** A layer reads its own app env, or a lower app's. Inversion values (a module of a higher layer) are set only in composition config. About 93 lib sites and 232 test sites change, scripted per node. |
| Test DBs | One database per app stack: `cadence_test_<stack>_<partition>` (`platform`, `management`, `data`, `control`, `full` for Reads, root, web, simulator). A lower app's tests run on a database that has no higher schema. |
| Tests | Tests live in the lowest app that can compile them. New node **TS** re-homes them inside the monolith first (about 240 of 824 files move up), so each extraction moves whole directories. Support modules follow the same rule; `DataCase`, `RuntimeCase`, `ConfigCase` are split by layer. |
| CI | Keep two core partition jobs; each runs every layer app through `workspace.run`. No per-app jobs now (T1 measured that they cost more); `--affected` selection is a follow-up. |
| Checker | Mix enforces direction, unclassified modules and composition references. The checker keeps surface, schema internal, raw SQL (now schema-aware), config inversion, Reads writes, library purity, and gains four rules (8). |
| Contracts purity | **Yes, enforce now.** The rule "a Contracts module references only Contracts, libraries and Platform top modules" has 23 offenders (small node **CT**). |
| Same-layer cross-feature internals | **No rule.** About 410 references in 100 features; it is a Z1-sized redesign and Mix cannot see it. Report the count in the summary line so growth is visible. |
| Node plan | `CT`, `CP`, `TS`, then `DB` -> `AP` -> `AD` -> `AM` -> `AC` -> `AR` -> `AZ` (all barriers), then MS3. |

## 1. Measurements first

### 1.1 Layer edges from the compiled graph

`CompiledGraph` manifests of `:cadence` and `:cadence_web` (1923 sources including test support).
File-level references, all three kinds (runtime, export, compile), same-layer counted for scale:

| From | Same layer | platform | management | data | control | reads | composition |
|---|---|---|---|---|---|---|---|
| platform | 327 | | 0 | 0 | 0 | 0 | 2 |
| management | 1341 | 567 | | 0 | 0 | 0 | 0 |
| data | 1161 | 289 | 0 | | 0 | 0 | 2 |
| control | 900 | 370 | 415 | 86 | | 0 | 2 |
| reads | 1141 | 256 | 490 | 165 | 181 | | 4 |
| web | 592 | 102 | 80 | 13 | 45 | 158 | 0 (only `CadenceWeb` itself) |

**There are zero wrong-way edges and no cycle at app granularity**: the five layer apps order as
platform < {management, data} < control < reads < cadence < cadence_web, which is ADR-025 section 2.

### 1.2 The compile-time dependency set each layer needs

Libraries (packages) referenced from each layer's production code (distinct modules in parentheses),
and the hex applications beyond OTP/Elixir/Ecto:

| Layer | Libraries | Hex / OTP beyond Ecto |
|---|---|---|
| platform | `cadence_boundary` (1) | `ecto_sql`, `postgrex`, `jason`, `req`, `phoenix_pubsub`, `opentelemetry`, `opentelemetry_api`, `opentelemetry_exporter`, `opentelemetry_ecto` (config), `yaml_elixir`, `telemetry`; `mix` (the checker, compile-time only) |
| management | `cadence_boundary`, `cadence_catalog`, `cadence_capabilities`, `cadence_flight_types`, `cadence_semantics` | `jason`, `phoenix_pubsub`, `public_key`, `crypto` |
| data | the same five plus **`ccsds`** (19 modules) | `jason`, `req`, `libcluster`, `decimal`, `os_mon`, `ssl`, `crypto` |
| control | the same five plus **`sgp4`** (4) | `jason`, `req`, `phoenix_pubsub`, `crypto` |
| reads | `cadence_boundary`, `cadence_catalog`, `cadence_capabilities`, `cadence_flight_types`, `cadence_semantics` | `jason`, `decimal`, `phoenix_pubsub` |

Consequences: `ccsds` is a Data-only dependency and `sgp4` a Control-only one (today every project lists
them); `req`, `libcluster`, the OpenTelemetry stack and `yaml_elixir` are not needed above Platform/Data.
Each extraction derives its exact list by compiling with `--warnings-as-errors` and `mix deps.unlock
--check-unused`; the table is the starting point. The `override: true` lines (`cadence_catalog`
with `env: Mix.env()`, DEC-L2a-3; `gproc`, pulled in by the OpenTelemetry exporter through `grpcbox`)
must be repeated in every app that resolves them, because Mix honours `override:` only in the
project being resolved.

### 1.3 What blocks extraction, and the resolution

**Compile-time edges (7).**

| # | Edge | Resolution |
|---|---|---|
| 1-5 | `Cadence.Platform.Supervisor`, `Data.Runtime.Supervisor`, `Control.Supervisor`, `Reads.Supervisor`, `Reads.Dashboards.Supervisor` all pattern-match `%Cadence.RootComposition{}` (and fall back to `RootComposition.from_application/1`) | CP: one composition value per layer (3.1) |
| 6 | test support `session_test_support.ex` -> `RootComposition` | TS: build the data composition directly |
| 7 | test support `telemetry_decom_fixtures.ex` -> `ExtensionCatalog` (used by 49 test files) | TS: use `Platform.ExtensionPorts` with a test port |

**Wrong-way config reads (3 sites, 2 files, invisible to Mix).** `Platform.Retention` reads
`:ingress_journal` and `:telemetry_observation_retention` (Data's keys) to compute the replay horizon;
`Platform.Observability.ScaleSampler` reads `:ingress_journal`. Fix in CP: the replay horizon is a Data
computation (a `Data.Retention` function passed into `Platform.Retention.children/1`, whose rule
modules already live in Data); `ScaleSampler` gets the journal settings as an argument from its one
caller, the `cadence.scale.run` task.

**Config values that name a higher layer's module (9 keys).** `config.exs` lines 7-110 set
`:uplink_session_policy` (Data -> Control), `:ephemeris_pairs`, `:provider_delivery_generations`
(-> Reads), `:scid_sharing`, `:spacecraft_traffic`, `:config_users`, `:withdrawn_decisions`
(Management -> Control), `:derived_point_catalog` (Platform behaviour -> Reads),
`:extension_ports` (-> root) and the `data_source_adapters` list (Reads). They are the documented
inversions (DEC-SP-4). Rule for stage 2: **such a value is set only in composition config** (the root
`apps/cadence/config/config.exs`, imported by web and the simulator). A layer app's own test config
names a test double from its own test support. Tests that need the real implementation are the ones
TS moves up (they fail without it).

**Other composition leaks.**
- `config/job_handlers.exs` registers 14 handlers in Control, Data, Management and Reads under one
  Platform key (resolution in 3.2).
- `Cadence.Application` starts about 25 children across all layers (table in 3.2).
- `Cadence.Platform.Repo` has `otp_app: :cadence` and `config :cadence, ecto_repos` is implicit
  (every task passes `-r Cadence.Platform.Repo`).
- `Cadence.Platform.Architecture.CompiledGraph` hard-codes `[{:cadence, ...}, {:cadence_web, ...}]`.
- Root `mix.exs` hard-codes `@child_apps`, `child_path/1`, `-p cadence` selections and the
  `test.<layer>` runners; CI, `planes/gate`, `.credo.exs` (`apps/cadence/plane_test/`), `.dockerignore`
  (whitelists `apps/cadence/**`), `reloadable_apps` in `cadence_web/config/dev.exs`, `dev/stack`
  (`mix ecto.migrate -r`).

**Tests and test support (the large one).** T1 put each test file in the folder of its subject, even
when it sets up higher layers (DEC-T1-1). Measured with `planes/scripts/S0/test_homes.py` (direct
`Cadence.<Layer>.` references plus the fixtures a test uses, `Cadence.BootIsolation` excluded because
it is deleted):

| T1 folder | files | stay | need a higher app |
|---|---|---|---|
| platform | 80 | 42 | 38 (control 16, reads 10, root 7, data 3, management 2) |
| management | 164 | 85 | 79 (control 32, root 34, reads 13) |
| data | 188 | 118 | 70 (control 39, root 20, reads 11) |
| control | 140 | 94 | 46 (reads 35, root 11) |
| reads | 233 | 222 | 11 (root) |
| integration | 19 | root | |

That is about 244 of 824 files (30%). 65 of the "root" ones come from three fixtures (`TelemetryDecomFixtures`
49 files, `RelayMissionFixture`/`UplinkSessionFixture`/`SessionTestSupport` 16 files) that reference the
catalog or `RootComposition` and can be rewritten against ports; the number is a lower bound because the
script reads text. The 90 support modules need: platform 20, management 11, data 16, control 22, reads 16,
root 4 (`S0-support-homes.tsv`). The spine that references everything is small and splittable:
`DataCase` (it only needs Platform; it reaches the rest through `BootIsolation` and `ensure_cadence_started!`),
`RuntimeCase`, `RuntimeTestSupport` (Control + Data, 54 lines), `ConfigCase`, `ProcessDataCase`,
`IngressTestSupport`, `QuestDBCase`.

**Count to report: 7 compile-time edges, 3 wrong-way config reads, 9 inversion keys, 244 test files to re-home.**

### 1.4 Other measurements the design relies on

- **Foreign keys** (290): control -> management 25, every layer -> platform, nothing else across layers.
  No FK points from data to management, from management to control or data, or from a plane to Reads.
  So the per-layer baselines load in the order platform, management, data, control, reads with no
  forward reference.
- **Triggers**: 137, calling 13 functions in `public`. `cadence_sync_organization_id_from_mission` (used on
  tables of every layer) and `cadence_decision_record_append_only` (management 26, control 8, platform 2),
  `cadence_decision_record_purge_allowed` and `cadence_mission_scope_immutable` go to `platform`; the other
  nine (`governed_*`, `mission_model_*`, `cadence_provider_delivery_terminal`, `cadence_authored_version_applied`,
  `cadence_model_revision_withdrawn_terminal`) go to `management`. **Function bodies name tables unqualified**
  (`FROM missions`, `FROM mission_config_change_sets`) and must be qualified, because no `search_path` will
  resolve them.
- **Tables**: 220 (plus `schema_migrations`): schema modules cover 211 (platform 16, management 102, data 55,
  control 36, reads 2). Seven tables have no schema module and are reached by raw SQL
  (`governed_binding_artifacts`, `governed_binding_set_members`, `mission_generation_receipts`,
  `partition_stream_keys`, `semantic_live_policies`, `spacecraft_configuration_artifacts`,
  `spacecraft_configuration_heads`; owners in `S0-schema-map.tsv`). Two tables are orphans, named by no code
  or test: `ops_fleet_policy_recoveries` and `dashboard_runtime_invalidation_decision_events`.
- **Raw SQL**: 34 lib files / 103 table mentions, 53 test files / 150, plus 21 `x in "table"` sources.
  No table name appears in `dev/` or `scripts/`.
- **Transactions**: 197 `Repo.transaction` sites. A text scan found no transaction in a plane that wraps
  another plane's write; the checker cannot see it, review still must (ADR-015 6.10 stays a review rule).
- **Compile cost**: `apps/cadence` alone 18 s wall (1830 files); `cadence_web` 26 s including a second compile of
  `cadence`. Each app has its own `_build` (ADR-021), so Platform compiles in 8 builds, Management in 6,
  Data in 6, Control in 5, Reads in 4: about 1.7 times today's total compile work, and the CI `_build` caches
  absorb it (`_build` is 53-65 MB per app today).
- **Contracts**: 239 Contracts files; 23 modules reference a non-Contracts module that is not a Platform top
  module (Control.Contacts 5, Control.Ephemeris 1, Data 2, Management.Contacts 7, Management.Applications 1,
  Dashboards 2, ProviderAudit 1, Platform 4); four more are table-backed Ecto schemas
  (`Management.Dashboards.Contracts.Dashboard{Playlist,Snapshot,Share,LibraryVersion}`).
- **Same-layer cross-feature internal references** (not top, not Contracts): control 135, data 163,
  management 102, platform 11 (reads 85, not a sink); 496 module pairs over 112 source features.

## 2. Applications

### 2.1 App list and dependencies (ADR-025 section 2, exactly)

```text
cadence_platform    -> libraries: cadence_boundary
cadence_management  -> cadence_platform; boundary, catalog, capabilities, flight_types, semantics
cadence_data        -> cadence_platform; boundary, catalog, capabilities, flight_types, semantics, ccsds
cadence_control     -> cadence_platform, cadence_management, cadence_data; boundary, catalog, capabilities,
                       flight_types, semantics, sgp4
cadence_reads       -> cadence_platform, cadence_management, cadence_data, cadence_control; the five libraries
cadence             -> the five layer apps (explicitly, not through reads)
cadence_web         -> cadence, the five layer apps, boundary, capabilities, catalog, flight_types
cadence_simulator   -> libraries; {:cadence, only: :test}   (as today)
```

Management and Data do not depend on each other; nothing depends on `cadence_reads` except `cadence`
and `cadence_web`. Each path dependency is explicit (a transitive path dependency is on the code path
but invisible in `mix.exs`, so every app lists what it calls). `workspace.exs` enforces the same table
(8.1).

`extra_applications`: platform `[:logger, :crypto, :public_key]`; data `[:logger, :os_mon, :ssl, :crypto]`
(moved from today's single list; `config :os_mon, start_disksup: false` goes with it); the others
`[:logger]` plus what compile asks for.

### 2.2 OTP applications and start order

| App | `mod:` | Starts (own tree) |
|---|---|---|
| `cadence_platform` | `Cadence.Platform.Application` | `Platform.Supervisor` (Repo, PubSub, EventBus, AttemptLimit, MissionOrganizationCache), the platform retention rules, `Drain.reset`, repo tracing, the environment-admin reconcile after start |
| `cadence_management` | none | nothing (a library application: schemas, migrations, config). `Management.Supervisor` is deleted (T1 note, DEC-T1-2). |
| `cadence_data` | `Cadence.Data.Application` -> new `Cadence.Data.Supervisor` | `WatermarkCoalescer`, `SemanticSnapshotNotifier`, `TCPSocket.ConnectionStateSupervisor`, `Data.Runtime.Supervisor`, the data retention rules, the QuestDB retention job |
| `cadence_control` | `Cadence.Control.Application` | `OutboundGuard.validate_config!`, `Control.Supervisor`, `PassPrediction.Maintenance`, `EphemerisUploads.Retrier` |
| `cadence_reads` | `Cadence.Reads.Application` | `DurableReceiptCache`, `RevisionPlans`, `PointParameters`, `Reads.Supervisor`, `Reads.Dashboards.Supervisor` |
| `cadence` | `Cadence.Application` | the background-job supervisor (last, so every handler's layer is up), the data-source bootstrap, the drain hook |
| `cadence_web` | `CadenceWeb.Application` | web, as today |

OTP starts apps in dependency order: platform, then management and data, then control, reads, cadence,
cadence_web. A layer's `Application.start/2` builds its composition value from its own app env
(`<Layer>.Composition.from_application/1`) and starts its supervisor. **Alternate roots in tests** call
the layer supervisor directly with an explicit `<Layer>.Composition.new!/1` value, as today.

**Shutdown.** OTP stops apps in reverse start order, so Reads, then Control (its `prep_stop` stops the
reconcilers), then Data (`prep_stop` closes admission), then Platform: today's `drain_runtime/1` order,
for free. The root registers the one `Drain` callback `Platform.Drain.run/1` needs for the release's
RPC drain (`Cadence.Release.drain/0`).

**Failure semantics.** In a release every app is `:permanent`, so a layer's supervisor dying still halts
the node, as one `Cadence.Supervisor` did. In `mix phx.server` (dev) apps are `:temporary`, so a crashed
layer app stops alone and the node keeps running; dev only, noted as a risk (9).

**Boot isolation.** The T1 `BootIsolation` machinery goes. Each layer app has one boot test:
`Application.started_applications/0` contains exactly that app's declared dependencies and none of the apps
above it. The declared set is `Cadence.Platform.Architecture.Layer.allowed/1` (already the table in
ADR-025). `RuntimeCase layers:` and `CADENCE_TEST_PLANE` are removed; a layer's `mix test` starts the
layer's own stack because `mod:` does.

### 2.3 The root, the catalog and the Mix tasks

- **`Cadence.RootComposition`** becomes the aggregate of the four layer compositions
  (`%{platform: ..., data: ..., control: ..., reads: ...}`) with `from_application/1` calling each layer's
  in dependency order and passing lower values up (Data's policies to Reads' dashboard composition,
  Platform's event bus to everyone). Only `Cadence.Application` uses it (about 5 test files today).
- **`Cadence.ExtensionCatalog`** stays in the root: it names Management, Control and Data registries and is
  the configured `Platform.ExtensionPorts` (`config :cadence_platform, :extension_ports, Cadence.ExtensionCatalog`,
  set in root config). Layers reach it through the port only (DEC-Z1c-1). Lower apps' tests configure
  `Cadence.Platform.TestPorts` (platform test support) and the 33 test files that need the real catalog live
  in the root. A later split of the catalog by owner is possible but not needed for stage 2.
- **Mix tasks** live in the lowest app that has what they call (Mix finds tasks on the code path of the
  running project, so `workspace.run -t <task> -p <app>` keeps working):

| Task | App |
|---|---|
| `cadence.architecture.check`, `cadence.config.framing_drift` | platform / management |
| `cadence.dashboards.validate` | management |
| `cadence.profile`, `cadence.questdb.migrate`, `cadence.questdb.smoke` | data (the QuestDB migrations in `priv/questdb/migrations` move with them; `SchemaMigrator.default_migrations_path/0` uses `:cadence_data`) |
| `cadence.data_sources.managed_questdb_provision`, `cadence.repairs.backfill_pairing` | control |
| `cadence.extensions.check`, `cadence.scale.run`, `cadence.data_sources.byo_questdb_smoke` (and `Cadence.Smoke.DataSources.ByoQuestDB`), new `cadence.db.migrate` | root |

`cadence.architecture.check` stays runnable as `-p cadence`: it compiles the web project and reads the
manifests of every layer app from the web build path (`CompiledGraph.@projects` becomes the app list).

### 2.4 Config namespaces

Reading app env is a runtime edge Mix cannot see. So each layer owns `config :cadence_<layer>`; a layer reads
its own namespace or a lower one (a **config namespace** rule in 8.2). The 77 keys read from lib code
today split as follows (the owner is the layer that reads it; `S0/config_keys.py` prints the detail):

- **platform**: `event_bus`, `extension_ports`, `job_handlers` (see 3.2), `operational_event_vocabularies`,
  `retention`, `secrets`, `env_credentials`, `data_source_credentials`, `ground_network_credentials`,
  `provider_local_credentials`, `provider_delivery_listener`, `otel_logs`, `otel_metrics`,
  `organization_invitation_delivery`, `organization_invitation_ttl_seconds`, `password_hash_iterations`,
  `environment_admin`, `start_background_jobs`, `derived_point_catalog` (the behaviour lives in Platform,
  DEC-SP-4; Management and Control read it from below), the `Repo` itself.
- **management**: `activation_governance`, `approval_tightening`, `binding_set_storage_*`, `catalog_*`,
  `command_group_fleet_reach_threshold`, `composition_pins`, `config_users`, `configuration_*`,
  `data_sources` (Reads reads it from below), `fleet_planning_requirement_limit`, `opportunity_capability_secret`,
  `provider_confirmation_window_ms` (Control reads it from below), `provider_delivery_*`, `scid_sharing`,
  `spacecraft_traffic`, `template_fan_out_limit`, `withdrawn_decisions`.
- **data**: `ingress_archive`, `ingress_archive_consumer`, `ingress_journal`, `protocol_record_archive`,
  `relay_handoff`, `runtime_cluster`, `semantic_algorithm_implementations`, `telemetry_*` (current value store,
  history store, observation retention, storage), `uplink_session_policy`.
- **control**: `command_dispatcher`, `command_group_bounds`, `command_verifier_scheduler`, `contact_scheduler`,
  `contact_scheduler_global_safety`, `data_source_probe_scheduler`, `ephemeris_pairs`,
  `ephemeris_upload_retries`, `pass_prediction_maintenance`, `provider_event_ingestion`,
  `provider_reservation_reconciler`, `single_booking_max_reach_days`, `control_supervisor`.
- **reads**: `action_queue_failure_lookback_s`, `command_preflight_contact_pages`, `dashboard_*`,
  `data_source_health_events`, `data_source_watermark_events`, `fleet_stale_after_s`,
  `relay_refusal_open_window_s`.
- **root** (`:cadence`): `runtime_cluster` wiring that only composes, `job_handlers` assembly inputs.

Each app's `config/config.exs` holds its own defaults and imports the lower apps' (`import_config
"../../cadence_platform/config/config.exs"`, ADR-021 section 5: dependencies do not load their config).
Web, root and the simulator import the whole chain. The 8-line test-partition block in each project's
`runtime.exs` moves to one repo-level `config/test_partition.exs`, imported by each app's `runtime.exs`
(AP verifies that `import_config` in `runtime.exs` works for the release path; if not it stays a copy
guarded by a CI equality check).

The mechanical rewrite (`Application.get_env(:cadence, :k)` -> owning app; `put_env`/`delete_env` in
tests) is scripted per extraction node from a key table, which a grep for leftover `(:cadence,` in that layer's
directories closes. Helpers with a dynamic key (`restore(key, ...)` in two web tests) are fixed by hand.
Estimate: 93 lib sites in 88 files, 232 test sites in 76 files.

## 3. The composition work that comes first (CP)

### 3.1 One composition value per layer

`RootComposition.new!/1` builds 40 fields for all layers. Split by field group (the struct field names stay):

| Value | Fields |
|---|---|
| `Cadence.Platform.Composition` | `platform_supervisor_name`, `platform_children`, `event_bus`, `event_bus_child_opts` |
| `Cadence.Data.Composition` | `runtime_process_namespace`, `runtime_cluster`, `uplink_session_policy`, the telemetry, history, ingress archive, record archive, persistence and consumer policies, `ingress_journal_policy`, `profiler*`, `runtime_health_child_opts`, `telemetry_fact_consumer_opts` |
| `Cadence.Control.Composition` | `control_process_namespace`, `command_process_namespace`, the contact and runtime fact consumer opts, the scheduler, reconciler, ingestion, dispatcher and verifier configs, `data_source_probe_scheduler_config` (built from the Platform and Data values it needs) |
| `Cadence.Reads.Composition` | `projections_supervisor_name`, `dashboards_supervisor_name`, `dashboard_runtime_composition`, the Reads fact consumer opts, `mission_health_observability_children` (built from Data's policies) |

They are layer modules (features named `Composition`), so the surface rule treats them as Contracts-style
values: `Data.Composition` is referenced by Control and Reads through its top module. Each layer's
supervisors take their own value; the `compatibility_opts`/`from_application` fallback lines in the five
supervisors become `<Layer>.Composition.from_application/1`. A layer gets one root supervisor
(`Platform.Supervisor`, new `Data.Supervisor`, `Control.Supervisor`, `Reads.Supervisor` with
`Reads.Dashboards.Supervisor` as its sibling child) so that later `mod:` is
`Supervisor.start_link([...])` and nothing else.

### 3.2 What `Cadence.Application` hands out

Beyond the table in 2.2: **job handlers.** `Platform.Jobs.Supervisor` is started by the root, last. The
handler map is assembled in the root from each layer app's own key (`config :cadence_data, :job_handlers,
%{...}` and likewise for management, control, reads), merged in dependency order; `config/job_handlers.exs`
is deleted. The two policy captures (`capture_data_source_job_policy`, which calls `module.policy/1` in
Control) move with the root assembly. Retention: every `Retention.children/1` call moves to the layer that
owns the rule. `Platform.Retention` keeps the machinery and Platform's own rules.

### 3.3 Verifying CP

Each layer supervisor boots from its own composition; `Cadence.Application` boots the node; the five
`plane_test/<layer>/boot_isolation` tests still pass unchanged; `mix cadence.architecture.check` reports
no `RootComposition` reference from a layer. Targeted tests: every file that mentions
`RootComposition` (5), the boot suites (`mix test.planes`, 58 tests, 50 s) and `mix test.platform`.

## 4. Repo and schemas

**One Repo.** `Cadence.Platform.Repo`, `otp_app: :cadence_platform`, telemetry prefix unchanged
(`[:cadence, :repo]`, DEC-PF1-5). Two repos on one database would break transactions across layers by
construction, which is not wanted: layers do not share a transaction (ADR-015 6.10), but the Reads write
(the Platform audit event) and cross-schema FKs make one pool and one sandbox the simpler, safer model.
`ecto_repos: [Cadence.Platform.Repo]` is set under `:cadence_platform` and every task keeps `-r`.

**`@schema_prefix`, not `search_path`.** Options:

| | `@schema_prefix` + qualified SQL (chosen) | `search_path = management,control,...` |
|---|---|---|
| Code change | `@schema_prefix "<layer>"` in 211 schema modules; `prefix:` on 21 string sources; qualified names in 34 lib and 53 test files | none |
| Wrong-schema access | an unqualified or foreign name fails: `relation does not exist` | works silently, ownership invisible |
| Checker | can verify `__schema__(:prefix)` = layer and the SQL qualifier = the owner | cannot see it |
| Table-name collisions across layers | allowed | forbidden (the first match wins) |
| Trigger functions | must be qualified (they are anyway) | unchanged |

The cost is a one-time scripted edit (`qualify_sql.exs` from `S0-schema-map.tsv`); the loud failure is the
point, since the tests are what finds a missed site.

**Reads' cross-schema queries.** Ecto queries do not change: each schema module carries its prefix, so a
join reads `FROM "reads"."x" JOIN "management"."y"`. Reads' raw SQL names the owner's schema
(`management.contact_requirements`); the SQL-table check is extended to accept `<schema>.<table>`, to flag
an unqualified name and to flag a qualifier that is not the owner's schema. Reads keeps its own schema
(`reads.mission_events`, `reads.mission_event_rebuild_runs`; the latest-value projections are Data's, DEC-Z1r-1).

**The seven schema-less tables** get a schema module or an owner declaration in their feature (the DB node
decides per table; `S0-schema-map.tsv` names the module that reaches each), so the raw-SQL ownership
(`__schema__(:source)`) covers all 218 live tables. Today it covers 211.

**Grants: a follow-up, recorded not built.** A DB role per layer (Reads read-only on the plane schemas, each
plane on its own plus Platform) enforces the ADR in the database. It needs a second Repo for Reads (a
second pool, a read-only credential, its own sandbox handling in every Reads test) and splits one
transaction model into two. The benefit today is a second check on a rule the Reads-writes checker already
covers, in a dev environment with no users. Revisit when Reads gets a replica or its own database
(ADR-015 read-side options), when it comes for free.

**`public`.** Holds only `schema_migrations`. `CREATE SCHEMA` for each layer is the first statement of that
layer's baseline.

## 5. Raw-SQL check after schemas

Ownership today comes from `__schema__(:source)` of schema modules, keyed `Layer.Feature`. After DB it
also carries the schema: a table `management.contact_requirements` has owner layer `management` (from the
prefix) and owner feature (from the schema module). The check keeps its rule (a table owned by another
feature is a finding, except Reads reading) and adds three findings:
1. an unqualified table name in SQL (no `search_path` will resolve it);
2. a qualifier that differs from the owner's schema;
3. a table with no owner (schema module or declaration).

`mix cadence.architecture.check` also asserts, for the migrations of each app, that `create table` and
`execute` DDL name only the app's own schema (or Platform's functions).

## 6. Migrations

### 6.1 The squash

The tree has 55 migrations; `20261126190001_baseline.exs` already loads a 14,178-line `baseline.sql`
(a pg_dump of the earlier schema) and 54 migrations follow. The new baselines are generated from the
**schema those 55 produce**, not from `baseline.sql`:

1. Migrate a scratch database with today's tree (`dev/stack reset`-style: `cadence_test8` is exactly that).
2. Apply `S0-schema-map.tsv` to it: `CREATE SCHEMA`, `ALTER TABLE <t> SET SCHEMA <layer>`, the two
   `RENAME TO`s, `DROP` the two orphans, `ALTER FUNCTION ... SET SCHEMA` (13 functions, 1.4), then
   qualify the table names inside the nine function bodies that mention one.
3. `pg_dump -s --no-owner --no-privileges -n <schema>` per layer; the platform dump also carries the
   shared functions. Cross-schema FKs and triggers appear in the dump of the schema that owns the table
   and reference lower schemas only (1.4), so the load order platform, management, data, control, reads
   needs no forward reference.
4. Per app: `priv/repo/baseline.sql` and `priv/repo/migrations/<version>_<layer>_baseline.exs` that runs it,
   with the existing "schema already exists: run dev/stack reset" guard per layer schema. Module names
   `Cadence.Repo.Migrations.<Layer>Baseline` (a migration module name must be unique across all paths).
5. **Faithfulness check** (`planes/scripts/DB/verify_baselines.sh`, run once and committed): load the five
   baselines into an empty database and compare with the scratch database after step 2: same relations,
   columns (type, nullability, default, collation), constraints (normalised definitions), indexes,
   triggers and functions per `(schema, name)`, same row counts of nothing (both are empty), and
   `pg_dump -s` of both identical after normalising the schema qualifier. Then `mix test.<layer>` on the
   new database is the behavioural check.

### 6.2 Versions and ordering

`20261213000001` platform, `...02` management, `...03` data, `...04` control, `...05` reads. Ecto sorts all
paths by version, so a layer's baseline always follows the layers below. Every later migration sorts after
the baselines. CI's "Migration versions are unique and follow the baseline" step becomes: unique versions
across **all** `apps/*/priv/repo/migrations` and `apps/*/priv/questdb/migrations`, unique module names, every
non-baseline version above `20261213000005`, and each migration only touches its own app's schema.

### 6.3 Where migrations run

`Ecto.Migrator.run(repo, paths, :up, all: true)` accepts several paths. New root task `mix cadence.db.migrate`
(and `Cadence.Release.migrate/0`, replacing `CadenceWeb.Release.migrate/0`) collects
`apps/cadence_*/priv/repo/migrations` for the layers in the running project's deps, in dependency order.
Layer apps use the alias `db.setup.test` = `ecto.create --quiet` and `ecto.migrate --quiet` with
`--migrations-path` for each app in its own stack (platform: one path; control: platform, management, data,
control). Callers: `dev/stack` (`ecto.migrate` line), CI (`console-e2e`, `rest-seed-smoke`),
`dev/ingress-benchmark/lib/full_flow_runner.ex`.

### 6.4 Table renames (two) and drops (two)

| Table | Action | Reason |
|---|---|---|
| `ops_dashboards` | rename to `management.dashboards` | `ops_` names the retired Ops context; the feature is Management.Dashboards and its eleven sibling tables are `dashboard_*` |
| `comms_ground_stations` | rename to `management.ground_stations` | ground stations stopped being part of Comms in Z1-S2 (`Management.GroundStations`); the `comms_` prefix now names the wrong feature, and its sibling is `ground_station_availability_windows` |
| `ops_fleet_policy_recoveries` | drop | no schema, query, test or migration reads it |
| `dashboard_runtime_invalidation_decision_events` | drop | named by nothing; its only link is an FK to `ops_dashboards` |

Everything else keeps its name: with a schema in front, prefixes such as `data_source_*`, `contact_plan_*`
and `telemetry_*` no longer confuse, and renaming a name that does not mislead costs tests, SQL strings and
reviewers for no gain. Not renamed on purpose: `data.governed_limit_definitions` and `active_limit_definitions`
(the two limit systems, DEC-ORCH-4).

### 6.5 Data and collisions with other work

Dev data is disposable: every dev and test database needs `dev/stack reset` once (the baseline guard stops
an old `public` schema with a clear message, and the new test database names do not clash with the old
ones). **Before the user lands the branch:** list the migration versions on develop and all open PRs, as
the memory note says. A migration added there after e2f5de614 must be folded into the owning layer's
baseline at landing (re-run steps 1-5 with it applied); the CI check then holds the line.
`decision_record_retention_test.exs` reads `apps/cadence/priv/repo/baseline.sql` for the purge setting; it
reads the platform baseline instead.

## 7. Tests

### 7.1 Databases and partitions

Name: `cadence_test_<stack>_<partition>` with stack `platform | management | data | control | full`
(`full` for Reads, root, web and the simulator, which have the same schema set and never run at once in one
worktree or job). `config :cadence_platform, Cadence.Platform.Repo, database: ...` in each app's
`test.exs`; the partition suffix is runtime config as today (#50). A lower app's database has no higher
schema, so a Data test that touches a Management table fails loudly: the database is a third enforcement.
Connections: `workspace.run -t test` runs apps one at a time, so a run holds what it holds now (about 16).
`MIX_TEST_PARTITION` from `dev/stack env` keeps meaning "this worktree's slot"; `--partitions N` in CI keeps
meaning "this shard".

### 7.2 Case templates and support

- **Platform** owns `Cadence.DataCase` (sandbox owner, `MissionOrganizationCache.reset/0`; no
  `ensure_cadence_started!`, the app is started by `mix test`), `UnitCase`, `Cadence.Platform.TestPorts`,
  the platform fixtures. A layer app's tests and the apps above get them, because a path dependency compiled
  in the test environment includes its `test/support` (this is how `cadence_web` uses `cadence`'s fixtures today).
- **Data** owns `RuntimeCase` (Data runtime prepare), **Control** owns the Control runtime prepare and the
  fixtures that build control rows, **Management** its fixtures, **Reads** the dashboard fixtures, **root**
  the four root-only modules. A case that needs two layers lives in the higher one and `use`s the lower.
- `ConfigCase`, `ProcessDataCase`, `IngressTestSupport`, `RuntimeTestSupport` and `QuestDBCase` are split by
  the table in `S0-support-homes.tsv`. `Cadence.BootIsolation` and `runtime_layers:` are deleted.
- Shared repo-level support (`test/support/content_basis_canary.exs`) is required by path as today.
- **ConnCase** stays in `cadence_web` (it builds on `Cadence.DataCase`); the simulator keeps its own `DataCase`
  and starts `:cadence` (the root) as today.

A separate `cadence_test_support` app was rejected: it could not reference any layer without a cycle, and
the support that matters is by definition per-layer fixtures.

### 7.3 Per-layer commands

`mix test.<layer>` stays as a muscle-memory alias: it becomes `workspace.run -t test -p cadence_<layer>` (the
layer's tests plus its `plane_test` no-start files, e.g. Data's TLS test). `mix test` runs every app in
dependency order; `test.runtime` and `test.integration` add `-p` for each app that has tagged tests;
`test.planes` and `plane_test/<layer>/boot_isolation_test.exs` become the boot test of 2.2 in each app.
Focused runs: `cd apps/cadence_<layer> && mix test <files>`.

### 7.4 The TS node

In the still-single `:cadence` app, move every test file and support module to the folder of its **home app**
(`test/cadence/<home>/`, `test/support/<home>/`), rewrite `TelemetryDecomFixtures`, `RelayMissionFixture`,
`UplinkSessionFixture` and `SessionTestSupport` against ports/layer compositions, split `DataCase`/`RuntimeCase`,
and delete `BootIsolation`. Because it runs inside one app with everything started, a mis-homed test is found by
a test run, not by a missing module in a half-extracted tree. After TS each extraction is `git mv` of a
directory. Homes are computed by `planes/scripts/S0/test_homes.py` (lower bound); TS compiles and runs
to confirm.

## 8. Checker after extraction

### 8.1 What Mix enforces

- **Direction** between layer apps (an undefined module is a compile warning, an error under
  `--warnings-as-errors`; wrong-way `deps` are refused by `.workspace.exs`).
- **Composition references**: no layer app depends on `cadence`, so no layer can reference `Cadence.Application`,
  `RootComposition`, `ExtensionCatalog`, `Smoke.*`. The checker's `composition_reference` rule is deleted.
- Module classification by prefix for direction is deleted; replaced by the app/prefix rule below.

`.workspace.exs` becomes (tags on each app's `workspace/0`): `{:layer, :platform|:management|:data|:control|:reads}`
for the layer apps, `{:layer, :application}` for root, web and simulator, `{:layer, :foundation}` for packages;
`EnforceBoundaries` per tag:

```text
foundation  -> foundation
platform    -> foundation
management  -> platform, foundation
data        -> platform, foundation
control     -> management, data, platform, foundation
reads       -> control, management, data, platform, foundation
application -> reads, control, management, data, platform, foundation
```

Management and Data are mutually absent, which `mix workspace.check` enforces on `mix.exs`.

### 8.2 What the checker keeps and adds

| Rule | State |
|---|---|
| Surface (ADR-025 section 4: top module or `Contracts.*` across layers) | stays, over the combined graph |
| Schema internal (a schema is private to its feature; Reads reads) | stays |
| Reads writes (schema writes and write-verb calls) | stays |
| Raw SQL tables | stays, schema-aware (5) |
| Config inversion (DEC-SP-4) | stays; keys now `:cadence_<layer>`; also asserts that a layer app's own config files do not name a higher layer's module |
| Library purity | stays |
| **App/prefix agreement** | new: a module in `apps/cadence_<layer>/lib` is named `Cadence.<Layer>.*`; the root holds only composition names; web only `CadenceWeb`. Replaces "unclassified" and the direction table. |
| **Config namespace** | new: `Application.get_env/fetch_env!/compile_env/put_env` (and `config` calls in app config) name the reading app's own app or a lower one |
| **Schema prefix** | new: every schema module has `__schema__(:prefix)` = its layer's schema |
| **Contracts purity** (DEC-ORCH-20) | new: a `Contracts` module may reference only other `Contracts` modules, libraries and Platform top modules |

### 8.3 Contracts purity: enforce now (CT)

ReadsWrites already trusts `Contracts.*` calls as pure (DEC-Z1r-1, "excluded by design"), and ADR-025
section 4 says Contracts are the values layers exchange. The rule has 23 offenders (list in the CT node):
`KnownAtom` is referenced by 11 Contracts modules in Control.Contacts and Management.Contacts (move it under
`Contracts`), `MissionRuntimeSpec` -> `PartitionKey`/`BindingSetIndex`, `ApplicationDefinition` ->
`ResourceContract`/`SettingsSectionDefinition`, `AuthoringInput`/`AuthoringWidget` -> `PlacementEditor`,
`ProviderAuditEntry` -> `References`, `ContactStartFailure` -> `ContactStore`, `Ephemeris.Contracts.Reasons` ->
`ProviderError`, `Telemetry.Contracts.OperationalEvents` -> a storage row, `Platform.OperationalEvents.Contracts.Event`
-> `Registry`, and three Platform Contracts that reference memberships and `MemberNames`. Two issues the
rule does not see and CT also settles (DEC-ORCH-20): `ActorRef.names/2` queries through `Platform.Auth` (split
into a value plus an `Accounts` query) and `FlushTimer` calls `Process.send_after` (it moves to the
SegmentArchive feature; the Contracts keep only the message shape). The four table-backed
`Dashboards.Contracts.*` schemas are rows exposed on purpose as the feature's surface; CT leaves them and the rule
allows `use Ecto.Schema` in Contracts. Size S. Why now and not at AZ: the other apps compile against Contracts
only, so a Contracts module that drags a same-layer internal makes the next extraction's surface unclear.

### 8.4 Same-layer cross-feature internals: not a rule

About 410 references (control 135, data 163, management 102, platform 11) across about 100 features, the most
referenced being `Control.Commanding` (38), `Data.Runtime` (38), `Data.Telemetry` (34), `Control.Contacts` (31),
`Control.Providers` (27). Mix cannot see them, every one is a design change like those of Z1, and the
DEC-Z1-S3-1 stance (same-layer features may share internals when no schema or table is crossed) was a
deliberate relief. Recommendation: no rule; print `same-layer internals: N` in the summary so a trend is
visible; revisit if a layer app is ever split again (for example `Management.Dashboards`).

## 9. CI, the gate and dev

**Projects and order.** `mix workspace.run --order postorder` derives order from path deps, so adding apps needs
only their `workspace` tags. Compile and `credo`/`format.all` iterate `@child_apps` (+5). Test order:
platform, management, data, control, reads, cadence, cadence_web, cadence_simulator.

**CI jobs.** Keep the job list. `test-core (n/2)` runs `mix workspace.run -t test -p cadence_platform ... -p cadence
--order postorder -- --partitions 2` with `MIX_TEST_PARTITION=n`, so each shard pays one setup and runs every
layer's share (T1 measured 20 s, 2 m, 1 m 37 s, 38 s and 48 s per layer: per-layer jobs would each pay about 2.5
minutes of setup for under two minutes of tests). `test-web`, `test-packages` (drop `mix test.planes`),
`questdb-integration` and `ingest-journal-off` change `working-directory` to `apps/cadence_data` (where those
tags live; the matrix tag check greps `apps/cadence_data/test`). `console-e2e` and `rest-seed-smoke` use
`mix cadence.db.migrate`. The migration-version step follows 6.2. The `scale` path filter and
`scripts/ci/run_scale_tests.py` list the new directories. Follow-up, not now: `workspace.run --affected` so a
Reads-only change skips Platform's tests.

**Caching.** `CADENCE_DEPS_PATHS` and `CADENCE_BUILD_PATHS` already glob `apps/*/deps` and `apps/*/_build`; locks hash
`apps/*/mix.lock`. Five new builds of 50-60 MB and five lockfiles are the entire cost (each app keeps its own
`mix.lock`, copied from `apps/cadence/mix.lock` and pruned by `mix deps.get`; the hex-audit step already
loops over every project). `scripts/ci/source_index.sh` needs no change.

**`planes/gate`.** The `for dir in apps/cadence apps/cadence_web apps/cadence_simulator packages/*` loop becomes `apps/*
packages/*`; `architecture_check` and the extensions check keep `-p cadence`. Each extraction updates it in the same
commit as the move.

**`dev/stack` and seeds.** The `mix ecto.migrate -r` line becomes `mix cadence.db.migrate`; `ecto.drop -r`
stays; `mise run cadence` still runs from `apps/cadence_web`. Seeds use REST (`dev/seed/*.exs` name no table or
Repo); `dev/sre_observability_demo.exs` uses schema modules (names unchanged). `dev/stack reset` is the
retention plan for dev data.

**Dockerfiles and `.dockerignore`.** The ingress benchmark image copies the whole tree (`COPY . .`) and runs
`mix compile` at the root, whose dependencies (`cadence_web`) pull every layer app: unchanged but for the
migrate call. `.dockerignore` whitelists `!apps/cadence/` and `!apps/cadence/**`; add the five new apps. The
simulator stage copies only simulator and packages and is untouched.

**The ingress benchmark.** `dev/ingress-benchmark/lib/full_flow_runner.ex` replaces
`Mix.Task.run("ecto.migrate", ...)` with `cadence.db.migrate` and keeps naming Data modules; its ephemeral
archives implement Data behaviours from a root-level script, so no layer changes.

**Also touched, by name:** `reloadable_apps` in `cadence_web/config/dev.exs`, `.credo.exs` (`apps/*/plane_test/`),
root `mix.exs` (`@child_apps`, `child_path/1`, `run_scale`, `test.*` runners, the `workspace_command` project
lists), `docs/` and CLAUDE.md in AZ.

## 10. Node plan

All stage 2 nodes are barriers (DEC in the DAG). Sizes: S under half a session, M about one, L long.

| Node | Size | What | Targeted tests (no full suites, DEC-ORCH-10/24) |
|---|---|---|---|
| **CT** (new) Contracts purity | S | the 23 fixes in 8.3, the rule in the checker, `ActorRef` and `FlushTimer` | each moved/changed module's tests; `mix test.platform`; gate |
| **CP** (new) Layer compositions | M | 3.1-3.3: five `Composition` values, `Data.Supervisor`, job-handler collection, `Platform.Retention` and `ScaleSampler` config reads (1.3), remove `RootComposition` from layers | files naming `RootComposition` (5); boot suites; `mix test.platform`, `test.data` (retention and composition tests); gate |
| **TS** (new) Test homes | M | 7.4: re-home about 244 test files and 90 support modules by home app; split the case templates; delete `BootIsolation` | the moved files (all of them, per layer, Postgres headroom check first), `mix test.planes`; gate |
| **DB** | L | `@schema_prefix` on 211 modules, SQL qualification (lib and tests), seven schema-less tables, baselines per layer in `priv/repo/<layer>/` of the single app (`ecto.migrate` with five paths), the two renames, two drops, the schema-aware raw-SQL check, schema-prefix rule, verification script, `dev/stack reset` works | every schema module's tests plus each layer's suite (`mix test.<layer>` x5), then `db.setup.test` from scratch; the equivalence check |
| **AP** `cadence_platform` | L | the app skeleton, `Platform.Application`, its migrations, config namespace, Platform tests and support, gate/CI/workspace/dockerignore/reloadable_apps/mix.exs lists, `cadence.db.migrate` | `mix test` in `cadence_platform` (about 80 files), then `mix test.management/data` in the shrinking monolith |
| **AD** `cadence_data` | L | same for Data (369 lib, 118+ tests), `Data.Application`, QuestDB migrations and tasks, `ccsds` dep | `mix test` in `cadence_data` (plus its `plane_test` no-start files), plus the `questdb` tag run only if a QuestDB is up |
| **AM** `cadence_management` | L | same for Management (484 lib files, the largest), delete `Management.Supervisor`; no `mod:` | `mix test` in `cadence_management` |
| **AC** `cadence_control` | L | same for Control, `Control.Application`, `sgp4` dep, drain hook in the root | `mix test` in `cadence_control` |
| **AR** `cadence_reads` | M | same for Reads (404 lib, 222 tests), `Reads.Application` | `mix test` in `cadence_reads` |
| **AZ** | M | root becomes the thin composition (it already is: only composition modules remain), checker trim (8), docs, ADR-021/025 | gate; `mix test` in `cadence` (about 50 root files) |
| **MS3** | | full gate, CI, e2e (once) | |

Order DB -> AP -> AD -> AM -> AC -> AR -> AZ is **confirmed**; CT, CP and TS are inserted before DB. CT and CP
touch disjoint files and may run together if the orchestrator wants; TS needs both; DB needs TS (it
qualifies SQL in tests after they are homed, and a single database is easier to migrate before the
per-app database split).

**Per-extraction procedure** (identical for AP..AR; each node's report adds its own numbers):
1. Skeleton: `mix.exs` with the deps of 2.1, `.formatter.exs`, `config/{config,test,runtime}.exs` importing the lower
   apps', `workspace` tag, `mix.lock` (via `mix deps.get`), root `@child_apps`, `child_path/1`, gate loops, CI
   paths, `.dockerignore`, `reloadable_apps`, `.credo.exs`.
2. `git mv` of the layer's `lib/cadence/<layer>`, its `priv`, its tests, its support modules (home-app list from TS),
   its Mix tasks. Module names do not change, so `move.exs` has nothing to rename; the node commits
   `planes/scripts/<NODE>/paths.txt` (old dir -> new dir) so the orchestrator can replay the move.
3. Rewrite the layer's config keys to its namespace with `planes/scripts/<NODE>/config_keys.exs`; `grep` closes.
4. `apps/cadence` (still holding the layers above) adds the new dependency. Compile `-W` everywhere:
   a failure means stage 1 missed an edge; fix it in the right layer, never with a dependency.
5. Targeted tests as in the table above, one app at a time (Postgres headroom first).
6. Per-app database name and `db.setup.test` alias; the boot test of 2.2.

**Tests that need a higher app** stay in the shrinking monolith until their home app exists (TS puts them in
`test/cadence/<home>/` already), so each extraction moves the directories whose home it is and nothing else.

## 11. Risks

- **Dev-mode partial failure** (2.2): a crashed layer app stops alone under `mix phx.server`. Acceptable; a
  watchdog in `Cadence.Application` that stops the node when a layer app stops is a few lines if wanted.
- **Config rewrite long tail** (2.4): about 330 sites; dynamic-key helpers and `config :cadence_web` entries
  that carry `:cadence` keys (web's `runtime.exs` has 20 such lines) need hand edits. The namespace rule
  catches leftovers.
- **Test homes are a lower bound** (1.3): text scan; inversion keys and ports are invisible to it. TS finds the
  rest by running; an inverted call without its implementation fails loudly in the lower app.
- **Compile and cache volume** (1.4): 1.7 times today's total work; each app compiles lower apps itself. Wall time
  is bounded by the slowest build, not the sum, in CI jobs that run apps in parallel.
- **Migration folding at landing** (6.5): any migration merged to develop after e2f5de614 must be re-baselined.
- **Postgres limits**: 5 databases per slot (about 30-220 MB each) and one more `CREATE SCHEMA` per layer. The
  100-connection budget is unchanged because apps run one after another.
- **Trigger and function qualification** (1.4): missing a body leaves a trigger that fails only on write. The
  verification script lists every function body that mentions a table name.
- **Cluster/runtime**: `libcluster`, `:os_mon` and the OpenTelemetry exporter now start under different apps; the
  `dev/otp_cluster` suite (`mix test.cluster`) is the check and belongs in each extraction's targeted run for Data.

## 12. Decisions to log on approval

- DEC-S0-1: composition home is the thin `cadence` root; each layer is an OTP application with `mod:`; Management has none.
- DEC-S0-2: one Repo, `@schema_prefix`, no `search_path`; grants are a recorded follow-up.
- DEC-S0-3: per-layer baselines, versions `20261213000001..05`, two renames, two drops.
- DEC-S0-4: per-app config namespaces; inversion values only in composition config.
- DEC-S0-5: test homes by needs, per-stack test databases, nodes CT, CP, TS before DB.
- DEC-S0-6: Contracts purity becomes a rule; same-layer internals do not.

## Questions for the orchestrator

1. Approve inserting **CT, CP and TS** before DB (CT and CP may run together). Without CP nothing extracts; CT is
   the only optional one.
2. Approve **per-app config namespaces** (about 330 scripted edits across the extraction nodes) over keeping
   `config :cadence`; the second is cheaper now and leaves config reads invisible to Mix.
3. Approve **two renames and two orphan drops** (6.4) or name others.
4. Confirm **grants as a follow-up** (no second Repo in stage 2).
5. Confirm that **Management gets no `mod:`** and `Management.Supervisor` is deleted (T1's note).
6. Do you want the DEC-ORCH-20 `ActorRef` split inside CT, or left as a recorded issue (the purity rule does not see it)?
7. Landing: the user decides when stage 1/2 land; the baselines then fold in whatever migrations develop gained.

## Follow-ups (approved answers, DEC-ORCH-25)

- Grants / read-only Reads role: follow-up with a second Repo; see `planes/LANDING.md`.
- Config namespace per node: AP platform, AD data, AM management, AC control, AR reads, AZ root keys; web and simulator
  tests change in the node that owns the key.
- CP owns the three wrong-way config reads and the nine inversion keys; CT owns the `ActorRef` split.
- DB: nine trigger-function bodies qualified, a test that each trigger fires after the move, index and constraint
  names of the two renamed tables (`ops_dashboards_pkey`, `ops_dashboards_scope_idx`). The two dropped orphans are
  named only by `baseline.sql`.
- Management's boot test asserts it starts nothing.
