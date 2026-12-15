# S1 design: activation participants
Status: DESIGN (awaiting approval)

Read against develop-era code on `areas/S1` (cut from `areas/integration` at 3eea9ebbd). All `path:line`
references were re-checked in this worktree. Area findings baseline: `167 cross-area edges, 8 role
edges, 1 cycles, 0 unmapped features`.

## 1. Decision

Fleet defines one behaviour, **`Cadence.Management.Configuration.Contracts.ActivationParticipant`**, and
each area that takes part in a configuration apply implements it in its own feature. A registry,
**`Cadence.Management.Configuration.Participants`**, reads the composition list
`config :cadence_management, :activation_participants` and fans out. `Control.Configuration`,
`Control.Configuration.Generation`, `Control.ActivationExecution` and Management's hold kinds ask the
registry instead of naming commanding, contacts, ground network or telemetry code.

Why Management is the home of the behaviour (today's layout, ADR-025 rules still blocking):
- the consumers are in both planes: Management's change-set pipeline (kind order, holds) and its config
  kinds (`uses`) cannot name Control, while Control's `Generation` and `Configuration` must call the
  participants. The lowest layer that every consumer and every implementer may depend on is
  Management. It sits next to the existing inversion contracts (`Contracts.GenerationBuilder`,
  `Comms.Contracts.ConfigUsage`, ...), which this node deletes where the participant replaces them.
- implementers: Commanding, Contacts and telemetry's participant are Control features (they call
  `RequestActivity`, `Scheduler`, `Data.Limits`); ground network's is a Management feature
  (`Management.Comms`).
- registration is in `apps/cadence/config/config.exs` (the root composition), the same place that wires
  `:configuration_generation` today. Management's own `config/layer.exs` and Control's `config/test.exs`
  carry the lists for their own test runs.

### Rejected options

1. **Put the behaviour in Platform (beside `ConfigKind`).** Platform has no flight logic, and the
   callbacks carry `FleetDelta`, which names fleet vocabulary (catalog revision, source endpoints,
   switches). Rejected.
2. **One callback per old port (`ConfigUsage`, `SpacecraftTraffic`, `ScidSharing`, `GenerationBuilder`
   impacts) and no registry.** That keeps 4 separate global config keys that each name a Control module.
   Rejected: it is the shape that put 1.37k foreign lines in `Control.Configuration`.
3. **Participants return finished data for every hold, including fleet's own.** The fleet-only hold items
   (`catalog_change`, `catalog_configuration_pending`, `mission_model_not_approved`, handled-APID,
   archive-with-traffic, telemetry-switch holds) stay in the fleet kinds. Only items whose sentence and
   facts are another area's move. Rejected the maximal version: it would drag the telemetry switch and
   APID logic into this node (S7b owns `apid_selection` and `packet_bindings`).
4. **Move `MonitoringGeneration`, `AuthoredVersions` and `at_head` to telemetry (as the DAG text lists).**
   Rejected, see section 6: `Generation` calls `at_head` for every derivation and `committed/1` maps
   `AuthoredVersions` constraint errors in the generic apply, so moving them creates fleet to telemetry
   edges and needs two extra callbacks. They are mission-model logic (authored layer = the version chain
   of compositions), so they stay with models/fleet. Only the two monitoring *kinds* move.
5. **Keep `:configuration_kinds` as a separate global list and add phases as a second attribute.**
   Rejected: two sources of truth for order. `config_kinds/0` on each participant replaces the list.

## 2. The behaviour

