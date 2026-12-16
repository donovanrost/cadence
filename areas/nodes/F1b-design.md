# F1b design: Fleet outbound fixes

Status: DESIGN (nothing implemented). Base: `areas/integration` f4e0d2e0d. Brief: X0 design section 9 "F1b" and the F1
rows of section 8.

## 0. Summary

Today's checker (`MIX_ENV=test`, `apps/cadence_web`): `19 cross-area edges, 1 role edges, 1 cycles, 0 unmapped`. F1b owns
11 of the 19, all with source `fleet`:

| # | Edge (source -> sink) | Files | Removed by |
|---|---|---|---|
| 1 | `Management.Governance -> Management.Comms` | 1 | 2 (source endpoint refs) |
| 2 | `Reads.ConfigKindSchema -> Management.Comms` | 2 | 5 (schema callback) |
| 3 | `Reads.ConfigKindSchema -> Management.GroundStations` | 1 | 5 |
| 4 | `Reads.ConfigKindSchema -> Management.Providers` | 1 | 5 |
| 5 | `Reads.ConfigKindSchema -> Reads.ProfileDetail` | 1 | 5 (`Revision.label/1`) |
| 6 | `Reads.ConfigLabels -> Management.Comms` | 1 | 6 (label callback) |
| 7 | `Control.SpacecraftConfiguration -> Management.TelemetryDecom` | 2 | 3 (`review_contribution/3`) |
| 8 | `Reads.AppStatus -> Management.TelemetryDecom` | 1 | 4 (definition flag, binding set id on `Applications`) |
| 9 | `Reads.Applications -> Management.TelemetryDecom` | 2 | 4 (registered status providers, telemetry reads move out) |
| 10 | `Reads.Spacecraft -> Management.TelemetryDecom` | 1 | 4 (`packets/4` moves to the telemetry read feature) |
| 11 | `Reads.MissionModelApprovals -> Reads.CommandGroups` | 1 | 7 (`uses/4` subject `{:revision, ids}`) |

Expected after F1b: **8 cross-area edges** (the four A1 `AttentionIssue` edges, E2's, and C1's four), 1 role edge, 1 cycle,
0 unmapped. The cycle stays until C1 and E2. Blocking counts stay 0.

Also in scope (no area edge, from the brief): `DerivedTelemetryKind` moves to Telemetry and is listed by Telemetry's
participant, not `FleetParticipant`.

Not split: the pieces touch disjoint modules except the participants registry (see section 9).

## 1. Decisions that differ from the brief (for the orchestrator to confirm)

- **`schema/2`, not `schema/0`.** Three kinds need the tenant to build their form (`ground_station` provider options,
  `spacecraft_profile` catalog revisions, `spacecraft`/`spacecraft_route` profile, station, transport choices). A
  `schema/0` would need a second callback for the choices. One callback `schema(organization_id, mission_id)` returns the
  same field maps `ConfigKindSchema.fields/3` returns today; static kinds ignore the arguments. (DEC-F1b-1)
- **`label/2` is the per-kind decoration of changed paths**, not a path-to-label lookup. The path labels already come from
  `schema/2` (the edit schema wins) merged over `fallback/1` (only `spacecraft`, `spacecraft_profile`,
  `spacecraft_override`: all Fleet kinds, so `fallback/1` stays in `ConfigLabels`). The one thing in `ConfigLabels` that
  is another area's is the transport listener wording (`listener_labels/2`, `ListenerChoice`), which becomes
  `Transport.label(item, fields)`. (DEC-F1b-2)
- **`uses/4` subject `{:revision, [revision_id]}`** (a list like every other subject), not `{:revision, id}`. Only the
  caller passes one id.
- **`Reads.Spacecraft` is fixed by a move, not a registration.** The one function that names `TelemetryDecom`
  (`ConfigurationCatalogs.packets/4`, "the APIDs of a catalog revision's telemetry plan") is Telemetry's read; a registry
  with one caller would only hide it. It moves to `Reads.TelemetryDecom.Packets`; the one web caller changes. (DEC-F1b-4)
- **`Reads.AppStatus` asks the definition, not the key.** `ApplicationDefinition` gains `requests_activation: boolean()`
  (default false; `TelemetryDecom` sets true), replacing `key == TelemetryDecom.application_key()`. (DEC-F1b-3)

