# Decisions made during the cleanup

## DEC-D1-1: Schema-less dashboard document maps read as the current schema; version 0 is rejected
- Context: the v0_to_v1 / legacy-widgets migration was the only user of source version 0. Nothing writes v0 (Document always carries schema_version 1), but raw maps without the key could still be decoded.
- Choice: a missing `schema_version` is treated as the current version (no migration); an explicit version below or above current returns `{:error, {:unsupported_dashboard_document_schema_version, v}}`.
- Consequence: `DocumentMigration` now has no migration steps, so the migration-snapshot branch in `DocumentStore` (snapshot_kind :migration) is unreachable; see D1 follow-ups.