```elixir
defmodule Cadence.Management.Configuration.Contracts.ActivationParticipant do
  @type phase :: :entity | :derived | :holds
  @type mode :: :preview | :apply
  @type stage :: :configurations_compiled | :before_activation          # on_apply
  @type after_stage :: :committed | :converged                          # after_activation

  @callback key() :: atom()                                              # :commanding, :contacts, ...
  @callback config_kinds() :: [{module(), phase()}]
  @callback assess(org, mission, FleetDelta.t()) :: %{holds: [map()], refusals: [term()]}
  @callback on_apply(stage(), org, mission, FleetDelta.t(), ctx :: map()) :: :ok | {:ok, term()} | {:error, term()}
  @callback after_activation(org, mission, applied :: map()) :: :ok | {:error, term()}
  @callback uses(org, mission, subject, opts :: keyword()) :: %{id => %{atom() => term()}}

  @optional_callbacks assess: 3, on_apply: 5, after_activation: 3, uses: 4
end
```

`key/0` and `config_kinds/0` are required; the engine calls an optional callback only when the module
exports it (`Cadence.Boundary.Modules.exports?/3`, the pattern `ConfigKind` already uses).

Deviations from the ADR/DAG callback list, all needed to keep behaviour identical; please confirm:

- **`on_apply` takes a `stage` first** (arity 5, not 4). Today the apply does participant work at two
  different points of the transaction: telemetry's packet-input resync runs inside
  `derive_configurations`, before the assignment rows are appended (`generation.ex:~476`), and the
  command cancellation runs after the binding set is built and before `activate` (`generation.ex:~633`,
  `activate_changed`). One undifferentiated `on_apply` would move one of them relative to the writes
  around it.
- **`after_activation` is called at two stages** through `applied.stage`: `:committed` (where
  `notify_runtime` and `announce_canceled` run today, before the runtime converges) and `:converged`
  (where `Applications.decom_activation_applied` runs, after `Reconciler.apply_generation` succeeds).
  The contacts kick must keep happening even if convergence later fails, and the decom hook must keep
  running only once the runtime is applied.
- **`assess` carries a `mode`** inside the delta (`:preview` computes holds only, `:apply` computes
  refusals only). Today the preview HOLD reads `waiting` and `in_flight`, while the apply race guard
  reads `in_flight` only; one read of both in the apply would add a query inside the transaction.
- **`uses/4` returns `%{id => %{use_key => value}}`**, keyed by use kind, not `[%{kind, count, items}]`.
  The three consumers read different shapes (`%{count, items}` for routes, `%{count, next_at}` for booked
  passes, a boolean per spacecraft for traffic), and the console decodes the config-in-use refusal as it
  is today. Subjects: `{:transport, [id]}`, `{:ground_station, [id]}`, `{:spacecraft, [id]}`,
  `{:scid, [integer]}`. `opts`: `except: MapSet` (Staging's `deleting`) and `want: [atom]` (the use keys
  asked for; a participant computes only those, so `with_traffic` and `archive_blockers` stay separate
  reads as now).

### `FleetDelta`

`Cadence.Management.Configuration.Contracts.FleetDelta` is `%{mode, spacecraft: [Change.t()]}` with
`Change = %{spacecraft_id, scid, source_endpoint_ids, before, after, reasons}`:
- `before` / `after`: `%{catalog_revision_id, commanding_enabled, telemetry_enabled, handled_apids}` from
  the running fleet entry and from what the apply derives;
- `reasons`: `[:catalog_changed | :commanding_off | :commanding_on | :telemetry_off | :telemetry_on |
  :handled_apids_changed]`;
- `source_endpoint_ids` are read once for the whole delta (one `list_source_endpoints` call). Today
  `catalog_impact`, `nothing_in_flight` (twice) and `cancel_waiting` each list the mission's endpoints
  and `Switches.impact` lists them once per spacecraft, so the delta only lowers the statement count.

It is built by fleet (`Cadence.Control.Configuration.FleetDelta`, new, from the code that is today
`catalog_targets`, `switch_targets` and `apid_state` in `Generation`), and passed to participants.
The `GenerationBuilder` behaviour gets `delta/3` (org, mission, ids); `switch_impact/3` and
`catalog_impact/3` keep only the fleet-owned half of their result (below).

### The registry (`Management.Configuration.Participants`)

