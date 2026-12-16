# F1a design: Models independent of Fleet

Status: DESIGN (implement after approval)

Brief: `X0-design.md` section 9 "F1a", the F1a edges of section 8, re-homes of 2.4. Checked against
`areas/integration` 8d92831c1 with `mix cadence.architecture.check`.

## 1. The edges and what removes each

Today `Architecture areas: 29 cross-area edges, 1 role edge, 1 cycle`. The four edges this node owns:

| Edge (checker) | Cause (one file each) | Removed by |
|---|---|---|
| `Management.Catalog (models) -> Management.Spacecraft (fleet)` | `Catalog.SpacecraftModelBindings` aliases `Spacecraft.Contracts.ConfigurationInput`; its only caller is `FleetSnapshot` (fleet) | Module becomes the Fleet feature `Management.ModelBindings` |
| `Management.MissionModels -> Management.ActivationPolicy` | `MissionModels.RevisionDecisions` calls `ActivationPolicy.evidence/2` (3x) | Module becomes the Fleet feature `Management.ModelRevisionDecisions` |
| `Management.MissionModels -> Management.Governance` | same file uses `Governance.DecisionRecord` | same move |
| `Management.TelemetryProjection -> Management.Governance` | `Governance.resolve_packet_definition_versions/4` | Version resolution becomes `Management.PacketDefinitions` (Models); TelemetryProjection calls it directly, the Governance delegate is deleted |

After: 25 cross-area edges (29 - 4), role edge unchanged (1), cycle remains but Models leaves it (no Models -> Fleet
edge is left in the report). New edges are all permitted by the matrix: `ModelRevisionDecisions (fleet) ->
MissionModels (models)`, `ModelBindings (fleet) -> Spacecraft (fleet)`, `Governance (fleet) -> PacketDefinitions (models)`.
The `catalog_*` / `composition_pins` ports stay until E4 (X0 section 6); F1a only removes the code reference that forced them.

## 2. Decisions

1. **Names and files.** One `Cadence.Management.<Feature>` per new feature (the feature key is the second segment):

| Today | New | Area / role / target (area map) |
|---|---|---|
| `Management.Catalog.SpacecraftModelBindings` (`catalog/spacecraft_model_bindings.ex`) | `Management.ModelBindings` (`model_bindings.ex`) | `{:fleet, :authoring, "Fleet.ModelBindings"}` |
| `Management.MissionModels.RevisionDecisions` (`mission_models/revision_decisions.ex`, 515 lines) | `Management.ModelRevisionDecisions` (`model_revision_decisions.ex`) | `{:fleet, :authoring, "Fleet.ModelRevisionDecisions"}` |
| `Management.Governance.PacketDefinitionVersions` | `Management.PacketDefinitions` (top module, `packet_definitions.ex`) | `{:models, :authoring, "Models.PacketDefinitions"}` |
| `Governance.PacketDefinitionContent` | `Management.PacketDefinitions.Content` | (same feature) |
| `Governance.GovernedPacketDefinitionRow` | `Management.PacketDefinitions.DefinitionRow` | (same; schema private to the feature) |
| `Governance.PacketDefinitionFieldRow` | `Management.PacketDefinitions.FieldRow` | (same) |

   Tables, `@schema_prefix`, migrations and the DB triggers are untouched; `scripts/db/schema_map.tsv` is rewritten by the tool.
2. **The `MissionModels` entry points are deleted, not delegated** (no facades, DEC rule 5). Their callers call the Fleet module:

| Deleted from `MissionModels` | Replacement | Callers that change |
|---|---|---|
| `approve_revision/5` (defdelegate -> `approve`) | `ModelRevisionDecisions.approve/5` | web `MissionModelRevisionController`; Reads and Control test files below |
| `reject_revision/5` (-> `reject`) | `ModelRevisionDecisions.reject/5` | web controller; tests |
| `withdraw_revision/5` | `ModelRevisionDecisions.withdraw/5` | `Control.ModelPromotion.Withdrawal` |
| `revision_withdrawal/3` (-> `withdrawal`) | `ModelRevisionDecisions.withdrawal/3` | `Reads.MissionModelApprovals` (line ~276), `Control.ModelPromotion.WithdrawnPins` |
| `revision_withdrawals/3` | `ModelRevisionDecisions.withdrawals/3` | `Control.ModelPromotion.WithdrawnPins` (2 calls) |
| `list_model_decisions/2` (-> `list_decisions`) | `ModelRevisionDecisions.list_decisions/2` | `Reads.OrganizationAudit.ModelEvents` (Workspace), tests |
| `revision_separation/4` | `ModelRevisionDecisions.separation/4` | `Reads.MissionModelApprovals` (~line 375) |
| `@type withdrawal`, `revision_withdrawal()` spec use | `ModelRevisionDecisions.withdrawal()` | `WithdrawnPins` @spec |

   `MissionModels` keeps everything else and its `share_lock_revisions` doc keeps naming the decisions module.
   Pure rename of arity-preserving functions; bodies untouched.
