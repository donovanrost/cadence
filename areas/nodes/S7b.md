# S7b Settings sections and the Applications split
Status: DONE (with 4 new cross-area edges, see Area findings)

## What changed
- Move commit (manifest `areas/scripts/S7b/moves.txt`, 17 modules): `Applications.PacketBindings.*` -> `Management.PacketBindings.*`; `Applications.PacketBinding{,Configuration,Resource}` -> `Management.PacketBindings.Contracts.*`;
  `Applications.TelemetryDecom.*` -> `Management.TelemetryDecom.*`; `Applications.Contracts.TelemetryDecomConfig` -> `Management.TelemetryDecom.Contracts.TelemetryDecomConfig`;
  `Management.ApplicationInputs` -> `Management.PacketBindingInputs`; `Settings.PassReviewSection` -> `PassReviewSettings.Section`; `Settings.ConfigurationSection` -> `ConfigurationSettings.Section`;
  `Settings.ApprovalAccess` -> `ActivationPolicy.ApprovalAccess`. The move commit also holds the area-map edit (it does not compile alone; callers follow in the next commits).
- `Applications` is Fleet's framework only; its `decom_*`/`compile_decom_*`/`list_revision_apid_rows` forwards are deleted and callers (Control review, activation participant, Reads) call `Management.TelemetryDecom` directly.
- `Registry.all/0` reads `:application_definitions` (new `Contracts.DefinitionSource`); `TelemetryDecom` registers itself.
- New `Management.ApplicationInputs` (fleet) folds `:application_input_sources` (new `Contracts.InputSource`); `PacketBindingInputs` is the only source (DEC-S7b-2).
- Settings: new `Contracts.SettingsSectionSource`, `:settings_sections` config; `SettingsSectionDefinition` gained `fields`, `field_flags`, `listed`. Registrars: `ActivationPolicy.SettingsSections`, `PassReviewSettings.SettingsSections`,
  `ConfigurationSettings.SettingsSections`. `Settings` and `ConsoleSettings` no longer name `PassReviewSection`, `ActivationPolicy`, `ApprovalAccess`, `ConfigurationSection` or carry a field table. New `Settings.list_sections/2`.
- `git diff --shortstat areas/integration...HEAD`: see the final message.

## Area findings
Before: 101 cross-area edges, 1 role edge, 1 cycle, 0 unmapped. After: 105 / 1 / 1 / 0. Removed: none counted (Settings/Applications had no listed edges). Added (4), all Fleet -> Telemetry:
`Control.SpacecraftConfiguration -> Management.TelemetryDecom` (Review builds the decom binding set contribution and its `binding_set_id`), `Reads.Applications`, `Reads.AppStatus`, `Reads.Spacecraft -> Management.TelemetryDecom`
(decom status, pending-request key, APID rows for the spacecraft configuration screen). Avoided by the input-source fold: `Control.Configuration`, `Control.SpacecraftConfiguration`, `Management.SpacecraftDrafts -> PacketBindingInputs`.

## Behaviour
Settings list, order (governance, pass review, installed apps; configuration only in the console view), defaults, field specs and per-viewer flags are the same: `settings_sections_golden_test`, settings/approval API tests pass unchanged.
One deliberate difference: the console view no longer reads the governance snapshot and history just to get the section list (`Settings.list_sections/2` does the same read authorization). Application order (decom, cfdp) and
the single-source basis hash are unchanged (`stored_hash_guard_test`, bases test).

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN.

## Targeted tests
management 122 (decom, packet bindings, stored hash guard, approval access, capability, selection/compositions, applications, governance); web 54 (settings golden/API/approval, dashboard settings, audit, contact grant,
spacecraft app/workspace, activation changes, profile detail); control 303 (management, monitoring); reads 142 and root 142 (files mentioning decom/packet bindings/AppStatus/Settings).

## Out-of-scope edits
Aliases in Control review/generation/activation participant and Reads app_status/applications/configuration_catalogs for the renamed modules.

## Bugs logged
None.

## Decisions logged
DEC-S7b-1 to DEC-S7b-4.

## Follow-ups / notes for downstream nodes
- The 4 remaining edges need Telemetry-side participation: the decom contribution at spacecraft-configuration review as a Control telemetry participant step, and Reads status/APID rows as a telemetry read feature
  (`Reads.Applications.TelemetryDecom{Status,Configs}`, `Readiness` use it too). The Reads three fall under MS1's "Reads screen queries" allowance.
- `DerivedTelemetryKind` re-home (S1c note) still open. `PacketBindings` is 1144 lines (checker warns, pre-existing).