- `all/0`: the configured list, `Code.ensure_loaded!`-ed (as `Kinds.all/0` does).
- `kinds/0`: `Enum.flat_map(all(), & &1.config_kinds())` stably sorted by phase
  (`:entity` < `:derived` < `:holds`). `Kinds.all/0` becomes `Enum.map(Participants.kinds(), &elem(&1, 0))`;
  `Kinds.fetch/1`, `Kinds.lane/1` unchanged. `config :cadence_management, :configuration_kinds` is deleted.
- `assess/3`: concatenates participants' `holds` in registration order, and returns the first participant
  refusal in registration order.
- `on_apply/5`: runs participants in order, collects `{:ok, out}` into `outputs[key]`, stops on the first
  `{:error, reason}`.
- `after_activation/3`: runs participants in order; returns the first error (callers decide what an
  error means, section 4).
- `uses/4`: merges the maps of every participant per id.

Order of the composition list: fleet, ground network, contacts, commanding, telemetry. It reproduces
today's kind order exactly (section 4, "kind order").

### Phases replace list position

Today `Kinds.all/0` order is used only by `Pipeline.finalize/3` and `Pipeline.holds/3`
(`pipeline.ex:182,213`); writes follow op order. With the participant list in the order above and a
stable sort by phase, finalize order is unchanged (`SourceEndpoints` kind, phase `:entity`, before
`SpacecraftRoutes`, `:derived`) and hold order is unchanged (`Spacecraft`, `DerivedTelemetry`,
`LimitDefinition`, `MonitoringPolicy` in `:entity`, then `FramingCompatibility`, `CatalogCompatibility`,
`SwitchCompatibility`, `ApidCompatibility` in `:holds`). A test pins both orders as lists.

### Open impact vocabulary

