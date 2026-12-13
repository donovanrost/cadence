# Z1c Composition ports
Status: DONE
## What changed
- New `Cadence.Platform.ExtensionPorts` (behaviour with seven callbacks plus accessor; moduledoc carries `Inversion (DEC-SP-4): config :cadence, :extension_ports`); `Cadence.ExtensionCatalog` declares `@behaviour` it; config key `:extension_ports` in `apps/cadence/config/config.exs`.
- 19 layer files (data 7, reads 9, management 3, control 3 files; 20 callers incl. readiness) now call `ExtensionPorts` instead of `ExtensionCatalog`.
- New test `apps/cadence/test/cadence/platform/extension_ports_test.exs`: default resolves the catalog; a stub implementation can be configured.
- `git diff --shortstat planes/integration...HEAD`: see final message.
## Findings fixed
- Every layer reference to `Cadence.ExtensionCatalog` (about 21 call sites) removed.
## Re-homed files
None.
## Gate
`planes/gate backend` GREEN (credo 0, architecture 0 on all counts).
## Targeted tests
23 test files for every changed caller plus the new one: 179 passed. `mix test.platform`: 1 passed.
## Out-of-scope edits
None. Tests and mix tasks still call `ExtensionCatalog` directly (composition code and its own tests).
## Bugs logged
None.
## Decisions logged
DEC-Z1c-1.
## Follow-ups / notes for downstream nodes
- Remaining `RootComposition` references from layers (allowed by Z1z, left unchanged): control 13 lines in 1 file (`control/supervisor.ex`), data 10 in 1 (`data/runtime/supervisor.ex`), reads 9 in 2 (`reads/supervisor.ex`, `reads/dashboards/supervisor.ex`), platform 6 in 2 (`platform/supervisor.ex` plus the `Layer` composition list), management 0. All are supervisors.
- No other layer references to `Cadence.Application`, `Smoke`, `Mix.Tasks` or `CadenceWeb` except doc text (control/data_source_writes.ex moduledoc, platform/retention.ex moduledoc).