3. **`Management.PacketDefinitions` owns the governed packet-definition rows and their reads and writes**, because
   "schemas are private to their feature": Governance may not keep reading `DefinitionRow`/`FieldRow` after the move.
   The public surface (moved code, not new logic; the `PacketDefinitionVersions` file is the top module):

   | Function | Source of the body |
   |---|---|
   | `resolve_versions(org_id, mission_id, definitions, acc)` | `PacketDefinitionVersions.resolve/4`, renamed. Telemetry event `[:cadence, :governance, :packet_definitions, :resolved]` keeps its name (a test seam) |
   | `persist(repo, %PacketDefinition{})` -> `{:ok, row} \| {:error, _}` | `Governance.Persistence.persist_packet_definition/2` with its private helpers `stored`, `same_content`, `insert_fields`, `fill_field_identity`, `identity_fill` |
   | `persist_all(repo, [%PacketDefinition{}])` -> `{:ok, %{key => row}}` | `Persistence.persist_packet_definitions/2` (+ `packet_definition_key`); `row` stays opaque to callers |
   | `fetch_all([ref])` -> `{:ok, %{ref => %PacketDefinition{}}}` | the query + `to_packet_definition` + `telemetry_data_type/byte_order` from `Governance.fetch_capability_instance_packet_definitions` (the packet half only: the ref list is still built in Governance from instance rows) |
   | `fetch(ref)` -> `{:ok, def} \| {:error, {:packet_definition_not_found, ref}}` | `Governance.fetch_packet_definition/1` |

   `Governance.persist_packet_definition/1,2` stays public API of Governance (callers in Control tests), now calling
   `PacketDefinitions.persist/2`; its `{:ok, %GovernedPacketDefinitionRow{}}` match becomes `{:ok, _row}`. Governance keeps the
   `Multi` steps and transaction exactly as they are (`persist_all` is run inside the same `Multi.run`). The top module is
   about 330 lines after the move, under the file limit; if it passes 400, `Persistence`/`Reader` submodules split it.
   `Governance.resolve_packet_definition_versions/4` is deleted; its two callers (`TelemetryProjection.resolve_versions/4`,
   `PacketDefinitionVersionsTest`) call `PacketDefinitions.resolve_versions/4`.
4. **Moduledocs** of the four moved/renamed modules and the three that name them (`Persistence`, `ModelImporters`,
   `ModelRevisionNaming`, `Platform.Policy` comment, web controller, `MissionModelApprovals`) are rewritten by the tool or by
   hand where prose says "MissionModels.approve_revision".
5. **No split.** The node is three independent moves in one area pair, about 20 files; one agent, three commits (one per move, then fixes).

## 3. Move manifest

`areas/scripts/F1a/moves.txt` (committed with this design; `--dry-run` passes: 6 rules, 8 modules, 7 files, 16 files rewritten,
0 collisions, 0 unresolved `Module.concat`):

```
Cadence.Management.Catalog.SpacecraftModelBindings -> Cadence.Management.ModelBindings
Cadence.Management.MissionModels.RevisionDecisions -> Cadence.Management.ModelRevisionDecisions
Cadence.Management.Governance.PacketDefinitionVersions -> Cadence.Management.PacketDefinitions
Cadence.Management.Governance.PacketDefinitionContent -> Cadence.Management.PacketDefinitions.Content
Cadence.Management.Governance.GovernedPacketDefinitionRow -> Cadence.Management.PacketDefinitions.DefinitionRow
Cadence.Management.Governance.PacketDefinitionFieldRow -> Cadence.Management.PacketDefinitions.FieldRow
```

Tool-reported by hand (all expected):
- `RevisionDecisionsTest` (in `apps/cadence_reads/test/cadence/reads/management/mission_models/`, unconventional path): `git mv` to
  `.../management/model_revision_decisions_test.exs` and rename the module to `...ModelRevisionDecisionsTest`. The `packet_definition_versions_test.exs`
  moves itself to `apps/cadence_management/test/cadence/management/packet_definitions_test.exs` (module `PacketDefinitionsTest`).