`ConfigKind.runtime_impact/3` and `finalize/3`'s impact list lose the closed `:generation | :contacts |
:none` type: `atom()`, documented as "`:none`, `:generation`, or a key a participant reacts to in
`after_activation` (`:contacts` today)". `Submission` already stores them as a `MapSet`. The scheduler
kick is no longer a fleet function: `Control.Contacts`' participant reacts to `:contacts in
applied.impacts` at stage `:committed`. A test asserts every impact atom a registered kind can return is
`:none`, `:generation` or reacted to by a registered participant (so a typo is a failing test, not a
silently dropped notification).

## 3. Where things go (today's plane layout)

New features need an area-map entry in the same commit (unmapped features are blocking).

| New module | Layer / feature | Area, role |
|---|---|---|
| `Management.Configuration.Contracts.ActivationParticipant`, `.FleetDelta` | `Management.Configuration` (existing) | fleet, authoring |
| `Management.Configuration.Participants` | `Management.Configuration` | fleet, authoring |
| `Management.Configuration.FleetParticipant` (kinds only: the fleet kinds and the four hold kinds) | `Management.Configuration` | fleet, authoring |
| `Control.Configuration.FleetDelta` (builder) | `Control.Configuration` | fleet, orchestration |
| `Control.Commanding.ActivationParticipant` | `Control.Commanding` (existing) | commanding, orchestration |
| `Control.Contacts.ActivationParticipant` | `Control.Contacts` (existing) | contacts, orchestration |
| `Management.Comms.ActivationParticipant` (+ `.Uses`, `.ScidSharing`) | `Management.Comms` (existing) | ground_network, authoring |
| `Control.Monitoring.ActivationParticipant`, `.LimitDefinitionKind`, `.MonitoringPolicyKind` | **`Control.Monitoring` (new)** | telemetry, orchestration |

Map entries added: `"Control.Monitoring" => {:telemetry, :orchestration}`. No entry is removed. Nothing
else changes in the map: `Management.AuthoredHead` and `Management.AuthoredLayer` **stay `models`**
(section 6).

### Files and functions that move

**Commanding** (`Control.Commanding.ActivationParticipant`; S1a)
- `Generation.nothing_in_flight/4`, both calls in `build_for` (`generation.ex:~123`): become the
  participant's `assess(:apply)` refusals, in the order `{:catalog_command_in_flight, ids}` then
  `{:commanding_command_in_flight, ids}`, derived from `change.reasons` and `change.source_endpoint_ids`.
- `Generation.cancel_waiting/3` and the body of `activate_changed/5` (`generation.ex:~164-176`): become
  `on_apply(:before_activation)`. Order kept: catalog-changed spacecraft first (reason
  `"catalog_changed"`), then `commanding_off -- catalog_changed` (`"commanding_disabled"`); the actor
  map and reason string `reason <> ": " <> change_set_id` are copied unchanged. It returns
  `{:ok, %{canceled_request_ids: by_catalog ++ by_switch}}`; `Generation.activate_changed` puts the
  engine's `outputs` map into the payload where `:canceled_request_ids` is today (the payload is dropped
  before the response, `configuration.ex:344`, so the API is unchanged).
- `Control.Configuration.announce_canceled/2` (`configuration.ex:399`): becomes
  `after_activation(:committed)`: the `:commanding_changed` read update and `Timeline.settle_requests`
  with the canceled ids from `applied.outputs.commanding`.
- The commanding half of `Generation.catalog_impact/3` (`waiting`, `in_flight`, `generation.ex:~340`)
  and of `Switches.impact/3` (`commanding_off[].waiting/in_flight`): become `assess(:preview)` holds.
  The items and their ux sentences move out of `CatalogCompatibility` (`catalog_cancels_commands`,
  `catalog_command_in_flight`) and `SwitchCompatibility` (`commanding_command_in_flight`,
  `commanding_disabled_cancels_commands`) verbatim, including the `blocking` flags and the item map
  shape. The kinds call `Participants.assess/3` and place the result: `CatalogCompatibility` as
  `change_items ++ assess.holds ++ pending_items ++ unapproved_items` (the slot waiting and in-flight
  have today), `SwitchCompatibility` as `assess.holds ++ telemetry items` (commanding first, as today).
- The commanding half of `SpacecraftTraffic` (`endpoints_with_requests`, `waiting_counts`): `uses` for
  `{:spacecraft, ids}` with keys `:commanded` and `:waiting_requests`.
- `Control.Configuration.Switches`: the commanding-only helpers (`commanding_off/1`, the waiting and
  in-flight reads in `impact/3`) leave; `running/targets/keys/packet_inputs?/telemetry_*` stay (telemetry
  switches go with S7b).

**Contacts** (`Control.Contacts.ActivationParticipant`; S1b)
- `Configuration.notify_runtime/2` (`configuration.ex:455`): `after_activation(:committed)`,
  `if :contacts in applied.impacts, do: Scheduler.notify_contact_changed(mission_id)`.
- The contacts half of `ConfigUsers` (`booked/3`, `listening/4`, `reservation_transport?/2`,
  `reservation_stations/2`, `spacecraft_id/1`, with the `transport_station` and station-ref context they
  need) and of `SpacecraftTraffic` (`ReservationActivity.spacecraft_with_reservations/3`, `upcoming/4`):
  `uses` for `{:transport, ..}`, `{:ground_station, ..}` (keys `:booked_passes`, `:listening_now`) and
  `{:spacecraft, ..}` (keys `:reserved`, `:booked_passes`, `:earliest_pass_at`).

**Ground network** (`Management.Comms.ActivationParticipant`; S1b)
- `config_kinds/0`: `GroundStation`, `Transport`, `SpacecraftRoute`, `SpacecraftRoutes`,
  `FramingCompatibility` (the existing kinds do not move; only their registration does).
- `ConfigUsers.routes/2`, `profile_routes/2`, the `transports` list and `context/3`: `uses` for
  `{:transport, ..}` / `{:ground_station, ..}`, keys `:routes`, `:profile_routes`, `:transports`.
- `ScidSharing.shared_many/3` and its private helpers: `uses` for `{:scid, scids}`, key `:sharing`.
  `ScidSharing.for_viewer/3` and its helpers (viewer visibility, `Spacecraft.scid_hold_item`) are fleet
  logic (they decide what a viewer may see of another mission); they stay in `Control.Configuration`
  (renamed `Control.Configuration.ScidSharingView`) and call `Participants.uses/4`.

**Telemetry** (`Control.Monitoring.*`; S1c)
- `Control.Configuration.LimitDefinitionKind` -> `Control.Monitoring.LimitDefinitionKind`,
  `MonitoringPolicyKind` -> `Control.Monitoring.MonitoringPolicyKind` (move tool). This removes the
  `Control.Configuration -> Data.Limits/Data.Alarms` edges.
- `Configuration.converge/2`'s `Applications.decom_activation_applied(binding_set, {:fleet, entries}, fetch_active)`
  and the same call in `ActivationExecution.execute_and_record` (`activation_execution.ex:166`):
  `after_activation(:converged)` with `applied = %{origin: :change_set | :activation_execution,
  binding_set, applied: {:fleet, entries} | metadata, fetch_active: fun}`.
- `ApplicationInputs.resync_packet_inputs/3` in `Generation.derive_configurations/4`: `on_apply(:configurations_compiled)`
  with `ctx = %{mission, rows, inputs_by_catalog}`. The result is the same `:ok | {:error, term}` the `with` had,
  and it still runs before `ApplicationInputs.bases/2` and `SpacecraftAssignments.append/1`.

**Fleet, framework (S1a)**: `Management.Configuration.Contracts.GenerationBuilder`,
`Control.Configuration.Generation`, `Control.Configuration`, `Management.Configuration.Kinds`/`Pipeline`,
`Management.Configuration.Submission`/`Preview` (they read `:configuration_generation`; unchanged),
`Control.ActivationExecution`, `ActivationPolicy` untouched.

**Deleted** (no wrappers or aliases): `Management.Comms.Contracts.ConfigUsage`,
`Management.Spacecraft.Contracts.SpacecraftTraffic`, `Management.Spacecraft.Contracts.ScidSharing`,
`Control.Configuration.ConfigUsers`, `Control.Configuration.SpacecraftTraffic`,
`Control.Configuration.ScidSharing` (split as above), and the config keys `:config_users`,
`:spacecraft_traffic`, `:scid_sharing`, `:configuration_kinds`. The Management consumers
(`Comms.ConfigKinds.Transport`, `GroundStations.ConfigKinds.GroundStation`, `ArchiveHolds`, `ScidHolds`)
call `Participants.uses/4`. `Management.Configuration.Kinds` keeps its public API.

## 4. How behaviour stays identical

**Holds and refusals.** The same items (same `reason`, `blocking`, `spacecraft_ids`, `requests`,
`sentence`, `details`) in the same order. The two orders that could shift are pinned:
- catalog hold order `change, (commanding: waiting, in_flight), pending, unapproved` is kept by having the
  kind place `assess.holds` in the old slot (above); the kind builds a delta restricted to the catalog
  reasons so a commanding switch change cannot add items to the catalog slot;
- apply refusal order is `catalog in-flight, commanding in-flight` (commanding, first in the loop that runs
  before any telemetry check), then the fleet's `telemetry_inputs`, `telemetry_installed`,
  `apids_defined`. These telemetry checks stay in `Generation` (S7b), so the sequence is unchanged.

**Transactions.** The apply's participant work is exactly the work that is in the transaction today:
`on_apply(:configurations_compiled)` and `on_apply(:before_activation)` are called by `Generation` inside
the apply transaction at the old call sites (before `ApplicationInputs.bases/append`, and before
`activate/4` with its `ApprovalGate` and `FleetSnapshot.store`). `Cancellation.cancel` writes rows only (no
facts), so its position relative to `activate` matters only for row locks, and the position is kept.
`assess(:apply)` runs where `nothing_in_flight` ran. A participant's `on_apply` may use `Repo` only
(documented in the behaviour, as for `ConfigKind.write/7`).

**After commit.** `post_commit` keeps its `rescue`/`catch` that turns anything into `runtime: :degraded`.
- `:committed` stage hooks run where `notify_runtime` and `announce_canceled` ran, before `converge`.
  Sequence today: contacts kick, kinds' `after_commit`, commanding publish and settle. New: kinds'
  `after_commit` stays first only if the registry runs participants after it; I propose `after_commit_kinds`
  first, then participants in registration order (contacts kick, commanding settle). This swaps the contacts
  kick and the limit announcement. They are independent and the kick is an async notify
  (`Scheduler.notify_contact_changed`), so I consider it order-insensitive; I will assert that no test pins the
  order and say so in the report. If you want strict order, the alternative is calling the registry twice
  around `after_commit_kinds` (a `:before_kinds` stage); say so and I will do that.
- `:converged` runs only after `ensure_started` and `apply_generation` succeed, as the decom call does today;
  a non-`:ok` result gives `:degraded` (today's `else: :degraded`). In `ActivationExecution` the first error is
  returned as `{:error, reason}`, exactly what the `with` returns now, so `fail_execution` is called with the
  same reason.
- The `:contacts` impact rides in the unchanged `impacts` field of the apply result.

**Facts.** No fact is emitted by a participant that is not emitted today: limit announcement stays in
`LimitDefinitionKind.after_commit/3`, operational-event contracts are unchanged, and
`Timeline.settle_requests` still receives the same ids.

**Query cost.** Not worse anywhere; better in two places (per-spacecraft endpoint reads in
`Switches.impact` become one; the apply lists endpoints once instead of up to four times). The ground
network and contacts participants each load their own transports/stations for `uses`, so a config-in-use
check reads `Comms.list_transports` and `GroundStations.list_ground_stations` twice. That is two small
mission-scoped reads per archive stage-check; I accept it and will note it in the report (DEC-ORCH-8 asks
for one statement only where the old code had one statement for a screen query; this is neither).

## 5. Area findings expected

Owned by S1, measured on the current check output:

| Edge (source -> sink) | Files | After |
|---|---|---|
| `Control.Configuration` (fleet) -> `Control.Commanding` | 5 | 0 |
| `Control.Configuration` -> `Control.Contacts` | 4 | 0 |
| `Control.Configuration` -> `Data.Limits` | 2 | 0 (S1c) |
| `Control.Configuration` -> `Data.Alarms` | 1 | 0 (S1c) |
| `Control.Configuration` -> `Management.Comms` | 1 | 0 |
| `Control.Configuration` -> `Management.GroundStations` | 2 | 0 |
| `Control.Configuration` -> `Management.Providers` / `ProviderAccounts` | 1 + 1 | 0 |

That is 8 of the 167 edges (about 19 file pairs). New edges the node adds (all allowed by section 2):
`Control.Commanding`, `Control.Contacts`, `Management.Comms` and `Control.Monitoring` -> `Management.Configuration`
(downstream to fleet), and `Control.Monitoring` -> `Management.Governance`/`Management.MissionModels` (to
fleet, models). The old `Management.Governance (fleet) -> Management.Comms` edge, the `Reads.*` ->
`Management.Comms` edges and `Control.Missions -> Control.ActivationExecution` are not S1's. No new
cross-area finding is expected; the report will show before and after.

## 6. `AuthoredHead`, `AuthoredLayer` and the monitoring generation

The DAG asks whether `Management.AuthoredHead` / `AuthoredLayer` are Telemetry's authoring role. **Decision
proposed: no, they stay `models`; the map is unchanged.**
- Their table is `mission_model_authored_versions`, a version chain of mission-model compositions;
  `AuthoredLayer.next` merges the head's *declarations* with the set's monitoring entries and
  `MissionModels.effective_composition_revision` compiles every composition in use at it. That is the
  model's version history, which Models owns (ADR-026 section 1: "mission models and their declarations").
- The consumers that would cross an area edge if it moved are fleet's: `Generation.at_head` runs for every
  derivation (`generation.ex:~597`), and `Configuration.committed/1` maps the authored-version constraint
  errors in the generic apply (`configuration.ex:~237`). Moving them to telemetry creates fleet to telemetry
  edges, or two more callbacks for a vocabulary only one lane uses.
- So `MonitoringGeneration`, `AuthoredVersions` and `at_head/3` do not move in S1. S7b / the extraction of
  Models can re-home them with `Control.ModelPromotion` (models, orchestration) if wanted. The monitoring
  *kinds* (`MonitoringPolicyKind`, `LimitDefinitionKind`) move to telemetry and call
  `Control.Configuration.MonitoringGeneration.compositions_in_use/2` (telemetry to fleet, allowed).
- I would log this as `DEC-S1-1`. If you want the generation in telemetry anyway, the cost is one optional
  callback `build_generation(input)` on the participant, called by `Generation.build/1` for the matching
  lane, plus a `commit_refusal(error)` callback for `committed/1`; I would still keep `at_head` in models.

## 7. Tests

Run per app, after the gate (`GATE_BASE=areas/integration scripts/gate backend`). Postgres headroom check
before each batch over 20 files.

`cadence_control` (the main set):
- `test/cadence/control/management/configuration/`: `apid_generation_test`, `batched_spacecraft_changes_test`,
  `change_set_approve_comment_test`, `change_set_approve_refusals_test`, `change_set_review_record_test`,
  `change_sets_test`, `composition_pins_apply_test`, `composition_pins_test`, `config_kinds_test`,
  `derived_telemetry_kind_test`, `rollback_test` (sets `:spacecraft_traffic` today: changes to registering a
  test participant), `switch_generation_test`, `switch_owner_test`
- `test/cadence/control/management/spacecraft/scid_holds_test.exs`, `test/cadence/control/integration/spacecraft/archive_holds_test.exs`
- `test/cadence/control/data/configuration/limit_definition_kind_test.exs`, `test/cadence/control/configuration/apids_test.exs`
- `test/cadence/control/activation_generations_test.exs`, `activation_author_separation_test.exs`,
  `activation_requests/refusals_test.exs`, `activation_generations/contracts/operational_events_test.exs`,
  `model_promotion/approval_gate_test.exs`, `management/governance/activation_lock_order_test.exs`,
  `management/contact_planning/fleet_snapshot_evidence_test.exs`
- commanding cancellation and request activity: `test/cadence/control/commanding/` files matching
  `cancellation|request_activity|timeline` (listed in the report)
- new: `participants_test` (registry order, phases, open impacts check), `commanding/activation_participant_test`
  (assess preview/apply, on_apply cancel, after_activation settle, uses), `contacts/activation_participant_test`,
  `monitoring/activation_participant_test`
`cadence_management`: `test/cadence/management/configuration/change_set_lanes_test.exs` (sets
`:configuration_kinds` today: changes to a test participant), `spacecraft/apid_compatibility_test.exs`,
`fleet_snapshot_test.exs`, `activation_actor_documents_test.exs`, `plane_test/management/activation_governance_test.exs`,
new `configuration/participants_test` (registry only, with a stub participant).
`cadence_platform`: `test/cadence/platform/architecture/config_inversion_test.exs` (pins the config keys
and the impl module names; updated for `:activation_participants` and the deleted keys) and the AM1 area tests.
`cadence_reads`: `test/cadence/reads/integration/configuration/config_in_use_test.exs` (calls
`ConfigUsers.transport_uses`; now asserts the same map through the merged `uses`),
`change_set_outcome_kinds_test`, `integration/spacecraft/{fleet_configuration_activation,configuration_activation}_test`,
`control/{activation_resume,activation_preflight}_test`, `action_queue/change_set_items_test`.
`cadence` (root): `test/cadence/root/integration/` files that name activation, change sets or switches
(listed in the report).
`cadence_web`: `console/{activation_configuration_changes_api,spacecraft_workspace_switches_api,change_set_approve_refusals,activation_*}_test`
(console contract: same JSON; `scripts/gate all` only if one changes, and I do not expect to).

Moved tests assert what they asserted before; the only edited assertions are the ones that put an old config
key (`rollback_test`, `change_set_lanes_test`, `apid_generation_test`) or call a deleted module
(`archive_holds_test`, `scid_holds_test`, `config_in_use_test`).

## 8. Risks

1. **Order of independent after-commit effects** (section 4); flagged with an alternative.
2. **`on_apply` stage placement** is the part most likely to be wrong by one statement; the lock-order test
   (`activation_lock_order_test`) and the `change_sets_test` apply paths cover it.
3. **Hold item order**: pinned by a list assertion in a new test over a preview that touches catalog and switch
   together.
4. **`uses` keys always present**: the console decodes `routes, profile_routes, booked_passes, listening_now,
   transports` for in-use refusals. If a participant were not registered a key would vanish. `Participants.uses/4`
   will fill the five keys with their empty values for `{:transport, ..}` / `{:ground_station, ..}` so the shape
   is a registry guarantee, and a test pins it.
5. **Test configs that replace lists** (a list is replaced, not merged): `Application.put_env(:cadence_management, ...)`
   in three tests, and two layer test configs (`apps/cadence_control/config/test.exs`, Management's
   `config/layer.exs`) must carry the full participant list for their own run.

## 9. Split the node: yes, into three

| Node | Scope | Depends on |
|---|---|---|
| **S1a** framework + commanding + fleet | behaviour, `FleetDelta`, `Participants`, kinds/phases (`FleetParticipant` plus empty participants for the other areas that list their kinds only: ground network, telemetry), open impacts, `GenerationBuilder.delta/3`, `Generation` and `Configuration` fan-out, commanding assess/on_apply/after_activation/uses, `CatalogCompatibility` and `SwitchCompatibility` using `assess`, tests for all of it | AM1 |
| **S1b** contacts + ground network | `ConfigUsers`, `SpacecraftTraffic`, `ScidSharing` split and deleted, the three ports and their contracts deleted, scheduler kick as `after_activation`, the Management consumers (`Transport`, `GroundStation`, `ArchiveHolds`, `ScidHolds`) on `uses`, `ScidSharingView` | S1a |
| **S1c** telemetry | `Control.Monitoring` (new feature, map entry), the two kinds moved, decom hook as `after_activation(:converged)` in both paths, packet-input resync as `on_apply(:configurations_compiled)` | S1a |

S1b and S1c touch disjoint files (S1c: `limit_definition_kind`, `monitoring_policy_kind`, the decom lines in
`configuration.ex` and `activation_execution.ex`, the resync lines in `generation.ex`; S1b: `config_users`,
`spacecraft_traffic`, `scid_sharing`, `notify_runtime`), and both only add one config entry each, so they can run
in parallel after S1a; the orchestrator resolves the two-line config merge. S1a leaves ground network and
telemetry participants as modules that list kinds only, so `:configuration_kinds` can be deleted in S1a
(one source of truth from the first node) without a half-state.

Estimated size: S1a is the largest (it carries the framework and `Generation`); S1b and S1c are each
mostly moves plus the participant functions. I would not split S1a further: the behaviour is only exercised
end to end by a real participant, and commanding is the one that touches every callback.

## 10. Questions for the orchestrator

1. Approve the callback deviations in section 2 (`on_apply` stage, two `after_activation` stages, `assess`
   mode in the delta, `uses` keyed by use kind)?
2. Approve leaving `MonitoringGeneration`, `AuthoredVersions`, `at_head` and `AuthoredHead/Layer` in
   models/fleet (DEC-S1-1) instead of moving the generation to telemetry?
3. Strict after-commit order (two registry calls) or the single call with the contacts-kick / limit-announcement
   swap?
4. Approve the three-node split S1a, S1b, S1c (S1b and S1c parallel)?
