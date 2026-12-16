# E4a Fleet app, first half (the `Management.*` features)
Status: DONE

## What changed
- New app `apps/cadence_fleet` (`Cadence.Fleet.*`, 24 features, 187 modules, 133 lib files): `mix.exs` (tags `{:layer, :area}`, `{:area, :fleet}`; Platform, Models and libraries only; no `mod:` until E4b), `config/{config,layer,test,runtime}.exs`, `test_helper`, boot test, plane test. Added to the root `@area_apps` (`plane_test/fleet`), CI test steps, CLAUDE.md, `test_partition.exs`, dev reloadable apps, chaos Dockerfile. Management, Control, Reads, root and web gained the dependency (simulator test only).
- Move tool (`areas/scripts/E4a/moves.txt`, one pure-move commit with the skeleton; `moves-2-contracts.txt`, own commit): 25 rules, 189 modules, 148 files, 605 files rewritten, map rekeyed. Includes `ModelRevisionDecisions` and `ModelBindings` (F1a), `FleetDirectory` as `Fleet.Directory` (`AreaMap` directory feature list now one name), `Configuration` as `ChangeSets`, `FleetSnapshot` as `Snapshot`.
- Config (section 7, DEC-E4a-1/2): `activation_governance`, `activation_participants`, `spacecraft_archive_listeners`, `application_definitions`, `application_input_sources`, `approval_tightening`, `binding_set_storage_*` and `configuration_generation` are `:cadence_fleet`; the `catalog_revisions`, `catalog_apids` and `composition_pins` ports are deleted (Fleet calls Models: `Catalog`, `CatalogApids`, new `MissionModels.derive_composition_pin/4` and `composition_pin_errors/5`). `root_config_environments_test` pins the five downstream registrations for dev and prod (BUG-X0-1).
- Seams (DEC-E4a-3): Management callers use `Fleet.Spacecraft`, `SpacecraftTypes`, `Applications` top modules (six small additions, no wrappers elsewhere); `ChangeSets.changed_spacecraft/3`; four types moved into `Contracts` (`DecisionRecord`, `ApprovalTightening`, `MissionBindingContribution`, `Document`); `ActivationPolicy.approval_tightening/0` replaces `ApprovalTightening.implementation/0`.
- Tests homed (DEC-E4a-4): 17 test files, a plane test and 6 support modules in Fleet; 3 tests pinned to Management.
- `fleet` is not in `strict_areas` (E4b adds it).
- `git diff --shortstat areas/integration...HEAD`: 651 files changed, 2372 insertions(+), 1990 deletions(-) (before this report).

## Area findings
Before 0 cross-area edges, 1 role edge, 0 cycles, 0 unmapped; after 0 / 1 / 0 / 0 (the role edge is `Data.Telemetry -> Data.SourceWatermarks`, E9). Blocking counts 0 (the pure move alone produced 27 surface and 4 config-inversion findings, all fixed as above). `cadence_fleet` depends on no plane app and on no area but Models.

## Behaviour
Moved bodies unchanged. Differences: the profile kind's APID check no longer has a "reader not configured" branch; the framing hold calls `ChangeSets.changed_spacecraft/3` (same function, same nil-builder answer); `ApprovalTightening.implementation/0` is `ActivationPolicy.approval_tightening/0` (same env key, new namespace). Tests assert what they asserted (only names changed). No persisted module name held a moved name (no `term_to_binary` golden touched; `decision_record_retention_test` and `dev_seed_guard_test` pass).

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN except credo, which was fixed after (two alias-order findings) and re-run: only the `todo(authz)` notes remain (exit 0 on `mix credo --strict`). Format, forced compile, workspace check, extensions check, architecture check (0 new), test-file compile all pass.

## Targeted tests
Full suites: `cadence_fleet` 136, `cadence_management` 426, `cadence_control` 1088 (15 excluded), `cadence_reads` 1958 (10 excluded), `cadence_data` 480, root 152, `cadence_web` 905, `cadence_simulator` 217; `mix test.planes` all pass (new `plane_test/fleet`). Management plus Fleet total 562 (560 before, plus the two boot tests). `check_test_homes`: 0 in fleet, management, control, root; reads keeps its 3 older `too_high` files.

## Out-of-scope edits
`AreaMap` and `Areas` docs (directory list), `dev_seed_guard_test` app list, `cadence_web` dev reloadable apps, `dev/chaos/Dockerfile` (also lacked the three earlier area apps: only Fleet added), `docs/ci/credo-out-of-scope.txt` path, one doc link.

## Bugs logged
None.

## Decisions logged
DEC-E4a-1 to DEC-E4a-4.

## Follow-ups / notes for downstream nodes
- E4b: add `Fleet.Application`/`Supervisor` (`mod:`), the Mission runtime and Attention dependencies, `:mission_processes`, `generation_observers`, delete `configuration_generation` and `ChangeSets.changed_spacecraft/3`'s indirection, add `fleet` to `strict_areas`, and add `:cadence_fleet` job handlers if any. The off-convention tests listed by `tests_of.exs fleet` (28 files in control/reads/management) need Control or Reads and move with E4b or their features.
- `chaos/Dockerfile` and the dev reloadable list still omit `cadence_attention` and `cadence_models` (older nodes).
- `Fleet.Governance` is 1230 production lines (limit 1000; a warning, not a finding).
