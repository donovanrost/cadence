# AZ Enforcement final
Status: DONE

## What changed
- Strict areas are the only mode: cross-area, role, cycle and unmapped findings always fail; `--areas-strict`, `area_policy.exs`, `AreaMap.strict_areas/1` and the pending-targets line are deleted (DEC-AZ-1). `scripts/gate` also requires the `Architecture areas:` counts at zero.
- Surface rule across areas; DEC-E1-3's runtime-role exemption removed, plug-ins (`Cadence.<Area>.<Feature>.Runtime.*`) only (DEC-AZ-2). 20 findings fixed: 8 modules promoted to one-module features or Contracts and 3 Telemetry modules moved under `Storage.Runtime.*` (move tool, `areas/scripts/AZ/moves.txt`); `Commanding.Uplink` split into `Uplink` (encode) and `Uplink.Runtime.Transmission`; `Storage.Runtime.PluginSinks` holds the engine calls of the no-runtime write path.
- Same-area joins in any role; `read_referenced` is cross-area only; ports deleted: `ephemeris_pairs`, `provider_delivery_generations`, `derived_point_catalog` (DEC-AZ-3).
- Sibling-internal references: informational count line (482 file edges, 200 feature pairs) always printed; the `info:` rows only with the new `--siblings` flag (`Areas.listed/2`, unit tested) (DEC-AZ-4).
- Plane vocabulary removed from the checker and its tests (DEC-AZ-5).
- `git diff --shortstat areas/integration...HEAD`: 95 files changed, 963 insertions(+), 1103 deletions(-).

## Area findings
0 cross-area, 0 role, 0 cycles, 0 unmapped before and after. Surface findings: 20 after turning the cross-area rule on, 0 after fixes.

## Behaviour
Same statements and calls; wrappers and config indirection removed. Verified by the app suites below.

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: every step green (format, compile --force, credo, workspace.check, extensions, architecture 0, dev scripts, test files compile).

## Targeted tests
platform 371, models 31, fleet 312, ground_network 359, contacts 341, telemetry 638, commanding 458, mission_runtime 325, workspace 1188 (one stale source-path assertion fixed, rerun 7/7), root 557.

## Out-of-scope edits
`scripts/gate` summary parsing (listed). Docs rewritten by the move tool (names only).

## Bugs logged
None.

## Decisions logged
DEC-AZ-1 to DEC-AZ-5.

## Follow-ups / notes for downstream nodes
- DEC-ORCH-3's `Cadence.<Area>.Runtime.*` pattern was not adopted (DEC-AZ-2).
- Config inversion looks for the documented behaviour in any area, not the reader's area or upstream; tightening is a follow-up.
- DOC: CLAUDE.md and architecture docs still mention `--areas-strict`-era wording and plane layers.
- Config-inversion refinement (behaviour in the reader's area or upstream) accepted as a follow-up.
- The web and simulator suites were not rerun (only module renames reach them; compile is green).
