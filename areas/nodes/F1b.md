# F1b Fleet outbound fixes
Status: DONE

## What changed
- Move commit (manifest `areas/scripts/F1b/moves.txt`): `Governance.DerivedTelemetryKind` -> `Management.DerivedTelemetryKind`; `Reads.Applications.TelemetryDecomConfigs/Status` -> `Reads.TelemetryDecom.Configs/Status`; `Reads.CommandGroups.GoUnreleased` -> `Control.Commanding.GoUnreleased` (`@ cadence_control`; its test stays in Reads). Hand edits after the tool: the alias collision in `Reads.Applications`, the test module name and path of `go_unreleased_test`.
- `Comms.SourceEndpointReferences` deleted; `SourceEndpoints.existing_refs/2` (same query, empty short circuit); `Governance` calls it.
- `review_contribution/3` (optional) on the participant contract, `ActivationParticipants.review_contribution/3`, `TelemetryDecom.review_contribution/3` (config building moved verbatim out of `Review`); `Review` merges the contributions. `Applications.mission_binding_set_id/1` replaces `TelemetryDecom.binding_set_id/1`.
- `ApplicationDefinition.requests_activation`; `AppStatus` uses it. `Reads.Applications` reads `config :cadence_reads, :application_status_providers` (Reads `layer.exs`). New `Reads.TelemetryDecom.Packets` (was `ConfigurationCatalogs.packets/4`).
- `uses/4` subject `{:revision, [id]}`; Commanding answers `waiting_groups`; `MissionModelApprovals` asks the registry; `Reads.CommandGroups.go_unreleased/4` deleted.
- `ConfigKind.schema/2` and `label/2`; `ConfigFields.schema_field/4`; schema modules `GroundStationSchema`, `TransportSchema` (+ `label/2`), `SpacecraftRouteSchema`, `SpacecraftProfileSchema`, `SpacecraftSchema`; inline in `SourceEndpoints.ConfigKind`, `DerivedTelemetryKind`, `LimitDefinition`. `Reads.ConfigKindSchema` is a dispatcher; `ConfigLabels` asks the kind. `Revision.label/1` replaces `ProfileDetail.catalog_label/1`.
- Derived kind listed first by `Control.Monitoring.ActivationParticipant`, removed from `FleetParticipant`.
- `git diff --shortstat areas/integration...HEAD`: 63 files changed, 1288 insertions(+), 626 deletions(-) (before this report).

## Area findings
Before: 19 cross-area edges, 1 role edge, 1 cycle, 0 unmapped. After: 8, 1, 1, 0. Removed (11): `Governance->Comms`, `ConfigKindSchema->{Comms,GroundStations,Providers,ProfileDetail}`, `ConfigLabels->Comms`, `SpacecraftConfiguration->TelemetryDecom`, `AppStatus/Applications/Spacecraft->TelemetryDecom`, `MissionModelApprovals->CommandGroups`. Left: the four A1 attention edges (E2) and four C1 edges. Blocking counts 0.

## Behaviour
Moved bodies are verbatim. Kind order is unchanged (derived kind sits between fleet's and telemetry's others); `participants_order_test` changed only the module name. Query counts unchanged; the new hops are registry calls. No API shape changes.

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN (HEAD f2bfe7245; the first run was red on format and credo alias order, fixed).

## Targeted tests
management 583 (whole app); control 320 + 26; reads 288; web 94 + 27; root config/extensions/integration 5 + 21; new `transport_schema_test` (3), registry tests for review contribution and revision uses, telemetry participant review test. `root_config_environments_test` pins the new registration in dev and prod.

## Out-of-scope edits
None.

## Bugs logged
None.

## Decisions logged
DEC-F1b-1 to DEC-F1b-5.

## Follow-ups / notes for downstream nodes
- E9: the `:derived_point_catalog` port is now Telemetry-internal and can go.
- E3/E4a: `Reads.ConfigKindSchema` and `ConfigLabels` stay in Fleet; kinds carry their schemas.
