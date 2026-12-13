# SP2 SCID routes push
Status: DONE

## What changed
- `config :cadence, :scid_routes` and the whole data -> control -> management pull are deleted. The data plane holds routes and never reads them from anywhere else.
- Contracts in `Data.Protocol.Contracts`: `ScidRoutes` (moved from `Data.Protocol`, manifest `planes/scripts/SP2/moves.txt`), new `ScidRoutesBasis` (organization, mission, `issued_at`, routes by source endpoint id, `content_sha256`; `compare/2` gives `:newer | :unchanged | :older`), `UpdateScidRoutes`, `ScidRefused`.
- Data: `Data.Runtime.Missions.update_scid_routes/2` stores the basis in `MissionAdmission` (DEC-SP2-1) and casts it to the running source-endpoint partitions; a partition reads it locally at init and at each activation. `ScidRoutesCache` lost `module/0`, `fetch/2`, the app-env read, the three clocks and the `{:active_sources, _}` call (deleted from the admission). It gained `apply_basis/3` and `take_refusal/1`. The partition publishes `ScidRefused` (at most every 5 s) on its own topic (`Facts.publish_scid_refused/1`).
- Control: `Control.ScidRoutes.build_many/4` replaces `build/3` (3 reads for any number of endpoints, restricts origins to the generation's sources). New `Control.ScidRoutes.Reconciler` (child of `Control.MissionRuntime`, before the mission reconciler): pushes before a generation is applied (`MissionRuntimeReconciler.apply_state`), every 60 s, on `:spacecraft_configuration_changed` (coalesced 1 s), and on `ScidRefused` (only the refused endpoints are read again).
- Replay: `ReplaySpec.scid_routes`, built by `Control.Replay`; `ReplaySession.process/3` takes `scid_routes:` (DEC-SP2-5). Without it a replay of a relay would have stopped routing.
- `git diff --shortstat planes/integration...HEAD`: see final message.

## Wrong-way edges fixed
- The baseline had no SCID entry (the pull was hidden: a config key naming a control module). Count removed: 0. The hidden edge it stood for (`Data.Runtime.PartitionOwner.ScidRoutesCache` -> `Control.ScidRoutes` -> management) is gone; `grep scid_routes config` is empty.

## Re-homed rows
- `Data.Protocol.ScidRoutes` -> `Data.Protocol.Contracts.ScidRoutes` (MAP row updated by the tool). `Control.ScidRoutes` stays (C5's row).

## Gate
`planes/gate backend`: GREEN (format, compile -W all projects, credo --strict, workspace/extensions check, architecture check 0 new, test files compile).

## Targeted tests
101 passed in one run: `scid_routes_cache_test` (rewritten: pushes a basis), `control/scid_routes_test` (+ three reads for many endpoints, `active` restriction), `control/scid_routes/reconciler_test` (new: push, refusal reads only the refused endpoint, coalesced config change, clock, no generation, build failure), `missions_scid_routes_test` (new), `monitoring_replay_ids_e2e_test` (new first-partition ordering test; the two SCID tests now wait for the push; the ordering test was checked to fail with the push moved after the apply), `replay_session_relay_test` (passes routes), `relay_handoff_e2e`, `ingress_journal_scid_check`, `mission_coordinator`, `mission_runtime_reconciler`, `mission_runtime_admission`, `scid_routing`, `data/replay_test`. Also ran the relay/replay/supervision set (103 tests) once before the replay fix: only the two replay-session tests failed, now fixed. Postgres headroom checked (6 connections).

## Out-of-scope edits
- `Data.Replay.Contracts.ReplaySpec`, `Data.Runtime.ReplaySession`, `Control.Replay` (DEC-SP2-5): needed, because replay sessions had no other source of routes.
- `Data.Runtime.Facts` gained the scid-refused topic; `SourceRuntimeBases.endpoints/1` added.

## Bugs logged
None.

## Decisions logged
DEC-SP2-1 (basis in `MissionAdmission`, not the coordinator: a partition starts inside the coordinator, so reading the coordinator at init would deadlock), -2 (push before apply), -3 (refusal topic), -4 (config-change trigger), -5 (replay routes).

## Follow-ups / notes for downstream nodes
- A relay-set edit (`SourceEndpoints.write_relay`) announces nothing; it takes effect on the 60 s clock. Announcing it would make it prompt.
- A spec with no `source_runtime_bases` (unit tests only) pushes an empty basis: nothing is checked.
- After a control reconciler restart the first tick reads the data plane's applied spec to learn the sources (`Missions.applied_spec/2`); the data plane keeps its basis meanwhile.
- Z1: `Control.ScidRoutes` is still C5's row; `Control.ScidRoutes.Reconciler` is the only control module that calls `Missions.update_scid_routes/2`.
