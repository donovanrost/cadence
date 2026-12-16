# DB Per-area schemas and baselines
Status: DONE

## What changed
- **Eleven schemas, 220 tables, two views.** One Postgres schema per area that owns tables: `platform` 16, `mission_runtime` 28, `models` 18, `fleet` 35 (plus the views `fleet_spacecraft_directory` and `fleet_source_endpoint_directory`), `data_connections` 10, `ground_network` 24, `contacts` 10, `contact_planning` 28, `telemetry` 28, `commanding` 8, `workspace` 15. Attention owns no table, so it has no schema. `@schema_prefix` of all 222 schema modules, every raw SQL string and `prefix:` option (about 280 qualifiers in 81 files), and the tests' fixtures follow.
- **One baseline per area**, in the area's app: `apps/cadence_<area>/priv/repo/<area>/{baseline.sql,migrations/<version>_<area>_baseline.exs}`, versions `20261217003801..11`. S5b's `organization_audit_*` and S6's directory views are folded in and their migrations deleted; the per-layer baselines under `apps/cadence_platform/priv/repo/{management,data,control,reads}` are deleted.
- **Tooling** (`scripts/db/`): `schema_map.tsv` (`table schema owner was kind`, 222 rows) and the new `function_map.tsv` (13 trigger functions); `map_to_sql.sh`, `generate_baselines.sh` and `verify_baselines.sh` derive from the per-layer tree at `OLD_REF=e26296bab` and write or check the eleven baselines; `common.sh` computes each area app's stack from `apps/*/mix.exs`. `add_schema_prefix.py` and `qualify_sql.py` (one-shot rewriters of the ADR-025 node) are deleted.
- **`Repo.migration_paths/0`** takes `priv/repo/<area>/migrations` of every area app on the code path, in baseline order (`:code.priv_dir/1` returns an error for an app that is not a dependency). `mix cadence.db.migrate`, the release `Repo.migrate/0` and every app's `mix test` alias use it; `config/test_partition.exs` comment updated.
- **Test databases are stacks.** `cadence_test_<app>_<p>` holds the area's schema and those of the areas it depends on (checked on the databases the runs created: attention `platform`; models `models platform`; fleet `fleet mission_runtime models platform`; contacts adds `data_connections ground_network`; commanding and workspace hold nine and eleven); `full` for the root, web and the simulator. All `cadence_test_*` databases and this worktree's dev database (`cadence_dev_areas_db__8`) were dropped and recreated (220 tables).
- **Checker.** `:schema_prefix` is per area (the schema map, else the file's area). The cross-schema rule: a file with an area names only its own area's tables, Platform's and the fleet directory views in SQL strings and string sources (`SqlTables`), and a read-role feature references only its own area's, Platform's and the directory's schema modules (`DependencyBoundary`, `:schema_internal`). The read-role "any table" exemption is gone. `AreaMap.directory_views/0` names the views in `fleet`. New unit tests in `sql_tables_test` (root).
- **Sixteen cross-schema reads found and fixed** (see DEC-DB-4): moved with the move tool (`areas/scripts/DB/moves.txt`): `Fleet.MissionModelApprovals.RevisionRows` -> `Models.ApprovalRows`, `Fleet.SpacecraftViews.ConfigurationCatalogs` -> `Models.CatalogChoices`, `Commanding.UplinkPasses` -> `Contacts.UplinkPasses` (map entries added or re-keyed). New owner functions: `MissionRecords.transport_action_requests/4`, `transport_capability_records/3`; `Telemetry.Query.sample_evidence/3`; `ProtocolAnomalies.relay_refusals/3`; `Replay.run_label/3`; `PacketDefinitions.packet_name/4`. Ground network's ephemeris pairs read `fleet.fleet_source_endpoint_directory` in the same statement.
- Docs touched minimally: `CLAUDE.md`, `docs/dev-environment.md`, `docs/developer-architecture-guide.md` (migration paragraphs), `areas/AGENT_GUIDE.md` rule 8, the CI migration-version step (`last_baseline`).
- `git diff --shortstat areas/integration...HEAD`: see the final message.

## Area findings
Cross-area edges, role edges, cycles, unmapped: 0, 0, 0, 0 before and after (nothing moved between areas except three read-only features inside the owners' areas). The new cross-schema findings: 16 (9 schema-internal, 7 raw SQL) at first run, 0 after.

## Behaviour
- `verify_baselines.sh` is OK: (A) `pg_dump -s` of the baseline-built database equals the mapped per-layer schema byte for byte; (B) a 4,913-fact catalog (tables, columns with type, nullability, default and collation, constraints, indexes, triggers, functions, sequences, views) equals the per-layer one modulo qualifiers; (C) 222 tables and views and 13 functions in the schema the maps name, `public` holds only `schema_migrations`, no trigger calls another area's function (Platform's excepted); (D) every area's stack migrates alone.
- Five foreign keys point at a later area (3 from `contacts.provider_reservations` to `contact_planning`, 2 from `models.mission_model_authored_versions` to `fleet`): the later area's baseline adds them, so the full database keeps every key under its old name and every changeset's constraint mapping stays valid (DEC-DB-2).
- The moved reads are the same statements over the owners' schemas (checked by the callers' suites); Commanding's evidence page does one query per record kind as before; the directory-view read has the same columns (`id` for `source_endpoint_id`).