## 2. `SourceEndpointReferences` into `Management.SourceEndpoints` (edge 1)

`Cadence.Management.Comms.SourceEndpointReferences.existing/2` is `FleetDirectory.existing_source_endpoint_ids/2 |>
MapSet.new`, short-circuited on `[]`. Its only caller is `Governance` (`governance.ex:233`). Same table, same
`WHERE mission_id AND source_endpoint_id IN`.

- `Management.SourceEndpoints` gets `existing_refs(mission_id, refs) :: MapSet.t(binary())` with the `[]` short circuit and
  the same one query (it has `existing_source_endpoint_ids/2` on `SourceEndpointRow` already; `existing_refs` wraps it).
- `Governance` calls `SourceEndpoints.existing_refs/2`; the alias of `Comms.SourceEndpointReferences` goes.
- Deleted: `apps/cadence_management/lib/cadence/management/comms/source_endpoint_references.ex` (searched: no test, no
  config, no string use; the only other text hits are `areas/` docs).

## 3. `review_contribution/3` (edge 7)

### 3.1 Callback

In `Contracts.ActivationParticipant` (optional, `@optional_callbacks ... review_contribution: 3`):

```elixir
@type review :: %{
        spacecraft_id: id(),
        configuration_version: pos_integer(),
        catalog_revision_id: id(),
        document: map(),            # the saved configuration document
        telemetry: map() | nil      # the projection Review already loaded for the catalog
      }
@callback review_contribution(organization_id :: id(), mission_id :: id(), review()) ::
            {:ok, %{capability_instances: [struct()], rules: [struct()]} | struct()} | {:error, term()}
```

The result is anything with `capability_instances` and `rules` (Telemetry returns its `MissionBindingContribution`).

### 3.2 Registry

`ActivationParticipants.review_contribution(org, mission, review) :: {:ok, [contribution]} | {:error, term()}`: calls
every participant that exports `review_contribution/3` in registration order, stops at the first `{:error, reason}`,
returns the contributions in that order. No participant: `{:ok, []}`. The moduledoc lists it with the other stages.

### 3.3 Telemetry's implementation

`Control.Monitoring.ActivationParticipant.review_contribution/3` calls a new `Management.TelemetryDecom.review_contribution/3`
(same module that already compiles it): it holds what `Review.contribution/4` does today, moved verbatim:

- `document["telemetry_enabled"]` true: `[TelemetryDecomConfig.new(%{... handled_apids ... source_endpoint_id:
  SourceEndpoints.managed_source_endpoint_id(spacecraft_id)})]`, else `[]`;
- `compile_mission_contribution(org, mission, configs, telemetry: telemetry)`, unchanged.

### 3.4 Review

`Review.contribution/4` builds the `review` map and calls `ActivationParticipants.review_contribution/3`, then merges:
`%{capability_instances: flat_map, rules: flat_map}`. Everything downstream (`entry/4`, `replace_contributions/3`,
`Generation` through `Review.compile/5` and `Review.binding_set/3`, `MonitoringGeneration`) sees the same shape as
before. `Review` drops the aliases `TelemetryDecom` and `TelemetryDecomConfig`.

The binding set id (`TelemetryDecom.binding_set_id/1`, which only forwards `Applications.MissionBindingComposer`) is the
application-neutral mission binding set, i.e. Fleet's. `Management.Applications` (a Fleet surface that already forwards
its sub-modules) gets `mission_binding_set_id(mission_id)`; `Review` and `AppStatus` call it; `TelemetryDecom.binding_set_id/1`
is deleted and `TelemetryDecom` calls `MissionBindingComposer` itself where it used its own. Test callers
(`spacecraft_app_api_test`, two lines) switch.

## 4. Reads: app status, applications, spacecraft (edges 8, 9, 10)

### 4.1 What moves (move manifest `areas/scripts/F1b/moves.txt`)

```
Cadence.Reads.Applications.TelemetryDecomConfigs -> Cadence.Reads.TelemetryDecom.Configs
Cadence.Reads.Applications.TelemetryDecomStatus  -> Cadence.Reads.TelemetryDecom.Status
```

