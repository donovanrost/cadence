# L2b Semantics package
Status: DONE
## What changed
- **Rename** (`planes/scripts/L2b/moves.txt`, exact rules only so the other `SemanticRuntime.*` modules keep their names for D1): `SemanticRuntime` -> `Semantics`, `SemanticRuntime.*` (13 files, `PlanIndex` included) -> `Semantics.*`, `DerivedTelemetry.{Definition,ExpressionEvaluator,ExpressionParser}` -> `Semantics.Derived.*`, `Runtime.MissionModelPlanDecoder` -> `Semantics.MissionModelPlanDecoder`, plus four test modules.
- **Relocation** (`planes/scripts/L2b/relocate.sh`, separate commit): 18 lib files, `PlanIndex`, 7 test files and `positional_semantic_algorithm.ex` into `packages/cadence_semantics`; 19 MAP rows dropped; `lib/.gitkeep` deleted.
- **PlanSource split** (DEC-L2b-2): `Cadence.Semantics.PlanSource` protocol and map-form `PlanIndex` in the library; `Cadence.Data.Semantics.CachedPlan` (ETS form, `entries/3`) in the application.
- **Registry as argument** (DEC-L2b-3): `RegisteredRegistry.configured/0` deleted; `ExtensionCatalog.registered_algorithms/0` added; about 40 callers and tests pass it.
- **Terms** (DEC-L2b-4): loads `:cadence_semantics` modules and the `Cadence.SemanticRuntime.` modules of `:cadence`; the two dev scripts call it.
- `nimble_parsec` removed from `apps/cadence/mix.exs` (nothing else uses it; the package declares it).
- `git diff --shortstat planes/integration...HEAD`: 109 files changed, 749 insertions(+), 531 deletions(-)
## Wrong-way edges fixed
1 removed: `Semantics -> PlanIndex` (was `SemanticRuntime -> PlanIndex`). Baseline 395 -> 394 after the prune (417 at L2a start, other nodes removed more).
## Re-homed rows
None (DEC-L2b-1). `PlanIndex` (D1's row) became a library module plus a data module.
## Gate
`planes/gate backend`: see the final run in the report message; `LibraryPurity` 0, 0 new edges, 0 stale, 0 MAP disagreements.
## Targeted tests
- `packages/cadence_semantics`: 25 passed.
- `apps/cadence`: every test file that mentions Semantics, DerivedTelemetry, SemanticRuntime, ExtensionCatalog, PartitionOwner or MonitoringPlanCache (55 files, 338 tests) pass, plus the 30 files this node changed.
## Out-of-scope edits
- `test/cadence/semantic_runtime/alarm_rules_test.exs`: the pinned golden term was re-encoded with the new struct names (values unchanged); the test asserts the same equality.
- `dev/reflect_orbital/live_contacts.exs`, `dev/chaos/scripts/semantic_sequence_audit.exs`: call `Terms.load_semantic_modules/0`.
## Bugs logged
None.
## Decisions logged
DEC-L2b-1 to DEC-L2b-4.
## Follow-ups / notes for downstream nodes
- D1: moves `Cadence.SemanticRuntime.*` (Terms, Snapshot, Store, Carry, AlarmRules, ...) and updates the `Terms` prefix; `CachedPlan` is already `Data.*`. Benchmark `PlanSource.monitoring_for/3` once.
- The move tool rewrites string literals that equal a module prefix (it changed `Terms` and the dev scripts wrongly); check strings after a prefix-like exact rule.
- The move tool cannot rewrite module names inside encoded terms (the golden term); look for `Base.decode64!` pins when renaming structs.
