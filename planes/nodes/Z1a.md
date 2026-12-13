# Z1a Strict checker
Status: DONE
## What changed
- Deleted `PlaneMap`, `planes/MAP.tsv`, `LegacyContext`, `LegacyRowLedger`, `Baseline`, `planes/wrong_way_baseline.tsv`, `DashboardBoundary`, `SealedFeatures`, the "disagrees" count, `--generate/--prune-baseline`, and `baseline_test`. `Layer.classify/1` is prefix-only. No module in `apps/` needed MAP (0 unclassified); unclassified modules fail.
- `planes/sealed_features.txt` became `planes/unsealed_features.txt` (`UnsealedFeatures`), seeded with 38 features (Management 11, Control 4, Data 11, Platform 12) carrying 1,492 surface edges (776 plane + 716 Platform, as measured). Every other plane or Platform feature is sealed. A listed feature with no surface edge fails (`unsealed_stale`). Reads features are never sinks.
- New `SqlTables` (owners from `__schema__(:source)`, SQL string/heredoc/sigil and `in "tbl"` / `insert_all` scan; Reads reads any table, writes only its own layer's) and `ConfigInversion` (DEC-SP-4), plus `Finding`. Summary line keeps its shape: `dependency boundaries:` then eight counts, all 0; the informational "not yet enforced" line is separate.
- Tests: new `sql_tables_test`, `config_inversion_test`; `dependency_boundary_test`, `layer_test` rewritten (surface rule, Platform sealed, Reads not a sink, stale entry, Reads write fixture, SQL check through analyze, config key without behaviour fails). `planes/scripts/Z1/unsealed.exs` updated. AGENT_GUIDE rule 3 and DAG baseline text rewritten.
- `git diff --shortstat planes/integration...HEAD`: 48 files changed, 1471 insertions(+), 3455 deletions(-). Merged `planes/integration` (T1) cleanly; the architecture tests were not moved by T1.
## Findings fixed
- 8 SQL-table findings (Control.Ephemeris x5, ProviderDeliveryCredentials x3), 45 config-inversion findings (13 keys). See DEC-Z1a-1, DEC-Z1a-2.
- Both statements stay single statements: moved unchanged to `Reads.Ephemeris.Pairs` and `Reads.ProviderDeliveryGenerations`, reached through ports (`:ephemeris_pairs`, `:provider_delivery_generations`).
## Re-homed files
None.
## Gate
`planes/gate backend` GREEN. Architecture summary: 0 on every count; "not yet enforced: 1492 surface edges into 38 features".
## Targeted tests
`test/cadence/platform/architecture` (55), ephemeris, provider delivery credential, inbound delivery TLS, `*generation_test`, scid holds, profile rollout preview: 92 passed.
## Out-of-scope edits
- 13 config keys needed ports (design listed 3); the new behaviours are in DEC-Z1a-2. Ephemeris and delivery-generation SQL moved to Reads (DEC-Z1a-1).
## Bugs logged
None.
## Decisions logged
DEC-Z1a-1 to DEC-Z1a-4.
## Follow-ups / notes for downstream nodes
- `docs/architecture/context-dependency-policy.md`, ADR-025 and `scripts/L2a/*.exs` still name MAP / sealed_features / baseline (hand to Z2b; L2a scripts are history and no longer run).
- Seal nodes: delete your lines from `unsealed_features.txt` (the check fails on a stale line). The new management ports (`Management.Comms.ConfigUsage`, etc.) are non-top modules; consider `Contracts.*` when sealing them. `Platform.Jobs.Handler` documents `execute_enqueued_run/1`; two job types use `execute_enqueued_refresh_run`.
- S2/S4: `Control.Ephemeris` still names `Management.*`? No: its SQL left. `ElementSets` and Comms station refs no longer touched by it.
- Reads write check is clause-level (DEC-Z1a-3).