New feature `Reads.TelemetryDecom` (telemetry, read; target `Telemetry.TelemetryDecomViews`; area-map entry in the same
commit), no top module (Reads is not a surface sink). New `Reads.TelemetryDecom.Packets.packets/4`: the body of
`ConfigurationCatalogs.packets/4` verbatim (`ConfigurationDrafts.authorize`, the id bound, `TelemetryDecom.list_revision_apid_rows`,
the 2048 cut). `Spacecraft.ConfigurationCatalogs` keeps `list/2` and `counts` only and drops the `TelemetryDecom` alias;
the web controller (`spacecraft_workspace_controller.ex:124`) and `configuration_drafts_test.exs:47` call the new module.

### 4.2 Registered status providers

`Reads.Applications` keeps `load_status/3`, `validate_providers/0,2`, `StatusProvider`. `@providers` becomes
`config :cadence_reads, :application_status_providers, %{"cadence.telemetry_decom.status" => Cadence.Reads.TelemetryDecom.Status}`
in `apps/cadence_reads/config/layer.exs` (the root imports that file, as does every Reads project); `providers/0` reads it.
Same layer, so the config-inversion check does not apply. `validate_providers/0` still checks the same two things
(definitions' `status_query_id`s equal the registered ids, every provider exports `load/2`), so
`Mix.Tasks.Cadence.Extensions.Check` and `registry_test` are unchanged.

### 4.3 AppStatus

`ApplicationDefinition.requests_activation` (struct, `@type`, `validate/1` checks `is_boolean`); `TelemetryDecom.definition/0`
sets `true`. `AppStatus.pending_request/3`: `definition.requests_activation` replaces `key == TelemetryDecom.application_key()`
and `Applications.mission_binding_set_id(mission_id)` replaces `TelemetryDecom.binding_set_id(mission_id)`.
`AppStatus` drops the `TelemetryDecom` alias. The activation list query, `touches?/4` and the requester name are untouched.
`ApplicationDefinition` is not serialized anywhere (grep `status_query_id`, `capability_contributions`: no encoder), so no
API shape changes; `definition == requested_definition` in `load_status/3` still compares equal values.

`Readiness` (workspace) moves to `Reads.TelemetryDecom.Configs` (rename only). The reflect-orbital dev script
`dev/reflect_orbital/activation.exs` spells the old name: the tool rewrites it (checked by grep after the run).

## 5. Kind schema (edges 2 to 5)

### 5.1 Behaviour

`Platform.ConfigKind` gets two optional callbacks (added to `@optional_callbacks`):

```elixir
@callback schema(organization_id, mission_id) :: [field_schema :: map()]
@callback label(item :: map(), fields :: [map()]) :: [map()]
```

The field map is today's: `path, label, type, unit, enum, range, default, required, help, visible_when` plus the optional
`section`, `create_only`, `pattern`. The builder `field/4` of `ConfigKindSchema` becomes `Cadence.Platform.ConfigFields.schema_field/4`
(pure; Platform has a public `ConfigFields` already, and a submodule of `Platform.ConfigKind` would be sealed).

### 5.2 Where each schema goes

| Kind | Schema module (new, in the kind's feature) | Needs |
|---|---|---|
| `ground_station` | `GroundStations.ConfigKinds.GroundStationSchema` | `Providers.list_providers` |
| `transport` | `Comms.ConfigKinds.TransportSchema` (also `label/2`) | `Comms.transport_kind_definitions`, `ListenerChoice` |
| `spacecraft_route` | `Comms.ConfigKinds.SpacecraftRouteSchema` | `GroundStations`, `Spacecraft`, `Comms.list_transports` |
| `spacecraft_profile` | `Spacecraft.ConfigKinds.SpacecraftProfileSchema` | `Catalog.list_revisions`, `ProfileSchema.sections`, `Revision.label/1` |
| `spacecraft` | `Spacecraft.ConfigKinds.SpacecraftSchema` | `SpacecraftTypes.list_spacecraft_types` |
| `source_endpoint` | in `SourceEndpoints.ConfigKind` (two static fields) | nothing |
| `derived_telemetry` | in `Management.DerivedTelemetryKind` (three static fields) | nothing |
| `limit_definition` | in `Control.Monitoring.ConfigKinds.LimitDefinition` (point, set, four thresholds) | nothing |

`spacecraft_override`, `spacecraft_routes` and `monitoring_policy` do not implement `schema/2` (today
`ConfigKindSchema.fields/1` answers `{:error, :unknown_kind}` for them). Each schema module is a verbatim move of its
`fields/3` clause and helpers (`configuration_fields`, `listener_field`, `@config_keys`, `type/1`, `enum/1`, `range/1`,
`profile_section`, `station_label`). The new modules stay well under 400 lines; the kind modules that are over (`spacecraft_route`
456, `spacecraft_profile` 513) only gain a two-line callback.

`catalog_label/1` (pure, `%{revision_number, inserted_at, metadata}`) moves from `ProfileDetail` to
`Management.Catalog.Contracts.Revision.label/1` (it is Models' revision wording, a Contracts function, so the kind in
Management may call it). `ProfileDetail` calls it for its own catalog choices; `spacecraft_api_test` asserts the same three
strings through the new name.

### 5.3 The reads

`Reads.ConfigKindSchema.fields(kind, org, mission)` stays (the console and tests call it) and becomes 8 lines:
`Configuration.fetch_kind(kind)`, and `module.schema(org, mission)` when exported, else `{:error, :unknown_kind}`. It names
only `Management.Configuration`. The moduledoc moves with the code (each schema module gets its paragraph).
`ConfigLabels.schemas/3` still calls `ConfigKindSchema.fields/3` for the schema half and keeps `fallback/1`.

`ConfigLabels` (edge 6): `label_list/4` calls `kind.label(item, labeled)` for the item's kind. The kind modules are
resolved once per call of `preview/3` or `revision/3` (one `Configuration.fetch_kind/1` per distinct kind, next to
`schemas/3`), not per item. `listener_labels/2`, `listener_reset_note/2`, `listener_word/2` move to `TransportSchema.label/2`
unchanged; `relay_labels` and the names stay in `ConfigLabels` (Fleet's kind, one batched name read).

Behaviour check: the kind is now found through the registry. `ConfigKindSchema` previously answered for the five kinds
by name even if no participant listed them; in every deployed and tested config they are listed (Reads and the root import
the Control config, whose participant list holds all five participants), and the controller only asks for kinds the console
names.

## 6. `DerivedTelemetryKind` to Telemetry

Manifest line: `Cadence.Management.Governance.DerivedTelemetryKind -> Cadence.Management.DerivedTelemetryKind` (the file
moves to `management/derived_telemetry_kind.ex`; a feature top module, so Control may name it). Area map:
`"Management.DerivedTelemetryKind" => {:telemetry, :authoring, "Telemetry.DerivedTelemetryKind"}`. It keeps calling
`Governance` (derived definitions are Governance's rows; Telemetry may depend on Fleet).

`FleetParticipant.config_kinds/0` drops its entry and the stale comment. `Control.Monitoring.ActivationParticipant.config_kinds/0`
lists it **first** (before `LimitDefinition` and `MonitoringPolicy`).

Order identity (DEC-S1-2): kinds are a stable sort by phase of the registration order. Participants are ground network,
fleet, contacts, commanding, telemetry; contacts and commanding list no kinds. Before: entity kinds are ground (3), fleet
(source endpoint, spacecraft, profile, override, **derived**), telemetry (limit, policy). After: ground (3), fleet (4),
telemetry (**derived**, limit, policy). Same sequence, so the finalize order and the eight-kind HOLD order are the same.
`participants_order_test` changes only the module name `Governance.DerivedTelemetryKind` to `Management.DerivedTelemetryKind`
(two lines) and keeps its asserts, including `length(kinds) == 15`. `save_trail_test` and `derived_telemetry_kind_test` change
names only. The derived kind is registered only where the Control participant is (root, Reads, Control tests, web); no
Management-only test names it (grep: none).

The participant moduledoc stops saying "stays with fleet".

## 7. `uses/4` for a revision (edge 11)

`MissionModelApprovals.affected_groups/3` asks `ActivationParticipants.uses(org, mission_id, {:revision, [revision_id]})`
(`limit:` optional, default 50 as today) and reads `uses[revision_id].waiting_groups` = `%{groups, total}`, the exact
value `CommandGroups.go_unreleased/4` returns now. Same function, same page, same count.

- Contract: `subject` type gains `{:revision, [id]}`; the moduledoc lists `waiting_groups` for it. The registry's `uses/4`
  needs no change (other participants answer `%{}` for the unknown subject; the transport and station key padding applies
  to those two subjects only).
- Commanding's participant: `uses(org, mission, {:revision, ids}, opts)` computes
  `ModelPromotion.withdrawn_affected(org, mission)` once and answers per id (`%{id => %{waiting_groups: ...}}`).
- The query moves with it: `Cadence.Reads.CommandGroups.GoUnreleased` -> `Cadence.Control.Commanding.GoUnreleased` (manifest;
  it reads Commanding's own tables and `ModelPromotion`, a Control feature, so Control owns it and Reads is not asked from
  Control). `Reads.CommandGroups.go_unreleased/4` (a `defdelegate`) is deleted; `go_unreleased_test` keeps its three
  asserts through a helper over `uses/4` (names only).
- Cost: unchanged for the one revision asked (one `withdrawn_affected`, a count, a page, the page's waiting members). Contacts
  and Comms participants add one clause that returns `%{}`.

## 8. How the 11 edges disappear, and the move manifest

`areas/scripts/F1b/moves.txt` (replayable):

```
Cadence.Management.Governance.DerivedTelemetryKind -> Cadence.Management.DerivedTelemetryKind
Cadence.Reads.Applications.TelemetryDecomConfigs   -> Cadence.Reads.TelemetryDecom.Configs
Cadence.Reads.Applications.TelemetryDecomStatus    -> Cadence.Reads.TelemetryDecom.Status
Cadence.Reads.CommandGroups.GoUnreleased           -> Cadence.Control.Commanding.GoUnreleased
```

After the run: grep the diff for string literals (the tool cannot see names inside encoded terms; `participants_order_test` and
`save_trail_test` compare modules, not strings), and check `dev/reflect_orbital/activation.exs`,
`docs/architecture/plane-split-decisions.md` (history, left as is, add nothing) and `scripts/db/schema_map.tsv` (no row: the
derived kind has no schema). Deleted by hand (no move): `Comms.SourceEndpointReferences`, `TelemetryDecom.binding_set_id/1`,
`Reads.CommandGroups.go_unreleased/4`, `ProfileDetail.catalog_label/1`, `ConfigKindSchema`'s field bodies.

Area map in the same commits: `+ Management.DerivedTelemetryKind (telemetry, authoring)`, `+ Reads.TelemetryDecom (telemetry,
read)`. No removal (every deleted module is inside a surviving feature).

Commit plan (each commit compiles, gate-clean enough to bisect; moves are separate commits):

1. move commit (manifest) and the area-map lines;
2. `SourceEndpoints.existing_refs` + Governance (edge 1);
3. `review_contribution/3`: behaviour, registry, `TelemetryDecom.review_contribution`, Review, `Applications.mission_binding_set_id` (7);
4. Derived kind listed by the telemetry participant (list change + `FleetParticipant`);
5. `uses/4` `{:revision, ...}` + Commanding + `MissionModelApprovals` (11);
6. `requests_activation`, registered providers, `Reads.TelemetryDecom.Packets` (8, 9, 10);
7. `ConfigKind` callbacks, `schema_field/4`, `Revision.label/1`, the five schema modules, `ConfigKindSchema`, `ConfigLabels` (2 to 6);
8. tests, docs prose, gate, report.

## 9. Coordination with C1 and risk

C1 (Contacts split) touches `Control.Contacts.ActivationParticipant` and `ConfigUses`. F1b adds no line to either:
the Contacts participant has no `review_contribution` and answers `%{}` to the new subject through its existing catch-all
clause (`uses(_org, _mission, _subject, _opts) -> %{}`); I confirmed it has one. F1b edits the contract and registry
(`activation_participant.ex`, `activation_participants.ex`), `Comms.ActivationParticipant` (no change), `FleetParticipant`,
`Commanding.ActivationParticipant`, `Monitoring.ActivationParticipant`. If C1 also adds a callback to the contract the
merge is two adjacent `@callback` and `@optional_callbacks` lines.

Risks:

- **Order** (kinds): covered above and pinned by `participants_order_test`. If it fails the fix is the list order in the
  telemetry participant, not the test.
- **`ConfigLabels` per-item cost**: kinds resolved once per call; `ConfigLabels` tests and the config API tests cover it.
- **Review output**: `item.contribution` is now a map made from the participants' structs; the two downstream readers use
  only `capability_instances` and `rules`. `Generation`/`MonitoringGeneration` call `Review.compile/5` and
  `Review.binding_set/3` (unchanged signatures).
- **`Reads.Applications.validate_providers/0`** now reads config: `registry_test` and the extensions mix task run it with the
  root config, which includes it.
- **Reads file moves** and `dev/` script strings (grep after the tool).
- The `:derived_point_catalog` port (`Cadence.Management.PointCatalog` side) is untouched; E9 deletes it.

## 10. Tests (about 55 files; none deleted, none weakened)

New: `activation_participants_test` additions (registry `review_contribution/3`: order, first error, none; `uses/4` with a
revision subject); `control/monitoring/activation_participant_test` (review_contribution, kinds list incl. derived first);
`control/commanding/activation_participant_test` (revision uses); a `TelemetryDecom.review_contribution/3` case in
`management/telemetry_decom_test`; a `ConfigKind` schema/label test per schema module (field lists equal the old
`ConfigKindSchema.fields` results: the existing `station_code`, `station_geometry`, `spacecraft_route_kind` tests plus a
golden for `transport`, `spacecraft_profile`, `spacecraft`).

Changed by names only: `participants_order_test`, `save_trail_test`, `derived_telemetry_kind_test`, `go_unreleased_test`,
`configuration_drafts_test` (packets), `spacecraft_api_test` (`Revision.label`), `spacecraft_app_api_test`
(`Applications.mission_binding_set_id`), the six that alias `Applications.TelemetryDecomConfigs`
(`fleet_configuration_activation_test`, `configuration_activation_test`, `catalog_generation_test`,
`profile_rollout_preview_test`, plus `readiness` callers), `status_provider_test` (path only).

Run (per app, targeted; Postgres headroom checked first):
- `cadence_management`: telemetry_decom, telemetry_binding, activation_participants, governance, source endpoints, applications,
  catalog revision.
- `cadence_control`: participants_order, save_trail, derived_telemetry_kind, limit_definition_kind, monitoring and commanding
  participant tests, then every file in `test/cadence/control/{management/configuration,management/governance,management/applications,integration/configuration,activation_requests}` that names `TelemetryDecom` (about 25: they drive `Review` and `Generation`), `monitoring_apply`.
- `cadence_reads`: config_labels, station_code, station_geometry, spacecraft_route_kind, `control/providers/scheduling`,
  go_unreleased, status_provider, the `management/mission_models/*` withdrawal and approval tests, `management/spacecraft/configuration_drafts`,
  the four `TelemetryDecomConfigs` tests, readiness, mission apps.
- `cadence_web`: `spacecraft_app_api`, `spacecraft_workspace_api`, `spacecraft_edit_api`, `comms_api`, `transport_provider_options_api`,
  `source_endpoint_relay_api`, `mission_model_withdraw_api`, `spacecraft_api`, `profile_detail_api`, `mission_model_revision_api`.
- `cadence` root: `registry_test` (provider validation), `config_inversion` test, extension check.
- Gate: `GATE_BASE=areas/integration scripts/gate backend` (the console is untouched: no frontend and no API shape change,
  so no `gate all`).

Behaviour identity proof, in short: moved bodies are verbatim (`git diff -M --color-moved`); the one flow change is a
registry hop (review contribution, revision uses, kind lookup) with the same arguments and the same query counts; the order of
kinds is pinned by the unchanged order test; API payloads are unchanged (the console decodes the same kind schema, labels, apps
and affected groups).

## 11. Decisions to log on implementation

DEC-F1b-1 `ConfigKind.schema/2`; DEC-F1b-2 `label/2` is per-kind decoration; DEC-F1b-3 `ApplicationDefinition.requests_activation`;
DEC-F1b-4 telemetry packet APIDs move to `Reads.TelemetryDecom.Packets` instead of a registration; DEC-F1b-5 `GoUnreleased`
moves to `Control.Commanding` and Commanding answers `uses/4` for a revision.

## 12. Split?

No. One node, eight commits. If the orchestrator wants parallelism: F1b-a = sections 2, 3, 6, 7 (Management and Control, the participant
contract), F1b-b = sections 4, 5 (Reads and kind schemas); they only meet in `activation_participant.ex`. I recommend one agent: the
whole is about 55 test files and one gate run.
