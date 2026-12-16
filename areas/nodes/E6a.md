# E6a Ground network app, first half (the `Management.*` features)
Status: DONE

## What changed
- New app `apps/cadence_ground_network` (`Cadence.GroundNetwork.*`, 14 features plus `AuditSources`, 125 modules, 116 lib files): `mix.exs` (tags `{:layer, :area}`, `{:area, :ground_network}`; Platform, Mission runtime, Attention, Models, Fleet and libraries only; no `mod:` until E6b), `config/{config,layer,test,runtime}.exs`, `test_helper`, boot test. Added to the root `@area_apps` (`plane_test/ground_network`, empty), CI test steps, CLAUDE.md, `test_partition.exs`, dev reloadable apps, chaos Dockerfile. Management, Control, Reads, root and web gained the dependency (simulator test only); the `config.exs` chains of Management, Control, Reads and the root import the area's `layer.exs`.
- Move tool (`areas/scripts/E6a/moves.txt` from `area_moves.exs ground_network --layer Management`, pure-move commit: 14 rules, 124 modules, 115 files, 368 files rewritten; `moves-2-audit.txt`, own step): `Management.Providers` is `ProviderSetup`, `Management.Contacts` is `LinkProfiles`.
- Config (DEC-E6a-1/2): `provider_delivery_issuer` and `provider_delivery_generations` are `:cadence_ground_network` keys (web `runtime.exs`, web/simulator tests, docs, the root block and its pin test updated). The generations port stays until E6b (its implementer is `Reads.ProviderDeliveryGenerations`). The two Fleet-port registrations naming area modules (`Comms.ActivationParticipant`, `PassPredictionJobs.SpacecraftArchiveListener`) are in the root block (renamed, pinned) and in Management's `layer.exs`.
- Audit source (DEC-E6a-3): `Reads.OrganizationAudit.ProviderAccountEvents` is `GroundNetwork.AuditSources.ProviderAccountEvents` (map: `GroundNetwork.AuditSources` read).
- Tests homed (DEC-E6a-4): 22 test files and `ReadyProviderFixtures` in the area, two doubles (`GroundNetwork.TestPorts`, `ProviderDeliveryGenerationsDouble`); `StationAvailabilityTest` stays in Management; one plane test pinned to Management.
- `ground_network` is not in `strict_areas` (E6b adds it).
- `git diff --shortstat areas/integration...HEAD`: 403 files changed, 1488 insertions(+), 1087 deletions(-) (before this report).

## Area findings
Before 0 cross-area edges, 1 role edge, 0 cycles, 0 unmapped; after 0 / 1 / 0 / 0 (the role edge is `Data.Telemetry -> DataConnections.SourceWatermarks`, E9). Blocking counts 0 straight after the move. `cadence_ground_network` depends on no plane app and on no area but Models and Fleet (Mission runtime and Attention come with Fleet).

## Behaviour
Moved bodies unchanged. Differences: only config namespaces of two keys (same values). The `Cadence.Control.Providers` alias in eight Control and simulator files exists because `Management.Providers` no longer takes the `Providers` name. Tests assert what they asserted (names only changed). No persisted module name held a moved name (no `term_to_binary` golden touched). A layer test fixture string was rewritten by the tool to a name whose prefix gives another feature; it now names a Management feature that remains.

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN, run after the last code change (credo exit 0; the first run failed on the alias findings above, fixed).

## Targeted tests
Full suites: `cadence_ground_network` 120, `cadence_management` 368, `cadence_control` 1034 (15 excluded), `cadence_reads` 1750 (10 excluded), `cadence_data` 467, `cadence_platform` 375, `cadence_fleet` 278, root 152, `cadence_web` 905, `cadence_simulator` 217; `mix test.planes` all pass (including the area's boot test). Management plus the area: 488 (486 before plus two boot-test tests... 368 + 120). `check_test_homes`: 0 violations in the area, management, control, reads and root.

## Out-of-scope edits
Platform `layer_test` fixture string; root `operational_event_vocabularies_test` app list; docs and `dev/` scripts that name moved modules (rewritten by the tool); Control and simulator alias fixes above.

## Bugs logged
None.

## Decisions logged
DEC-E6a-1 to DEC-E6a-4.

## Follow-ups / notes for downstream nodes
- E6b: add `GroundNetwork.Application`/`Supervisor` (`mod:`), delete the `provider_delivery_generations` and `ephemeris_pairs` ports (move `Reads.ProviderDeliveryGenerations` and `Reads.Ephemeris.Pairs`), move `Control.GroundNetworkSupervisor`, job handlers, the `provider_event_ingestion`, `pass_prediction_maintenance`, `ephemeris_upload_retries`, `provider_outbound` keys, `OutboundGuard.validate_config!`, add `ground_network` to `strict_areas`, and move `EphemerisUploadFixtures`, `SharedListenerFixtures`, `FakeProviderClient` and the off-convention control/reads/root tests `tests_of.exs ground_network` lists. Drop the double in the area's `test.exs` when the real statement arrives.
- `Cadence.Management.TestPorts` (provider adapter and transport family keys) is duplicated by `GroundNetwork.TestPorts`; E12 can drop one.
