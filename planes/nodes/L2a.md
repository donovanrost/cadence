# L2a Boundary package and wiring
Status: DONE
## What changed
- **Re-verification** (`planes/scripts/L2a/verify_homes.exs`, `library_edges.exs`, `rehomed.txt`): the compiled graph on the post-PF2 tree confirms the L1 design for all 46 re-homed files and all 50 library files. The 50 library files have no edge into a re-homed file; their only edges out of the library set are the ones the design lists (7 `-> Ids`, `SecretMetadata`, `RedactedJson`, `PlanIndex`). One row differs only in timing: `SourceHealthEvent` and `SourceWatermarkEvent` (DEC-L2a-1).
- **MAP** (own commit, one line per row): the 46 rows got their plane and node; the 50 library rows got their package's node (L2b 18, L2c 19, L2d 13). `planes/MAP.tsv` has no `L2` row left.
- **Baseline**: the 25 `L2` entries re-tagged by their source's MAP node; 23 removed (11 resolved by the re-homing, 12 by the move), 2 remain (`SemanticRuntime -> PlanIndex` L2b, `GroundNetworks.Validation -> RedactedJson` L2d). Total baseline 440 -> 417.
- **Skeletons and wiring** for `cadence_boundary`, `cadence_semantics`, `cadence_capabilities`, `cadence_flight_types`: `mix.exs`, committed `mix.lock`, `.formatter.exs`, `.gitignore`, `test/test_helper.exs`, `test/support/unit_case.ex`, `lib/.gitkeep` (L2b-d delete it with their first file); deps in `apps/cadence` (all four), `apps/cadence_web` (boundary, capabilities, flight types), `apps/cadence_simulator` (boundary, capabilities), `cadence_catalog` (boundary); root `@child_apps` and `child_path/1`; CI `test-packages` steps; `.dockerignore`; ingress-benchmark Dockerfile (boundary and capabilities, the two the simulator needs); dev reloadable apps; README list.
- **cadence_boundary**: `Cadence.Boundary.{Ids, ContractNormalization, Fingerprint, SecretMetadata, ContentBasis}`. Moved by `planes/scripts/L2a/moves.txt` (252 files rewritten), then `planes/scripts/L2a/relocate.sh` (`git mv` into the package, MAP rows dropped), in separate commits. `Catalog.Ids` deleted; its 4 callers use `Boundary.Ids`. `JSONBoundary` is `Cadence.Platform.JSONBoundary` (and its test moved with it).
- **LibraryPurity** (`Cadence.Platform.Architecture.LibraryPurity`, called from `mix cadence.architecture.check`, 8 tests): see DEC-L2a-4.
- `git diff --shortstat planes/integration...HEAD`: 305 files changed, 1311 insertions(+), 430 deletions(-)

## Wrong-way edges fixed
23 removed from the baseline (the DAG's 23): 16 `-> Ids`, `DataSource -> SecretMetadata`, `SourceCapabilities` and `SourceWatermark -> ContractNormalization`, `SourceHealthEvent` and `SourceWatermarkEvent -> Fingerprint`, `DeploymentStatus -> Jobs.Job`, `Facts -> EventBus` (the last two by re-homing to control and management; the rest because the targets are libraries now).

## Re-homed rows
All 46 per the design table (4.5), no verdict changed. Only `SourceHealthEvent` and `SourceWatermarkEvent` are held at `library`/C7 until EV lands (DEC-L2a-1). `JSONBoundary` is node L2a, layer platform. `Applications.Status` is `reads` (R1).

## Gate
`planes/gate backend`: every step green: format, compile `--force -W` (all 11 projects), workspace.check, extensions check, architecture check (0 new edges, 0 stale, library purity 0), dev scripts, and test-file compile in every app and package. The first full run failed `credo --strict` on one nested-module alias in the new test; fixed, and `credo --strict` then exits 0 (re-run alone, not the whole gate).

## Targeted tests
- `packages/cadence_boundary`: 4 passed (`ids_test`); `packages/cadence_catalog`: 89 passed (includes the moved `content_basis_test`); the three other new packages have no tests yet (`mix test` runs, no tests).
- `apps/cadence`: `library_purity_test` (8), `json_boundary_test`, `stored_hash_guard_test`, data-source/health/watermark/binding-set/derived-telemetry/provider-grant test files (17 files, 120 tests), all pass. `apps/cadence_simulator`: `catalog_database_test` passes.
- Not run: the ~250 other files whose only change is a module name.

## Out-of-scope edits
- `packages/cadence_catalog/lib/cadence/catalog/importer_descriptor.ex`: defines `catalog_family` instead of naming the app module `Cadence.Catalog.Artifact` in a typespec (LibraryPurity found it).
- `apps/*/mix.exs`: `override: true` on `cadence_catalog` (DEC-L2a-3).
- Module-name and alias rewrites in every caller (move tool).

## Bugs logged
None.

## Decisions logged
DEC-L2a-1 to DEC-L2a-5.

## Follow-ups / notes for downstream nodes
- **L2b**: remove `nimble_parsec` from `apps/cadence/mix.exs` when the parser leaves; `cadence_semantics` already declares it and `decimal`. Delete `packages/cadence_semantics/lib/.gitkeep` with the first file.
- **L2c, L2d**: delete their `lib/.gitkeep`. The move tool renames within a project only: copy `relocate.sh` as the pattern (it also drops the moved MAP rows).
- A package module defined under `Cadence.<Layer>.` fails LibraryPurity; the new roots are `Cadence.Semantics`, `Cadence.Capability`, `Cadence.Flight`, `Cadence.Boundary`.
- `cadence_boundary` takes `jason` (ContentBasis); `Cadence.Catalog.*` and `Cadence.Telemetry.*` names exist in both `cadence_catalog` and `apps/cadence`: LibraryPurity treats a name the package also defines as the package's own.
- When EV merges: flip `SourceHealthEvent` and `SourceWatermarkEvent` to layer `data` in MAP (DEC-L2a-1).
- `verify_homes.exs` selects rows by node `L2`; it ran on the pre-edit MAP and now prints nothing (`NODE=L2b` etc. selects the packages).
