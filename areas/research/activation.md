# Research: fleet configuration, activation and the cross-area fan-out

Investigation of 2026-12-15 at develop 640fb087c (read-only). Paths are relative to `apps/`. Feeds S1,
S6, S7, E3 and E4.

## 1. The configuration model (verified)

- **Config kind** (`cadence_platform/lib/cadence/platform/config_kind.ex`): a behaviour for one kind
  of governed entity. It maps the entity to and from a JSON document and implements `load`,
  `normalize`, `validate`, `write`, `finalize`, `holds`, `stage_check` and `after_commit`, plus
  `runtime_impact`, which can only return `:generation | :contacts | :none`. The kinds are one
  ordered list in `cadence/config/config.exs:70-97`, read by `Management.Configuration.Kinds`
  (`kinds.ex:14`).
- **Change sets** (`Management.Configuration`, about 3.6k lines): stage, preview, submit, review,
  apply. Each apply writes a revision to the ledger.
  - Lanes are `configuration` and `monitoring`.
  - The monitoring lane's authored layer and head (`AuthoredLayer`, `AuthoredHead`) are the mission's
    versioned layer of limits and alarm rules.
- **Generation** (`Submission`, `submission.ex:263`): inside the apply transaction, the change set
  calls one configured `GenerationBuilder`, which is `Control.Configuration.Generation` (786 lines).
  It:
  - computes catalog, switch, APID and framing changes;
  - persists the binding set through `Governance`;
  - checks `ModelPromotion.ApprovalGate`;
  - stores `FleetSnapshot`;
  - creates `Management.Activations.request_from_change_set`;
  - records the generation with `ActivationGenerations.record_binding_set_activation`
    (`generation.ex:663-698`).
- **Second path:** a per-spacecraft review (`SpacecraftConfiguration`) creates an activation request.
  `ActivationPolicy` decides whether it needs approval, then `ActivationExecution.execute` hands the
  generation to the runtime (`activation_execution.ex:131-166`).
- **FleetSnapshot:** the per-spacecraft runtime entries, stored content-addressed. Each entry carries
  `catalog_revision_id`, `source_endpoint_ids`, `commanding_enabled` and the mission-model plans
  (`fleet_snapshot.ex:414-416`).
- **ModelPromotion:** the approval gate and withdrawal for mission-model revisions.

## 2. The fan-out is concentrated in `Control.Configuration` (verified)

The activation core (`ActivationGenerations`, `ActivationExecution`, `ActivationRequests`,
`ModelPromotion`) only names fleet and model features and the Data runtime contracts. Knowledge of
other areas sits in `Control.Configuration` (3,327 lines across 14 files):

- **Commanding**
  - `configuration.ex:400-401`: publishes `:commanding_changed`, then `Timeline.settle_requests` for
    commands the apply canceled.
  - `configuration/generation.ex:379-380` and `:443`: `RequestActivity.waiting` / `in_flight` feed
    the catalog HOLD and refuse the apply while a command is in flight.
  - `configuration/generation.ex:633-637`: `Cancellation.cancel` inside the apply transaction.
  - `configuration/switches.ex:49-50` and `configuration/spacecraft_traffic.ex:30,63`: the same reads,
    for the switch and archive HOLDs.
- **Contacts and ground network**
  - `configuration.ex:456`: `Scheduler.notify_contact_changed` when the impact is `:contacts`.
  - `configuration/config_users.ex:77-85,161,193`: `Comms` routes and transports, `GroundStations`,
    `ReservationActivity.booked_ahead` and `OpenContacts.list`, for station and transport in-use
    checks.
  - `configuration/spacecraft_traffic.ex:21,53`: reservations for the archive HOLD.
  - `configuration/scid_sharing.ex:150,157`: `Providers` and `ProviderAccounts`.
- **Telemetry and monitoring**
  - `configuration/limit_definition_kind.ex:42-148`: appends, retires and announces through
    `Data.Limits`; `:178` reads `Data.Alarms`.
  - `MonitoringPolicyKind` and `MonitoringGeneration` (about 600 lines).
  - `configuration.ex:427` and `activation_execution.ex:166`: `Applications.decom_activation_applied`.
  - `configuration/generation.ex:505`: `ApplicationInputs.resync_packet_inputs`.
- **Mission runtime**
  - `configuration.ex:418-420`: `Missions.Reconciler.apply_generation`.

