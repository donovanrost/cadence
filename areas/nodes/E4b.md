# E4b Fleet app, second half (the `Control.*` and `Reads.*` features)
Status: DONE

## What changed
- Move tool (`areas/scripts/E4b/moves.txt`, from `area_moves.exs fleet`; pure-move commit): 36 rules, 115 modules, 112 files, 316 files rewritten. Second manifest `moves-2-supervision.txt`: `Fleet.ProcessNamespace` and `Fleet.Composition` as features of their own.
- `Fleet.Application` (`mod:`) starts `Fleet.Supervisor` (registry, then mission supervisor); deps on Mission runtime and Attention added. `Control.Supervisor` starts the other four area supervisors; `Missions.Recovery` is started by `Cadence.Application` after every area; `drain_order/1` updated (DEC-E4b-1).
- Registrations (DEC-E4b-2): `generation_observers`, `mission_processes`, `application_status_providers` are `:cadence_fleet`, in the root block (+ Control's test.exs), pinned by `root_config_environments_test`; `:mission_control` (`start_mission_recovery?`) replaces `:control_supervisor`. `configuration_generation` port and `GenerationBuilder` deleted; `changed_spacecraft/3` indirection removed. `contact_scheduler_name` moved to `Control.Schedule.scheduler_name`.
- Seams: top-module functions `Fleet.Configuration.{changed_spacecraft,compositions_in_use}`, `Fleet.ModelPromotion.{source_runtime_basis,command_bases}`; callers use existing `ActivationGenerations.revisions_at`, `ModelPromotion.withdrawn_pins/basis`.
- Tests homed (DEC-E4b-3): 77 test and support files moved (20 by the tool, 57 by `check_test_homes`), some pinned/homed back up where they need the Data runtime case or a Control/Management-registered kind. `fleet` added to `strict_areas`. Boot tests of Fleet and Management updated.
- `git diff --shortstat areas/integration...HEAD`: 361 files changed, 1291 insertions(+), 1081 deletions(-) (before this report).

## Area findings
Before 0 cross-area, 1 role (`Data.Telemetry -> Data.SourceWatermarks`, E9), 0 cycles, 0 unmapped; after 0 / 1 / 0 / 0. Blocking counts 0 (the pure move produced 11 surface and 4 config-inversion findings, fixed as above). `cadence_fleet` depends only on Platform, Mission runtime, Attention, Models.

## Behaviour
Moved bodies unchanged. Differences: Fleet's compatibility checks and submission now always call the generation builder (no "not configured" branch); the contact scheduler's settings are read when a mission starts, not captured at boot (production config is static); recovery starts under the root application (after all areas, as before relative to them).

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN (rerun in full after the last fix).

## Targeted tests
Full suites: fleet 278, management 508, control 1039+1 (one port-collision flake, `ProviderStage3BoundaryTest`, passes alone), reads 1750 (10 excluded), data 480, mission_runtime 325, root 152, web 905, simulator 217, platform 375; `mix test.planes` all pass. `check_test_homes`: 0 in fleet, control, reads, management, data, platform, root (mission_runtime's run fails to compile on a duplicate test module, not from this node).

## Out-of-scope edits
Platform `area_map_test` strict list; `operational_event_vocabularies_test`, `attention_registry_test`, `architecture_runtime_guard_test` app lists; ingress-time-tags doc key name; path fixes in two moved tests.

## Bugs logged
None.

## Decisions logged
DEC-E4b-1 to DEC-E4b-3.

## Follow-ups / notes for downstream nodes
- `check_test_homes` does not see `use Cadence.RuntimeCase` or kinds registered by higher test configs; E9/E10 move `RuntimeCase` and then more tests can drop.
- mission_runtime `check_test_homes` fails on `MissionRuntimeSpecTest` defined in both `test/` and `plane_test/` (older).
- The `:contact_scheduler`/delivery options still come from `:cadence_control` config; E6/E7 move them.
