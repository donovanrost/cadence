# S7a Platform flight features home
Status: DONE

## What changed
- Moved with the move tool (`areas/scripts/S7a/moves.txt`, then `git mv` into the owning app, because the tool keeps the app):
  `Platform.PassPredictionJobs` -> `Management.PassPredictionJobs` (ground network), `Platform.EphemerisUploadJobs` ->
  `Control.EphemerisUploadJobs` (ground network), `Platform.PassReviewSettings` -> `Management.PassReviewSettings`
  (contacts), `Platform.ConfigurationSettings` -> `Management.ConfigurationSettings` (fleet), `Platform.PointCatalog` ->
  `Management.PointCatalog` (telemetry). Area map entries moved; `# planned:` comments and header note gone.
- Inversion: archiving a spacecraft (single and bulk) no longer names ground network. New
  `Management.Spacecraft.Contracts.ArchiveListener`, fan-out `Management.Spacecraft.ArchiveListeners`, config
  `:cadence_management, :spacecraft_archive_listeners` (layer.exs), implemented by
  `Management.PassPredictionJobs.SpacecraftArchiveListener`. It runs inline at the old call sites.
- PointCatalog: config key is now `:cadence_management, :derived_point_catalog` (root config, reads test config);
  `PointCatalog.point_ids/2` replaces `LimitDefinition`'s private lookup; `Reads.PointCatalog` declares the behaviour.
- `git diff --shortstat areas/integration...HEAD`: see final message.

## Area findings
Before: 123 cross-area edges, 3 role edges, 1 cycle, 0 unmapped. After: 123 / 3 / 1 / 0. The moves removed no edge
(the Platform features were not mapped to an area, so their callers had none) and added none. The one that would have
been new, `Management.Governance (fleet) -> Management.PointCatalog (telemetry)`, is avoided (DEC-S7a-3).

## Behaviour
Same jobs in the same transactions (listener called where `stage_spacecraft` was; `pass_prediction_test` archive case
passes), same settings sections, defaults and port answers. Config key rename for the point catalog is internal.

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN (HEAD b3dc4f1fe).

## Targeted tests
management (26 files matching archive/pass_review/settings/derived/limit): 57 passed; control (29 files): 176 passed;
reads (58 files incl. point catalog, station geometry, pass review): 424 passed; root providers + composition: 18;
web settings golden, pass review, settings, approval: 18.

## Out-of-scope edits
`Control.Contacts.PassResults` (S2's area): alias line for `PassReviewSettings` only. Docs under `docs/apogee`
renamed by the tool.

## Bugs logged
None.

## Decisions logged
DEC-S7a-1, DEC-S7a-2, DEC-S7a-3.

## Follow-ups / notes for downstream nodes
- Move and fixes are one commit (the tool's rewrites and the listener edits touch the same files).
- S7b: `Management.Settings` sections still name `PassReviewSettings` / `ConfigurationSettings` directly (workspace -> contacts/fleet).
- When `DerivedTelemetryKind` moves to telemetry, it should call `PointCatalog.point_ids/2` and drop its private lookup.