About 1.37k of the 3.3k lines are other areas' logic. The plane rules forced it there: the limits kind
spans Data.Limits and Management.Governance, so it could only live in Control. The `:contacts` atom
exists because a Management Comms kind cannot call the Control scheduler.

## 3. Inversion: what exists, and the proposal adopted in ADR-026 (S1)

**Already in place:**
- Config kinds are fully inverted: the change-set engine names none of them.
- About 13 config ports under DEC-SP-4 and DEC-Z1a-2.
- The runtime contract is generic: `BindingSet` and capability definitions
  (`packages/cadence_capabilities`).

**What is missing:**
- `ConfigUsers`, `SpacecraftTraffic` and `GenerationBuilder` each know three areas.
- `runtime_impact` is closed.
- The kinds list is one global ordered list.
- `GenerationBuilder` has fixed catalog-specific callbacks (`apid_impact`, `switch_impact`,
  `catalog_impact`).

**Proposal.** Fleet owns a `Contracts.ActivationParticipant` behaviour, and areas register
implementations through a composition list.
- `config_kinds/0`: the area's kinds, each with a phase (`:entity | :derived | :holds`) that replaces
  ordering by list position.
- `assess(org, mission, delta)`: read-only, returns `%{holds, refusals}`. Commanding's waiting and
  in-flight checks move here.
- `on_apply(org, mission, delta, ctx)`: inside the transaction, Repo only. Commanding's cancellation
  and telemetry's packet-input resync move here.
- `after_activation(org, mission, applied)`: replaces the `:contacts` atom, the timeline settle and
  the decom hook.
- `uses(org, mission, {kind, id})`: returns `[%{kind, count, items}]`. Replaces `ConfigUsers` and
  `SpacecraftTraffic`.

`delta` is a `FleetDelta` per spacecraft: `{spacecraft_id, scid, source_endpoint_ids, before, after,
reasons}`.

Further changes:
- Per-area switches in the fleet entry may become `capabilities: %{participant_key => enabled}`
  instead of `commanding_enabled` (an open question in the ADR follow-ups).
- The limit and monitoring kinds move to Telemetry; `ScidSharing` moves to Ground network.
- A quick first step: Comms kinds can kick the scheduler from their own `after_commit/3`, which
  `configuration.ex:442-452` already supports.

Under ADR-025's plane rules, participants register at Control, because Management kinds cannot call
Control.

## 4. Shared kernel (counts from the feature graph)

| Feature | Features referencing it | Outside fleet | What they use |
|---|---|---|---|
| `Management.Spacecraft` | 65 (94 files) | 36, mostly Reads; plane users include `Comms`, `Control.Contacts`, `ContactRequirements`, `PassPrediction`, `Commanding` | id, name, SCID, `lifecycle_state` (`contacts/runtime.ex:230-243`, `commanding/release_target_guard.ex:46`, `active_identities` → `%{id, name, scid}`) |
| `Management.SourceEndpoints` | 26 | 15 (commanding, ground network) | `fetch_source_endpoint`, `spacecraft_ids`, `managed_source_endpoint_id` |
| `Management.MissionModels` | 24 | 4 | Commanding uses `fetch_plan`, `declarations`, `command_argument_choices` |
| `Management.Catalog` | 33 | 4 | The `data.Telemetry` edge is only a comment (`observation_provenance.ex:136`) |

`cadence_data` has no real reference to Management.

The kernel (ADR-026 §4) is a spacecraft ref, a source endpoint ref, and Platform's mission. Ground
station identity belongs to Ground network.

## 5. Where Applications and the settings modules go

- **`Management.Applications`** (3.7k lines) splits:
  - the framework (`Registry`, `ApplicationInstallations`, the definitions in `Contracts`,
    `MissionBindingContribution`, about 1.2k lines) goes to Fleet;
  - `packet_bindings` (1,144 lines plus rows), `telemetry_decom` (411) and `apid_selection` go to
    Telemetry.
- **`Platform.PassReviewSettings`** belongs to Contacts. Its users are
  `control/contacts/pass_results.ex`, `reads/pass_review.ex` and
  `management/settings/pass_review_section.ex`.
- **`Platform.ScopedSettings`** is generic storage and stays in Platform.
- **`Platform.ConfigurationSettings`** goes to Fleet.
- **`Management.Settings`** hardwires `PassReviewSection`, `ConsoleSettings` and `ActivationPolicy`
  (`settings.ex:7,113-117`) next to the application-provided `settings_sections` (`:85`). Areas
  should register their sections through `SettingsSectionDefinition`.