## Gate
`GATE_BASE=areas/integration scripts/gate all`: every backend step green (format.all, compile --force with warnings as errors, credo --strict, workspace.check, extensions, architecture 0 on every count, dev scripts, test files compile for every app and package). The frontend steps that need `frontend/node_modules` (lint, fmt, typecheck) fail with exit 127 / 1 because this worktree has none (the node set up no frontend, and touched none); `test:structure`, `lint:structure` and `test:tools` pass.

## Targeted tests
Every app from freshly created databases (area apps run on stacks): platform 375, attention 19, mission_runtime 325, models 31, fleet 312, data_connections 55, ground_network 359, contacts 341, contact_planning 339, telemetry 638, commanding 458, workspace 1,188, root 556 (five failures at the first run were this node's own tests, fixed and rerun: 37 in the two files), web 905, simulator 217; `mix test.planes`: all suites succeeded. The area apps that the later refactor touched were rerun after it.

## Out-of-scope edits
- `.github/workflows/ci.yml` migration-version step (`last_baseline`, comment): a version constant that this node changes.
- Prose in CLAUDE.md, docs and AGENT_GUIDE (listed above).
- `apps/cadence/test/cadence/root/platform/persistence/schema_triggers_test.exs` moved from Platform back to the root (DEC-DB-1).

## Bugs logged
None.

## Decisions logged
DEC-DB-1 to DEC-DB-4 in `areas/DECISIONS.md`.

## Follow-ups / notes for downstream nodes
- AZ: the read-role schema-module rule and the SQL-string rule are in; AZ's "tighten the read-role exemption" is therefore done for tables. Its remaining relaxation (in-area joins across features) is untouched.
- CI: `scripts/ci/run_scale_tests.py` and the named CI steps still list apps by the old names; the stack databases are created by `mix test` (`ecto.create`, `cadence.db.migrate`) so no CI step needs a schema list.
- DOC: `docs/architecture/plane-split-decisions.md` is history and still says management/data/control/reads; the prose docs name the five per-layer schemas in places.
- `OLD_REF` (`e26296bab`) is a commit of `areas/integration`; if X2 squashes that history, `generate_baselines.sh` and `verify_baselines.sh` need another ref (or a checked-in copy of the per-layer tree); the committed baselines do not depend on it.
- A new migration goes in its area's `priv/repo/<area>/migrations/` with a version after `20261217003811`; one that adds a foreign key onto a later area's table belongs in the later area.