- `area_map.exs`: three new entries (above), `Management.Catalog`/`MissionModels`/`Governance` entries stay (they only lost modules). Also append
  the three rows to `areas/nodes/X0-targets.tsv` (counts for the three source features are left as the E nodes' baseline).
- The tool leaves string literals alone; I will grep the diff for `"Cadence.Management.Governance.PacketDefinition"`-style strings
  and the `schema_map.tsv` rows after the run. No `term_to_binary` golden names these modules (checked: none in the test trees).

Commit order: (1) manifest run + area map; (2) the hand edits of decision 2 (delete the `MissionModels` entry points, update callers); (3) decision 3
(`PacketDefinitions` public surface, Governance and Persistence rewired); (4) report.

## 4. How behaviour stays identical

- Function bodies move verbatim; `git diff -M --color-moved=zebra` on each moved file must show only the `defmodule` line, aliases, moduledoc and
  (for `PacketDefinitions`) the added functions. I will paste the `--stat` and a body diff of the three moved bodies in the report.
- Authorization, audit and fact content, error atoms (`:mission_model_*`, `{:packet_definition_content_changed, id, v}`, `{:packet_definition_not_found, ref}`)
  and transaction scope (`Repo.transaction` in `locked/4` with `FOR UPDATE`; Governance's `Multi` with `persist_all` as its first step) are untouched.
- Query counts: `fetch_all` is the one query it was (single `where(^filter)` with ordered preload); it is moved, not split, so no extra round trip and no Elixir-side merge.
- Ordering inside `MissionModels` (e.g. the share lock vs. `RevisionDecisions` FOR UPDATE) is unchanged: only the module that holds the function changes.
- Tests assert exactly what they asserted before; only module names and calls change. `Governance.persist_packet_definition/1,2` signatures are unchanged.

## 5. Tests and gate

Targeted (each from its own app dir, `mise exec -- mix test <files>`):
- `cadence_management`: `test/cadence/management/packet_definitions_test.exs` (moved), `packet_bindings_test.exs`, `fleet_snapshot_test.exs`,
  `test/cadence/management/governance/`.
- `cadence_control`: `management/governance/packet_definition_paths_test.exs`, `management/governance/binding_set_storage_test.exs`, `model_promotion/approval_gate_test.exs`,
  `activation_requests/refusals_test.exs`, `monitoring_apply_test.exs`, `management/configuration/{change_set_approve_refusals,composition_pins_apply}_test.exs`,
  `mission_models/revision_history_test.exs`, `management/{authored_layer,authored_head}_test.exs`.
- `cadence_reads`: `management/mission_models_test.exs`, everything in `management/mission_models/` (decisions, withdrawal, separation, reimport_separation, first_revision,
  catalog_named_revision, composition_approval, service_importer_separation), `management/governance/field_identity_test.exs`,
  `management/configuration/catalog_generation_test.exs`, plus the `MissionModelApprovals` and organization-audit tests (found by grep for the renamed calls).
- `cadence_web`: the console mission-model revision controller tests (grep `MissionModelRevisionController`).
- More than 20 files in total: check Postgres headroom first, one `mix test` per worktree at a time.

Then: `mix compile --warnings-as-errors` per app, `mix format`, `mix credo --strict` on touched files, `mix cadence.architecture.check` (report 0 on blocking counts, area
edges 29 -> 25, and Models gone from the cycle), `GATE_BASE=areas/integration scripts/gate backend`. No frontend or API shape changes, so no `gate all`.

## 6. Risks

- **Alias short-name collisions** (`PacketDefinitions` vs `Cadence.Telemetry.PacketDefinition` struct in the same files: `Governance`, `Persistence`, `TelemetryProjection`).
  Singular vs plural short names differ, but I will alias the feature as `alias Cadence.Management.PacketDefinitions` and read the tool's collision report.
- **Governance is 1339 lines** (limit 1000, already warned); the move shrinks it by ~110 lines (fetch + helpers), it will not grow.
- **F1b touches `Governance` too** (X0 section 9 order): F1a lands first so F1b rebases on the smaller file; I make no change to Governance beyond what decision 3 lists.
- **DB triggers / trigger-named modules**: none reference Elixir module names (checked `priv/repo`); `schema_map.tsv` is the only registry.

## 7. Open points for the orchestrator

- Names `PacketDefinitions.DefinitionRow` / `FieldRow` (shorter than the old row names). Say so if the old names should stay under the new prefix.
- Function names on `ModelRevisionDecisions` keep the module's existing ones (`approve`, `reject`, `withdraw`, `withdrawal`, `withdrawals`, `list_decisions`, `separation`) rather than the `*_revision` names of the old `MissionModels` entry points.
