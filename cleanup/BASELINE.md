# Gate baseline

`cleanup/gate all` (with `GATE_ALL_TESTS=1`, so both frontend test projects run) at the base,
`cleanup/integration` 7b8ac1b5b plus the S1 commit. Nothing is red at the base.

| step | exit | wall |
|---|---|---|
| backend: format.all --check-formatted | 0 | 3s |
| backend: compile every project (--force, warnings as errors) | 0 | 29s (deps already built) |
| backend: credo --strict | 0 | 27s |
| backend: workspace.check | 0 | 1s |
| backend: extensions check | 0 | 2s |
| backend: architecture check (0 new) | 0 | 4s |
| backend: dev scripts compile | 0 | 1s |
| backend: test files compile, apps/cadence | 0 | 21s |
| backend: test files compile, apps/cadence_web | 0 | 5s |
| backend: test files compile, apps/cadence_simulator | 0 | 3s |
| backend: test files compile, packages/{cadence_catalog,ccsds,sgp4,xtce} | 0 | 1s, 1s, 0s, 1s |
| frontend: vp lint | 0 | 2s |
| frontend: vp fmt --check | 0 | 3s |
| frontend: workspace typecheck | 0 | 17s |
| frontend: test:structure | 0 | 3s |
| frontend: lint:structure | 0 | 0s |
| frontend: test:tools | 0 | 3s |
| frontend: apogee-ui tests | 0 | 3s |
| frontend: console tests | 0 | 42s |

Whole gate: about 3 minutes warm. Architecture summary: all 0 edges.

## Test-file warnings (not a gate failure; the gate prints the count)

`mix test --exclude test` compiles every test file. The base has warning lines in test files:
apps/cadence 14 (for example a type warning in
`test/cadence/telemetry/storage/observation_identity_decision_survives_test.exs:46`),
apps/cadence_web 1, packages/cadence_catalog 1, the rest 0. A node should not add to these.

## Notes on how the gate works

- Test files compile through `mix test --exclude test` in each project, which first creates and
  migrates that worktree's own test database (partition `MIX_TEST_PARTITION` from `dev/stack env`).
  It needs Postgres on localhost and about 16 connections for a moment.
- Every project (the workspace root, `apps/*`, `packages/*`) has its own `deps/` and `_build/`.
  The root `deps/` and `_build/` hold only the workspace tooling; they do not help the apps.
- `dev/stack env` writes `CONSOLE_VITE_PORT=11200+slot` into `mise.local.toml`. That breaks
  `frontend/tools/dev-services.test.mjs`, which expects 5181, so the gate runs the frontend
  commands with `CONSOLE_VITE_PORT` and `CONSOLE_VITE_ORIGIN` unset. Anyone running
  `pnpm test:tools` by hand in a worktree with a dev slot sees that one failure.

## Did cloning `_build` save anything?

Measured on a throwaway worktree made by `new-node.sh`, compile step
`mix workspace.run -t compile ... --warnings-as-errors`:

- Fresh worktree, `deps.get` only, nothing cloned: 2m35s, 111 "Compiling N files" lines.
- Fresh worktree with the source's per-project `deps/` and `_build/` cloned (`cp -Rc`): 1m43s,
  29 lines. The big app projects (cadence 1810 files, cadence_web, cadence_simulator) recompile
  anyway, since the cloned `_build` records the source worktree's absolute paths.

So the clone saves about a third (dependencies, not the apps). The script keeps it, but only for a
project whose source copy exists. The orchestrator's own checkout has no per-project `_build`
(only the root one), so a clone from it saves nothing; build the apps once there, or clone from a
node worktree, to get the saving.
