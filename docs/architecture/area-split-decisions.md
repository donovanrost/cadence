# Area split decisions

The decision log from building [ADR-026](../decisions/026-product-areas.md) (product areas,
2026-12-15 to 2026-12-17). It was kept in `areas/DECISIONS.md` while the work ran as a DAG of nodes
on `areas/integration`; the DAG, node reports and scaffolding were removed when it landed (X2), and
remain in git history on that branch. DEC-* ids cited in code and docs resolve here. The decisions
of the earlier plane split are in [plane-split-decisions.md](plane-split-decisions.md).

## Open follow-ups

- **Attention request cost (BUG-S4-1).** The action-queue request makes about 112 queries, above the
  50-per-request budget. ADR-026 §5's trigger for an Attention projection is met; not built.
- **Upward foreign keys (DEC-DB-1).** Five foreign keys point from an earlier area to a later one
  (`contacts.provider_reservations` → contact planning ×3, `models.mission_model_authored_versions` →
  fleet ×2). They are kept because the code maps their errors; removing them is a design change.
- **Config-inversion check (DEC-AZ).** It accepts the documented behaviour in any area; it should
  require the reader's area or one upstream.
- **Organization audit refresh (DEC-S5b-1).** The projection refreshes on a TTL; fact-driven refresh
  per writer is pending. Sources without an "entries since" read are read in full on each refresh.
- **Attention wire shape (DEC-ORCH-4).** Option B, a nested `detail`, is a possible follow-up;
  the console could also use the per-item `actions` instead of its own vocabulary.
- **Attention placement.** Revisit how much of Attention can be composed in the console from each
  area's API, and whether what remains (alerting) belongs elsewhere (ADR-026 follow-ups).
- **COP-1 ownership (DEC-S3-2).** The gateway is Commanding's; the checkpoint machinery and some
  COP-1 residue stay in the Mission runtime.
- **Flake (BUG-E4b-1).** `ProviderStage3BoundaryTest` hit a listen-port collision once under load.
- **Naming and size.** `ContactPlanning.Planner.Planner` reads awkwardly; several modules exceed
  1000 lines (checker warnings): `Fleet.Governance`, `DataConnections.DataSources`,
  `Contacts.Bookings.ProviderReservations` and four in Contact planning.
- **Role wording.** Module docs still describe roles in plane words ("Control's boundary",
  "data plane"); ADR-026 keeps planes as roles, so this is wording only.
- **Selective CI per area (DEC-CI-2)** is deferred.
- **Not yet run on this tree:** CI, browser e2e, the scale workflow, and `dev/stack reset` with the
  REST seeds (Docker was down at MS2).

Decisions made while executing [DAG.md](DAG.md) (format in [AGENT_GUIDE.md](AGENT_GUIDE.md)). The
decisions ADR-026 records are not repeated here. X2 moves this file to
`docs/architecture/area-split-decisions.md`.

## DEC-ORCH-1: extraction moves module and file together
- Context: ADR-026's sequence has phase 2 (namespace moves) and phase 3 (apps) as separate steps.
- Choice: one E node per area does both, moving `Cadence.<Layer>.<Feature>` straight to
  `Cadence.<Area>.<Feature>` in `apps/cadence_<area>`, upstream areas first.
- Consequence: every file moves once. The plane apps shrink with each extraction and E12 removes
  them. The checker's classification moves from module prefix to the area map in X0.

## DEC-ORCH-2: no CI and no push during the DAG
- Context: the user, 12-15: "All this will be merged into develop when the whole DAG is done."
- Choice: the milestones run full local suites and `scripts/gate all`. Nothing is pushed. After X2 the
  orchestrator merges `areas/integration` into local `develop`.

## DEC-AM1-1: the area map lives in `apps/cadence_platform/priv/architecture/area_map.exs`
- Context: the checker needs a checked-in map of `{area, role}` per feature.
- Choice: an Elixir data file (`%{"<Layer>.<Feature>" => {area, role}}`, the key is `Layer.feature_key/1`), read with
  `Code.eval_file` from the repo root by `Cadence.Platform.Architecture.AreaMap`. One line per feature, so it merges
  line by line. A `# planned:` comment marks the five Platform flight features.
- Consequence: a new feature needs its entry in the same commit (an unmapped feature, or an entry whose feature is
  gone, fails the check). X0 moves classification from the module prefix to this map; the file moves with the check.

## DEC-AM1-2: the areas counts are their own summary line, edges are feature pairs, roles are never deduplicated
- Context: `scripts/gate` fails when any number after `dependency boundaries:` on that line is non-zero, so counts
  appended to that line would fail the gate while the findings are informational.
- Choice: `Architecture areas: N cross-area edges, N role edges, N cycles, N unmapped features.` is printed on the
  line after the boundaries line. One finding per (source feature, sink feature), with the number of referencing
  file pairs as its weight. Details:
  - any area may reference `attention`'s top module and `Contracts`; a module `Cadence.<Layer>.<Feature>.Runtime.*`
    (a runtime plug-in) may reference `mission_runtime`;
  - the three role rules apply to every cross-feature edge, so an edge can be both a cross-area and a role finding;
  - a `runtime` feature may reference a `runtime` feature of its own area (sibling plug-ins in one `Runtime`
    namespace), which the DAG text does not say; every other target must be `mission_runtime`, `platform` or a
    `Contracts` module;
  - cycles are the strongly connected components of all cross-area edges (including those into `platform`).
- Consequence: `--areas-strict` (AZ) makes cross-area, role and cycle findings fail. AZ may want to extend the plug-in
  rule to the `Cadence.<Area>.Runtime.*` namespace once the areas exist (phase 2).

## DEC-AM1-3: judgement calls in the area map
- Context: `research/assignment.tsv` is provisional; every feature was re-read against ADR-026 section 1. 155 of the
  340 changed (12 of them only the rename `data_sources` to `data_connections`). The report lists the calls.
- Choice and consequence: see `areas/nodes/AM1.md`, "Judgement calls". They only decide where a feature's findings
  show up; each moves with one line of the map.

## DEC-ORCH-3: AM1 review
- The area counts print on their own line (`Architecture areas: …`), so the gate's
  `boundaries:` parse stays blocking-only. Accepted.
- A runtime feature may reference a runtime feature of its own area (sibling plug-ins). Accepted;
  AZ updates the plug-in module pattern to `Cadence.<Area>.Runtime.*`.
- The layer wiring modules (Application, Supervisor, Composition) go to X0. Monitoring authored layer
  versus models goes to S1.

## DEC-ORCH-4: S4 design review
- The contract lives in `Cadence.Platform.Attention` for now (generic, no flight logic). E2 extracts
  it to the Attention app.
- Read side: the `Reads.*Attention` sources. Act side: Actors in the owning plane features.
- The wire shape is preserved and gains a per-item `actions` field (Option A). Option B, a `detail`
  nesting, is a follow-up.
- Split: S4 (S4a: contract, sources, actors) then S4b (queue kinds, ActionQueue deletion, console).
- Area calls: the ingest-side sources and job-outcome sources go to contacts; setup goes to
  workspace.
- Issue flags `acknowledged?` and `lead?` are accepted.
- The action-queue request is measured at 127 queries (about 103 after S4), above the 50 budget. That
  meets ADR-026 §5's trigger for the projection. Logged as BUG-S4-1 for after the DAG, not built
  now.

## DEC-ORCH-5: S1 design review
- `ActivationParticipant` lives in `Management.Configuration.Contracts`, with a registry wired from
  the root config. It replaces `:configuration_kinds`, `:config_users`, `:spacecraft_traffic` and
  `:scid_sharing`.
- These callback changes are approved because they keep behaviour identical: staged `on_apply/5`,
  `after_activation` at `:committed` and `:converged`, the assess mode in the delta, and `uses` as a
  map.
- The after-commit order stays strict: two registry calls around `after_commit_kinds`.
- DEC-S1-1: only the two monitoring kinds move to `Control.Monitoring` (telemetry). The monitoring
  generation and the authored layer stay for now, and X0 decides their final area.
- Split: S1 (S1a: framework plus commanding), then S1b (contacts and ground network) and S1c
  (telemetry), in parallel.

## DEC-ORCH-6: S3 design review
- A plug-in manifest (`Contracts.Plugin`, one per feature, listed in `config :cadence_data,
  :runtime_plugins`). The engine's own families go through `BuiltIns`.
- Output sinks: telemetry storage, then source watermarks, then semantic observations. Alarm episodes
  stay in the observation transaction.
- The watermark merge keeps running before storage's observation-facts publish, as today; the sink
  contract gets the hook ordering it needs.
- `Sample` → `Data.Runtime.Contracts.Sample` and `Profiler` → `Data.Ingress.Profiler`: the engine
  owns its output type.
- The semantic-runtime state moves into the engine as `Data.SemanticRuntime`. `Observations` and
  `Alarms` stay in telemetry.
- The COP-1 code left in `ProtocolCheckpoint`, `UplinkSessions` and the TCP adapter stays for now;
  it is tied to ADR-026's COP-1 follow-up.
- Split: S3 (S3a), then S3b, then S3c.

## DEC-S3-1: the runtime plug-in manifest is a config list; its order is the contribution order
- Context: ADR-026 S3, the capability registry was a literal map in `Data.Capabilities.Registry`.
- Choice: `config :cadence_data, :runtime_plugins, [modules]` in `cadence_data/config/layer.exs` (like `job_handlers`); each module implements `Cadence.Data.Runtime.Contracts.Plugin` (S3a: `families/0`). `Cadence.Data.Runtime.Plugins` reads and validates it; a family key provided twice raises. `Registry.default/0` returns `Plugins.families/0`. The engine's own families are the `Cadence.Data.Capabilities.BuiltIns` plug-in.
- Consequence: S3b adds sink, children, retention and compose callbacks to the same behaviour. At E1 the key moves to the root's composition block and needs the DEC-SP-4 port line.

## DEC-S3-2: COP-1: the gateway is Commanding's, the checkpoint machinery the engine's
- Context: ADR-026 open question "is COP-1 Commanding's or the runtime's protocol".
- Choice: `UplinkGateway` (+ `Checkpoint`) is `Cadence.Data.Commanding.Runtime.UplinkGateway`, provided by `Cadence.Data.Commanding.Runtime.Plugin`. `ProtocolCheckpoint`, `UplinkSessions.clcw_report` and the TCP adapter's CLCW ingest keep their COP-1 knowledge for now (D3); they name only the CCSDS package, so the checker does not see them.
- Consequence: a later node may add generic `TransportExtension` callbacks (`automatic_checkpoint?/1`, `checkpoint_timer_keys/1`, a term codec); checkpoint documents are versioned (`cop1_fop_v1`), so it is behaviour-sensitive.

## DEC-S3-3: Data.Contacts is gone; its API is Data.Runtime and Data.IngressJournal
- Choice: contracts to `Data.Runtime.Contracts`; lifecycle calls use the existing `Data.Runtime.*_realized_contact*`; new `Data.Runtime.{contact_backlog, contact_incomplete_at_end, contact_scid_checks, listener_refusals}` (bodies in `Runtime.ContactApi`); the journal-disk functions are `Data.IngressJournal.{enabled?, journaled_stream_ids, volume, stored_streams, open?, stored_stream_drain, reclaim_stored_stream}`.
- Consequence: the `Data.Contacts` area-map entry is removed.

## DEC-S1-1: the authored layer and the monitoring generation stay with models and fleet
- Context: the DAG listed `MonitoringGeneration` with the monitoring kinds as moving to Telemetry, and asked whether
  `Management.AuthoredHead` and `AuthoredLayer` are Telemetry's authoring role.
- Options: (a) move the kinds and the generation to telemetry; (b) move only the two monitoring kinds.
- Choice (b), approved by the orchestrator for now. `AuthoredHead`, `AuthoredLayer`, `AuthoredVersions`,
  `MonitoringGeneration` and `at_head/3` stay where they are and stay mapped `models`/`fleet`: they are the
  version chain of mission-model compositions, and fleet's `Generation.at_head` and `Configuration.committed/1`
  call them in the generic apply, so moving them would add fleet to telemetry edges or two more callbacks.
- Consequence: S1c moves only `LimitDefinitionKind` and `MonitoringPolicyKind` (to `Control.Monitoring`); the
  monitoring kind calls `MonitoringGeneration.compositions_in_use/2` (telemetry to fleet, allowed). X0 decides
  their final area.

## DEC-S1-2: participant order is ground network, fleet, contacts, commanding, telemetry
- Context: the one global kinds list put `FramingCompatibility` (ground network) before `CatalogCompatibility`
  (fleet) among the HOLDs, and the entity kinds of three areas interleaved.
- Choice: the composition lists the participants in that order; a stable sort by phase (`:entity`, `:derived`,
  `:holds`) then gives the same finalize order and the same HOLD order as the list did. Pinned by
  `participants_order_test`.
- Consequence: a new participant is placed by the order of the HOLDs it must keep.

## DEC-S1-3: three after-activation stages, and the delta's endpoints
- Context: the strict after-commit order (contacts kick, the kinds' `after_commit`, commanding's settle, the runtime
  converge, the decom hook) needs a hook before and after `after_commit_kinds`.
- Choice: `after_activation/3` is called with `stage` `:committed`, `:announced` and `:converged` (a third stage
  beyond the design's two, as the orchestrator ruled "two registry calls around `after_commit_kinds`").
  `FleetDelta` changes also carry `display_name` (a hold names Name + SCID).
- Consequence: S1b's scheduler kick is `after_activation(:committed)`; S1c's decom hook is `:converged`.

## DEC-S4-1: the attention contract lives in `Cadence.Platform.Attention`
- Context: Reads has no authority, so an action must run in the owning plane feature; Attention may depend only on Platform.
- Options: contract in Reads, in Control, in a new app now. Choice: Platform (area map `{:attention, :platform}`); E2 moves it to the Attention app as `Cadence.Attention`.
- Consequence: any area implements `Contracts.Source` (read side) and `Contracts.Actor` (act side); the root lists them under `:attention_sources`, `:attention_actors`, `:attention_directory`.

## DEC-S4-2: two behaviours, generic `act`
- `Attention.act/6` resolves the source, authorizes `:operate_mission`, finds the issue as it was (`Source.issue/2`), has the registered actor write and the source build the answer (`outcome/4`, `error/3`). Reads writes nothing; web names no source.

## DEC-S4-3: the console wire shape is preserved (Option A)
- The per-kind keys stay in `ActionQueueJSON`, taken from `issue.fields`; the attention routes, bodies and errors are unchanged. Option B (nested `detail`, about 12k lines of `features/now`) is a follow-up. `actions` per item is added in S4b.

## DEC-S4-4: sources by owning area
- ingress_backpressure, archive_quarantine, listener_refusal, job_outcome_unknown and station issues are `contacts` (they name the pass; Mission runtime may depend only on Platform and Telemetry not on Contacts); setup is `workspace`. The rest follow `S4-design.md` section 4. The generic builders `Reads.AttentionIssue` / `AttentionObject` sit in `contacts` until S4b and E2.

## DEC-S4-5: a load derives its counts from the issues
- `Attention.load` no longer asks every source for counts (nothing read them); `Attention.counts/2` stays the cheap `/counts` path with `superseded_by/0` for the hidden runtime count.

## DEC-S4-6: `Directory` stands in for the fleet directory
- `Reads.AttentionDirectory` names spacecraft (id, name, scid) in one batched read; S6 repoints `:attention_directory` at the fleet directory.

## DEC-S3-4: output sinks persist in plug-in order, then publish after all of them (S3b)
- Context: DEC-ORCH-6: the watermark merge must keep running before storage's observation-facts publish.
- Choice: `OutputSink.persist/4` runs for every sink in plug-in order (telemetry storage, source watermarks, semantic observations); only then `publish/3` runs for every sink in the same order. The telemetry sink's `persist/4` writes the history, identity states and current values and hands the watermark attributes on (`persisted[:source_watermarks]`); the watermark sink merges them; the telemetry sink's `publish/3` announces `ObservationsCommitted`.
- Consequence: one observable change. The facts used to be published before `Observations.persist_many`; they are now published after it, so a batch that fails in Observations announces nothing (it used to announce and then retry). Facts still follow the watermark merge. A multi-mission batch writes every mission group before it announces any (the groups used to write and announce one after the other). Pinned by `runtime/sinks_test.exs` and `runtime/output_sinks_order_test.exs`.

## DEC-S3-5: the sink states live in the persistence policy; Data.Composition holds plug-in policies (S3b)
- Choice: `Persistence.policy/4` takes `sinks :: [{module, state}]` (key `:sinks`) instead of the telemetry storage policy. `Data.Composition` loses its telemetry policy fields and gains `plugins :: [{plugin, policy}]` (`Composition.plugin_policy/2`); each plug-in's `compose/2` reads the option keys tests already pass. `Data.Telemetry.composed_policies/1` hands the telemetry ones to the Reads and root compositions. The executor and projector take `:persistence_policy` only (no `:current_value_store_policy`/`:telemetry_storage_policy`).
- Consequence: tests that built an executor, projector or persistence policy with the telemetry policies build the policy with `TelemetryPersistencePolicies.persistence/4` (test support) or `Composition`.

## DEC-S3-6: Storage keeps its whole write path for callers with no sinks (S3b)
- Choice: `Storage.persist_prepared_results/3` and `persist_samples/3` (the QuestDB history store's path) still write, merge watermarks and announce in one call, over the same `write_prepared_results/3` and `publish_written/3` the sink uses. `Storage` therefore still references `SourceWatermarks` (one `Data.Telemetry -> Data.SourceWatermarks` role edge).
- Consequence: removing that edge needs the history store's write to go through the sinks (a later node).

## DEC-ORCH-7: S3b review
- DEC-S3-4 is accepted as a deliberate behaviour change. Observation facts publish after every sink
  has persisted, so a subscriber never sees a fact before its observation exists. A failed batch
  announces nothing until its retry succeeds. The watermark merge still runs before the publish.
  Listed for the user in the landing summary.

## DEC-ORCH-8: S2 design review
- One node, in commit order: the Providers move, then CommandWindow and OpportunityCapability, then
  plan execution, then the outcome callback and resolution split, then the commanding batch.
- DEC-S2-1: the booking-outcome callback keeps today's semantics. It runs synchronously in the
  caller, and each plan write opens its own transaction, joining any outer one. ADR-026 decision 4
  holds in substance: no asynchronous fact.
- Remaining Ground network → Contacts edges (provider grants, provider events, mission providers) go
  to X0, E6 and E7.

## DEC-S4b-1: the queue kinds are attention sources; `Attention.load` is the queue
- Context: S4's table makes alarms, flight events, stale and never-heard craft, limits, failed commands, approvals, setup, change sets, missed passes and stations sources of their areas.
- Choice: seven `Reads.*.QueueSource` modules (telemetry 3, commanding, workspace, fleet, contacts) register in `:attention_sources` beside the 19. `Source.counts/2` and `resolved_since/3` became optional (a queue source has neither, so `/counts` and the `resolved` list are unchanged), and `Source.meta/1` is new and optional (`stale_after_s`, `failure_lookback_s`, `alarms_truncated`, `missed_pass_horizon_s`). `Attention.load` returns `priorities` (`Merge.counts`), `meta`, `observed_at` and, with `members: true`, the directory's `members`. Its open/acknowledged `counts` still derive only from sources that count.
- Consequence: the controller is `Attention.load(scope, mission, members: true)` plus the named `resolved` entries; wire shape unchanged, `actions` added per item.

## DEC-S4b-2: the directory also names queue members
- Choice: `Directory.members/3` (id to the queue member: name, SCID, plane, freshness, violating points; the fleet facts are nil outside the fleet) joins `names/3`; `Reads.FleetStatus.Members` (telemetry) replaces `Reads.AttentionDirectory` and shares one memoized `FleetStatus.load` with the telemetry sources. Alarm episode facts per member travel in the issue's `fields.member_extras`.
- Consequence: only the alarm source (it needs the fleet's craft to filter episodes) reads the fleet; the commanding and contacts sources name craft by id through the directory, so they add no cross-area edge. A failed command or a station issue on a craft that left the fleet (archived) now names it (before it was dropped from the members); every other member is as before.

## DEC-S4b-3: helpers moved to the sources that own them
- `ActionQueue.ContactStartItem` and `ScidMismatchItem` became `ContactStartAttention.StartFields` and `ScidMismatchAttention.MismatchFields`, `SourceKeys` became `AttentionObject.SourceKeys` (manifest `areas/scripts/S4b/moves.txt`). `Reads.AttentionIssue`/`AttentionObject` stay with contacts; dissolving them into the sources stays with E2.


## DEC-ORCH-9: S4b review
- DEC-S4b-2 is accepted: craft that have left the fleet are named through the directory instead of
  dropped from the queue members, which follows UI rule 5 (Name + SCID on every target row). Listed
  for the user in the landing summary.

## DEC-S7a-1: the five Platform flight features take the plane that fits their callers
- Context: ADR-026 section 1 says Platform has no flight logic; the moves are in today's plane layout.
- Choice: `PassPredictionJobs` -> `Cadence.Management.PassPredictionJobs` (ground network; called by Management.GroundStations and Control.PassPrediction); `EphemerisUploadJobs` -> `Cadence.Control.EphemerisUploadJobs` (ground network; only Control.ElementSets and Control.Providers call it); `PassReviewSettings` -> `Cadence.Management.PassReviewSettings` (contacts); `ConfigurationSettings` -> `Cadence.Management.ConfigurationSettings` (fleet); `PointCatalog` -> `Cadence.Management.PointCatalog` (telemetry).
- Consequence: no Management -> Control edge; the files moved from cadence_platform into the owning layer app (the move tool keeps the app, so the files were `git mv`ed after it).

## DEC-S7a-2: fleet announces an archive; ground network registers the pass-prediction staging
- Context: archiving a spacecraft staged a pass-prediction job from fleet (an upstream -> downstream edge).
- Choice: `Management.Spacecraft.Contracts.ArchiveListener` (`spacecraft_archived/3`), fan-out `Management.Spacecraft.ArchiveListeners`, config `:cadence_management, :spacecraft_archive_listeners` (layer.exs), implemented by `Management.PassPredictionJobs.SpacecraftArchiveListener`. It runs inline at the old call sites, so the job is staged in the same transaction.
- Consequence: a later area that must react to an archive (contacts, commanding) registers here too.

## DEC-S7a-3: PointCatalog port: config key under :cadence_management; Control asks through the port module
- Context: the checker requires a layer's config reader of a Reads module to be backed by a behaviour in the same layer or Platform, and Control could not name a Management behaviour.
- Choice: the key is `config :cadence_management, :derived_point_catalog`; `Management.PointCatalog.point_ids/2` does the lookup and `Control.Monitoring...LimitDefinition` calls it. `Management.Governance.DerivedTelemetryKind` keeps its own private lookup of the same key, because calling the telemetry port would add a fleet -> telemetry edge until the kind moves to telemetry (E3/S7b). `Reads.PointCatalog` declares the behaviour.

## DEC-S2-1: the booking-outcome callback keeps today's semantics, not a new transaction
- Context: ADR-026 decision 4 says outcomes reach plans "in the same transaction". The poll path (`apply_provider_status`) is not wrapped in a DB transaction today: the reservation is written, then the plan side runs in the caller's process, each plan write in its own `Repo.transaction` (joining any outer one).
- Choice: `Contacts.Contracts.BookingOutcomeListener` (`booking_settled/1`, `booking_lost/1`), dispatched by `Contacts.BookingOutcomes` from `config :cadence_control, :booking_outcome_listeners` (root config and Control's test config), implemented by `ContactPlanning.BookingOutcomeListener`. Called synchronously at the old call sites; the first error is returned. Tests prove synchronous-in-caller and joining a rolled-back outer transaction.
- Consequence: no new atomicity guarantee; E-nodes that move Contacts to its own app keep the same call shape.

## DEC-S2-2: unconfirmed-booking resolution is Contact planning's; the ledger stays in Contacts
- Choice: `ContactPlanning.UnconfirmedBookings.resolve/6` (public as `ContactPlanning.resolve_booking/6`); `booking_resolutions` table, `Row` and the conflict half stay in `Contacts.BookingResolutions`, which exposes `record/3`, `for_item/1`, `record_cancel_result/2` and returns `Contracts.BookingResolution`.

## DEC-S2-3: OpportunityCapability is `Control.Contacts.OpportunityCapability`; its secret key is `:cadence_control`
- Consequence: `config :cadence_control, :opportunity_capability_secret` (control `dev.exs`/`test.exs`, web `runtime.exs` for prod). `CADENCE_OPPORTUNITY_CAPABILITY_SECRET` is unchanged. Management's `dev.exs` is gone.

## DEC-S2-4: `release_candidates/3` carries the lifecycle rule
- Choice: Contacts returns booked `defined|active` contacts with an open window; Commanding's `ensure_realized_contact_releasable/1` keeps the same rule for the by-id path (error shape). E7 folds the duplication.

## DEC-S3-7: the semantic-runtime state is the engine's; the seeds and the retire hook are inverted (S3c)
- Context: DEC-ORCH-6 (D2). The partition owner's snapshots, carry and plan cache are partition-state infrastructure.
- Choice: `Data.Semantics.{Store,Snapshot,Terms,Carry,Writer,CachedPlan,HeadRow}` became `Data.SemanticRuntime.*` (area map: mission_runtime, runtime; the two tables' owner column in `schema_map.tsv` follows the module). `Observations` and `Alarms` stay in telemetry. `OutputSink` gained the optional `partition_started/2` (telemetry seeds current values, `CurrentValueSeed` moved to `Data.Telemetry.Runtime`) and `recovered_monitoring_states/4` (the semantics sink answers the monitoring seed; the first sink that implements it answers). The owner option `:current_value_seed` is now `:partition_started` (opts handed to every sink in `ctx.opts`). The retire-dropped-rules logic left `Control.Missions.Reconciler` for `Control.Alarms.GenerationObserver`, run through `Control.Missions.GenerationObservers` from `config :cadence_control, :generation_observers`; `live_groups/3` moved with it. A snapshot's `Terms.load_semantic_modules/0` now filters `Elixir.Cadence.Data.SemanticRuntime.` (no persisted term holds a `Data.Semantics` module name, so no golden changed).
- Consequence: no mission_runtime -> telemetry/semantics edge remains; a runtime composed with no semantics sink seeds no monitoring state.

## DEC-S7b-1: the Telemetry authoring features are `PacketBindings`, `TelemetryDecom` and `PacketBindingInputs`
- Context: `Management.Applications` held the framework and the telemetry decommutation application.
- Options: one feature `Management.PacketBindings` with everything under it; or one feature per top-level entry point.
- Choice: three features, all telemetry/authoring. `Management.PacketBindings` (rows, `PacketBindings.Contracts.{PacketBinding, PacketBindingConfiguration, PacketBindingResource}`),
  `Management.TelemetryDecom` (the application, `APIDSelection`, `TelemetryDecom.Contracts.TelemetryDecomConfig`; callers use it directly, the `Applications.decom_*`
  forwards are deleted) and `Management.PacketBindingInputs` (the telemetry source of a spacecraft draft's application inputs). Outside callers may reach only a top module or `Contracts.*`.
- Consequence: `Applications` is Fleet's framework only (`Registry`, `ApplicationInstallations`, definition contracts, `MissionBindingContribution`, `MissionBindingComposer`).

## DEC-S7b-2: `ApplicationInputs` is Fleet's fold; the packet inputs are Telemetry's registered source
- Context: `ApplicationInputs` hard-coded `"telemetry_decom"` and the packet-binding structs; Fleet's draft/activation code calls it (`bases`, `basis`, `persist`).
- Choice: the module stays `Management.ApplicationInputs` (fleet) and folds `config :cadence_management, :application_input_sources` (behaviour
  `Applications.Contracts.InputSource`: `bases/2`, `persist/5`). `Management.PacketBindingInputs` is the only source. With one source the basis is that source's basis unchanged (stored hashes
  keep their value, `stored_hash_guard_test`); with several the bases are digested together in registration order. The activation participant calls `PacketBindingInputs.resync_packet_inputs` directly.
- Consequence: no Fleet -> Telemetry edge for drafts or generation `bases`.

## DEC-S7b-3: application definitions are registered, not listed by the registry
- Choice: `Registry.all/0` reads `config :cadence_management, :application_definitions` (behaviour `Applications.Contracts.DefinitionSource`, `definition/0`) and appends the CFDP roadmap entry it ships itself.
  `TelemetryDecom` is the one registered source, so the order (decom, cfdp) is unchanged.

## DEC-S7b-4: settings sections are registered per area; the definition carries the console's fields
- Choice: `config :cadence_management, :settings_sections` lists `Applications.Contracts.SettingsSectionSource` modules (`ActivationPolicy.SettingsSections`, `PassReviewSettings.SettingsSections`,
  `ConfigurationSettings.SettingsSections`), in that order. `SettingsSectionDefinition` gained `fields` (console kind-schema fields, built with `field/4`, `enum_field/4`, `ratio_field/3`), `field_flags`
  (per-viewer flags; governance uses `ActivationPolicy.ApprovalAccess.flags/4`) and `listed` (false for `cadence.configuration`, which the Settings list never showed). `Settings` lists listed sections ahead of
  the installed applications' sections, as before; `ConsoleSettings` shows registered sections with fields (listed first, then unlisted) and no longer carries a field table. Provider modules moved to their
  features: `PassReviewSettings.Section`, `ConfigurationSettings.Section`, `ActivationPolicy.ApprovalAccess`. New `Settings.list_sections/2` (read authorization + the list) replaces the console's
  use of `Settings.load(.., "cadence.governance")`, which also read the governance snapshot and history it then discarded.

## DEC-ORCH-10: S7b review
- DEC-S7b-1 to DEC-S7b-4 are accepted.
- The four Fleet → Telemetry edges S7b exposed (they were hidden inside `Management.Applications`)
  are accepted for MS1. The three Reads ones move with their screens in E4 and E10.
  `Control.SpacecraftConfiguration` → `TelemetryDecom` goes to X0: the decom binding-set
  contribution at spacecraft-configuration review becomes a telemetry participant step.

## DEC-S5a-1: the observable-kind registry is `Kind` + `Kinds`, listed in `config :cadence_reads, :operational_observable_kinds` (S5a)
- Context: `operational_observables` named 13 kind modules in the source, `ProductPolicy`, `RevisionPolicy` and `AggregateProducts`, with the observable ids repeated in each.
- Choice: `Sources.OperationalObservables.Kind` is the behaviour (`products/0`, `revision_families/0`: one map per product with observables, sampling, shape, family, resolver, one-or-many frames and the aggregates it joins; one map per revision family with its option key, default callback and aggregate labels). `Kinds` reads the config list (in `apps/cadence_reads/config/layer.exs`, same layer so it is not a higher-layer inversion) and derives the catalog, product selection, aggregate frames and revisions. The three policies and the source are generic; adding a kind is one module and one list entry. Registration order is the order aggregate products emit their frames.
- Consequence: registration order decides only the order aggregate products emit their frames. The catalog lists keep their pre-change order exactly: each product declares `order: %{supported:, contract:, observables:, state:}` (positions in the supported products, its sampling group's backing contracts and the metric aggregate's observables, the backed ids and the latest aggregate's observables, and the state aggregate's observables); `Kinds` sorts by them and holds the three aggregates' `supported` positions. `source_registry_test` and its fixture are unchanged, and `operational_observables_kinds_test` pins the old catalog as ordered lists. `metric_history_contracts` and the revision fingerprints are unchanged too.

## DEC-S5a-2: observable kinds live in five new Reads features, one per owning area (S5a)
- Choice: `Reads.ContactObservables` (contacts: contact phase), `Reads.GroundNetworkObservables` (ground_network: connection, antenna pointing, link RF, transport bitrate and execution state), `Reads.CommandObservables` (commanding: queue depth), `Reads.TelemetryObservables` (telemetry: constellation health, ingress processing latency), `Reads.RuntimeObservables` (mission_runtime: runtime activity). The shared row/frame helpers moved with their kind. `OperationalState.Snapshots` became `Reads.OperationalIntervals.Snapshots` (workspace).
- Consequence: each kind module names `Reads.Dashboards` types (`Frame`, `PlannedSourceRequest`, ...) and `Management.Dashboards.Contracts`, which are Workspace, so five area -> workspace edges appear that the matrix forbids. Removing them needs the dashboard source contract types (frame, request, result, warning) to move to a place every area may name (a Contracts namespace the checker exempts); that is a Workspace-wide change, left for the Workspace extraction. `RuntimeActivity` also reads `Control.Commanding` verifier instances for its outcome column (mission_runtime -> commanding): that attachment belongs to a commanding contribution, left as a follow-up.

## DEC-S6-1: the fleet directory is its own feature, `Management.FleetDirectory`
- Context: DAG S6 asks for the refs and batched functions "on the owning Management features". The area checker works on modules, so a sanction for "the directory functions of `Management.Spacecraft`" would also sanction every other use of that top module (94 files).
- Choice: a feature `Cadence.Management.FleetDirectory` (area map `{:fleet, :authoring}`) holding the batched functions (`spacecraft/3`, `fetch_spacecraft/2,3`, `spacecraft_by_ids/3`, `spacecraft_by_scids/3`, `source_endpoints/2`, `fetch_source_endpoint/2,3`, `source_endpoints_by_ids/3`, `source_endpoints_by_spacecraft/3`, `source_endpoints_by_scids/3`, `spacecraft_ids_of_source_endpoints/3`, `existing_source_endpoint_ids/2`), with `Contracts.SpacecraftRef` and `Contracts.SourceEndpointRef`. It reads the two views through private Ecto schemas (`SpacecraftView`, `SourceEndpointView`). `Spacecraft` and `SourceEndpoints` keep configuration, relay and metadata.
- Consequence: `AreaMap.directory_module?/1` names `Cadence.Management.FleetDirectory` and its `Contracts.*`; `Areas` treats references to them as neither an area edge nor part of a cycle. `AreaMap.directory_views/0` lists the two views (`management.fleet_spacecraft_directory`, `management.fleet_source_endpoint_directory`), the only fleet tables other areas' SQL may read: DB enforces that list and moves the views to the fleet schema. Extraction nodes move `FleetDirectory` with Fleet.

## DEC-S6-2: which callers moved
- A caller moved when it used the spacecraft or endpoint only for identity (id, name, SCID, archived, the endpoint's spacecraft). Fleet's own features (Configuration, ActivationRequests, ActivationExecution, ActivationGenerations, SpacecraftConfiguration, ScidRoutes) stay on `Spacecraft`/`SourceEndpoints`, and so do callers that carry the full struct on (Commanding's `CommandGroups.Validation` hands the endpoint to request building; `Providers.Scheduling` keeps full endpoints for route resolution) or read profile pins (`CatalogAuthority`). Reads screen queries are untouched; extraction nodes switch them.
- `Reads.FleetStatus.Members` stays the registered attention `Directory`: `members/3` needs telemetry facts (plane, freshness, violating points) the identity directory does not hold. Its `names/3` now reads `FleetDirectory`.

## DEC-S6-3: `String.to_existing_atom` on the protocol family was load-order dependent (cadence_data, one line)
- Context: after `Control.Contacts.Runtime` stopped referencing `Management.SourceEndpoints`, `reservation_window_truth_test` failed: the persisted `"tm"` family was not yet an atom in a test VM that had not loaded the module that happened to define it, so `TCPSocket.Configuration.normalize` raised, `listener_binding/5` rescued it to `:none`, and the listener started with no authorization (`wrong_binding`).
- Choice: `TCPSocket.Configuration` lists the families the runtime decodes as literals and looks the string up there first; unknown strings still go to `String.to_existing_atom`. Behaviour for valid and invalid input is unchanged.

## DEC-ORCH-11: S5a and S6 reviews
- S5a: the catalog order is restored exactly, through a per-kind order. The 13 area → Workspace edges
  (kinds naming the dashboard contract types) and `RuntimeActivity` → `Control.Commanding` go to X0.
- S6: DEC-S6-1 (`Management.FleetDirectory` as its own feature) and DEC-S6-3 (the protocol-family
  literals in `TCPSocket.Configuration`, behaviour unchanged) are accepted. The directory views are in
  a migration, not the baselines; DB moves them to the fleet schema.

## DEC-BS-1: keep the checker for direction and sealing; do not adopt Boundary
- Context: ADR-026 section 8 asked whether Boundary should replace the checker's direction and sealing rules. The spike
  (branch `areas/BS-spike`, evidence in `areas/nodes/BS-design.md`) declared 298 feature boundaries on today's tree and
  compared Fleet and Contacts.
- Options: (a) adopt Boundary for direction and sealing in AZ; (b) keep the checker and turn `--areas-strict` on.
- Choice: (b). Boundary reports the identical 82 Fleet and Contacts area edges as the checker, after `aliases: true` and
  declaring Platform-area features in plane apps, and finds no cross-area edge the checker misses. It needs 30,287
  generated dep entries (per-feature boundaries, because an area spans several namespaces), cannot be cyclic between
  features of one area (264 legal cycles), cannot express roles or the plug-in exemption or the Reads schema carve-out,
  turns cross-app sealing silently off when more than one app runs the compiler, and adds 18% CPU on a forced compile
  and 1.2 to 3 s to every compile, no-op included.
- Accepted 12-15. AZ: strict areas, the surface rule applies across areas (another area may reference only a feature's top module and Contracts), and same-area sibling-internal references are an informational count, not blocking.
- Consequence: AZ turns `--areas-strict` on. No Boundary dependency enters `areas/integration`. A later sealing-only
  adoption (one boundary per area app, generated exports, compiler gated to one app) is possible after DB if
  same-feature sealing becomes a need. Finding for X0 or AZ: the checker's surface rule is cross-layer only; 48 Fleet and
  Contacts feature pairs reach another feature's internals inside one layer.

## DEC-S5b-1: the organization audit is a Workspace table, filled incrementally from registered sources, bounded by a TTL (fact-driven refresh deferred)
- Context: the audit merged 15 sources per request (55 queries for two empty missions), each with its own cap (200/500/100/10 rows, a 1,000 alarm cap). The sources have about 60 write sites across five layers; most publish no fact, and tests insert rows directly.
- Choice: `reads.organization_audit_entries` holds every entry of every source, no caps (the caps were removed from the sources' reads: settings history `limit: :all`, alarms `:all`, command audit records uncapped, account/provider/platform/dashboard limits lifted, revisions and data events paged). The sources are modules implementing `Reads.OrganizationAudit.Contracts.Source` (`entries_since/3`), listed in `config :cadence_reads, :organization_audit_sources` (`config/layer.exs`) in merge order. The first read of an organization builds everything; later refreshes (bounded by `:organization_audit_ttl_ms`, 5 s) ask each source for entries since the build watermark less `:organization_audit_overlap_ms` (60 s) and upsert by a stable key (source, mission, event id, nth). Events at one instant keep the merge's order through `mission_pos`, `source_pos`, `seq`.
- What an incremental refresh does not do (a full `Projection.rebuild/1` does): drop an entry whose source row was deleted; re-word an old sentence that bakes in a name; fold later cancels of a command group into the entry for its group and reason. Sources whose area API has no "since" (plans, policy, contacts, models, dashboards, account, provider, platform) are read in full and filtered to `since` by the runner; pushing "since" into those APIs is part of moving each source into its area.
- Consequence: the fact-driven path (each area's writers publish an audit fact, a `FactConsumers` consumer refreshes the organization, the TTL goes) is a follow-up, one writer at a time.

## DEC-S5b-2: what Workspace's timeline and event log still read outside Workspace, and who takes it
- Moved to `FleetDirectory` (done): spacecraft names (`EventLog.Context`) and endpoint to spacecraft (`MissionTimeline`).
- To X0 / E11 (not done): (1) `EventLog.spacecraft_filter` reads `Management.Spacecraft` metadata for `plane` (add `plane` to the directory view, S6's contract); (2) `EventLog.Context` reads `GroundStations.station_ref_index` for `contact_scid_mismatch` titles (carry the station code in the projected entry); (3) `MissionTimeline`, `EventLog.RawKinds`, `EventLog.DensityCounts` and `EventLog.ById` merge `Reads.ConfigRevisionEvents` (Fleet, from `Management.Configuration`) and `Reads.OffPlanBookingEvents` (Contacts) at request time (project both families into `reads.mission_events`, with density, permalinks and `entry_for`); (4) `EventLog.Context` reads `Management.Dashboards.list_summaries` (moves to Workspace with the dashboards). `EventDensity` reads only the `reads` schema.

## DEC-ORCH-12: MS1 result
- `GATE_ALL_TESTS=1 scripts/gate all` passed (31 steps). The full suites passed after BF-1:
  - control 1091, data 785, management 595, platform 339, Reads 1983, simulator 217, web 905,
    root 142;
  - packages: boundary 6, capabilities 7, catalog 89, semantics 25, ccsds 295, sgp4 20, xtce 11.
- Area findings at MS1: 112 cross-area edges, 1 role edge, 1 cycle, 0 unmapped. X0 assigns the
  remaining edges to E nodes.

## DEC-ORCH-13: X0 review
- D-1 to D-10 are approved as written: names, the two direction amendments with E9/E10 swapped, the
  26 re-homes, the per-feature plug-in namespace, a full test database until DB, Fleet owning the
  mission process tree, the `cadence_contributions` package, C1 in place, the strict ratchet with the
  `:wiring` pseudo-area, and the pre-nodes and order.
- BUG-X0-1 was fixed by the orchestrator as BF-2. X1 adds a prod-like root-config test.
- The DAG's web node is renamed WB (W1 is now X0's Control wiring node).

## DEC-X0-1: area namespaces, apps and config keys (approved)
- `Cadence.<Area>` with `MissionRuntime`, `Models`, `Fleet`, `DataConnections`, `GroundNetwork`, `Contacts`, `ContactPlanning`, `Commanding`, `Telemetry`, `Attention`, `Workspace`; app `cadence_<area atom>` (so `cadence_mission_runtime`, not the ADR's `cadence_runtime`); config `:cadence_<area atom>`; test database `cadence_test_<app>_<partition>`. A feature keeps its name unless it collides inside its area or repeats its area (X0 design 2.2, all 351 names in `areas/nodes/X0-targets.tsv`, now the `target` of each map entry).
- Consequence: `Layer` classifies the eleven area namespaces as layer `:area`; library modules under the same names (`Cadence.Telemetry.PacketDefinition` and `FieldDefinition` in `packages/cadence_catalog`) are not in the app graph the checker reads, and E9 must not give a feature either name.

## DEC-X0-2: two matrix amendments and the E9/E10 swap (approved)
- `commanding` may depend on `telemetry` (verifier evaluation, 7 file edges) and `contacts` on `data_connections` (settlement's source watermark, 1 file edge). Acyclic. Telemetry is E9, Commanding E10. ADR-026 section 2 patched.

## DEC-X0-3: 26 re-homes (approved)
- Control.Missions, RuntimeFactConsumer, Replay, PlatformBindings; Reads.WatermarkEvents, MissionRuntimeAttention, MissionRuntimeStatus; Control.ModelPromotion and the model-approval and apply-refusal screens to Fleet; the fleet and pass screens that compose several areas to Workspace; SpacecraftLive to Telemetry; PassUplink to Commanding (X0 design 2.4). ADR-026 section 1 patched: promotion's apply side is Fleet's. Applied to the map by X0i.

## DEC-X0-4: runtime plug-ins stay `Cadence.<Area>.<Feature>.Runtime.*` (approved)
- Not `Cadence.<Area>.Runtime.*`: the checker's exemption (`["Cadence", area, feature, "Runtime" | _]`) is unchanged and AZ's update of DEC-ORCH-3 is a no-op.

## DEC-X0-5: every app's test database is the full one until DB (approved)
- Baselines of the four plane apps move into `cadence_platform/priv/repo/` (X1); `cadence_test_<app>_<p>` holds every schema; the SQL rules replace the per-app isolation; DB regenerates per-area baselines and restores the stacks. The schema-prefix rule already reads the expected schema of a module from `scripts/db/schema_map.tsv` (owner module to schema), so a moved feature keeps its layer schema until DB.

## DEC-X0-6: Fleet owns the per-mission process tree (approved)
- `Fleet.MissionControl` supervises a mission's reconcilers and the registered `MissionProcess` plug-ins (Ground network's delivery listeners, Contacts' scheduler: `config :cadence_fleet, :mission_processes`). `Missions.Recovery` is started by the root after every area app. Drain stops the area supervisors in reverse start order, then the runtime.

## DEC-X0-7: contribution contracts are a library package (approved)
- `packages/cadence_contributions`, namespace `Cadence.Contribution.*` (classified `:library` by `Layer`), holds the dashboard kind contract and value types, the event and audit producer contracts and the settings section contracts (D1). The interval core of `OperationalIntervals` goes to Platform.

## DEC-X0-8: `Control.Contacts` is split in place first (approved)
- C1 splits it into `Control.Bookings`, `Schedule`, `Execution`, `Settlement` (plus `UplinkQualification`, `UplinkReadiness`, `PassResultsCloseOut` as their own features) before E7, and adds `Contacts.Contracts.PassContribution`. The map marks it `:split` until then.

## DEC-X0-9: the strict ratchet and the `:wiring` pseudo-area (approved)
- `apps/cadence_platform/priv/architecture/area_policy.exs` (`%{strict_areas: []}`): cross-area, role and cycle findings whose source area is listed fail the check; each E node adds its area. The four Control wiring features are mapped `{:wiring, role, :dissolve}`: they may reference and be referenced by every area, are in no cycle and are counted on `Architecture area targets:` until W1.
- Map entries are `{area, role}` or `{area, role, target}` (`:split`, `:dissolve` or the final `"<Namespace>.<Feature>"`); a key in an area namespace must be mapped to that area, targets are unique, and the move tool rekeys moved features (X1).

## DEC-X0-10: new nodes and order (approved)
- Pre-extraction nodes `X0i`, `X1`, `W1`, `D1`, `T1`, `F1a`, `G1a`, `G1b`, `F1b`, `C1` in three waves before E1; E4, E6, E11 in two halves; E9 Telemetry before E10 Commanding. The web node is renamed WB (the orchestrator edits `DAG.md`).

## DEC-X1-1: the test homes come from `.workspace.exs`
- Context: `check_test_homes.exs` had a fixed order `platform < management, data < control < reads < root`; X0 section 5.7 asks for a partial order over area apps.
- Options: a second copy of the matrix in the script; read `AreaMap.allowed/1`; read the Mix boundary checks of `.workspace.exs`.
- Choice: the script evaluates `.workspace.exs` and takes each home's direct dependencies from its `EnforceBoundaries` check (areas: the allowed `{:area, _}` tags and Platform; plane apps: the planes below, Platform and every area; root: everything). The home of a file is the join of what it references: among the apps whose reachable set holds all of them, the smallest set, areas before planes before root (so two incomparable areas give `workspace`). A file is `too_high` when its home may use the needed home, otherwise `too_low`. A module of an area namespace counts as that area only when it is not a library's (`Cadence.Telemetry.PacketDefinition` is the catalog package's).
- Consequence: an E node adds its area's tag in `.workspace.exs` and a line in the root `@area_apps`; the home check follows. The one area matrix that tooling reads is `.workspace.exs` (Mix's direction), which carries the design 2.3 table including `attention` and `mission_runtime` for every area that lists them.

## DEC-X1-2: test databases are `cadence_test_<app>_<p>` with every schema; migrations are read from Platform
- Context: X0 5.8 option B, DEC-X0-5.
- Choice: the four plane baseline directories moved with `git mv` to `apps/cadence_platform/priv/repo/<layer>/` (versions and files unchanged); `Repo.migration_paths/0` reads only Platform's priv, lowest layer first; `config/test_partition.exs` names the database after the app without `cadence_` (`full` for the root, web, simulator), so the plane apps keep their names and an extracted area gets its own with no edit. `scripts/db/generate_baselines.sh` and `verify_baselines.sh` write and read the new directory. Existing local test databases of the plane apps are migrated up on the next run (the other layers' schemas are added to them).
- Consequence: new migrations go in `apps/cadence_platform/priv/repo/<layer>/migrations/` until the DB node (AGENT_GUIDE rule 8 says so). The CI version check's glob `apps/*/priv/repo/*/migrations` already covers it.

## DEC-X1-3: `CompiledGraph.projects/1` is derived
- Choice: the projects of the production graph are the apps under `apps/` with a `mix.exs` (except the simulator), read from `app:` and the sibling path dependencies, in dependency order. `projects/0` and `project_roots/0` became `projects/1` and `project_roots/1` (take the repository root). `ConfigInversion` also recognises `config :cadence_<area>` for every area of the map.
- Consequence: an E node does not edit `CompiledGraph`.

## DEC-X1-4: the move tool rekeys the area map by feature, and re-sorts the entries
- Choice: after a non-dry run, an entry whose feature (`Layer.Feature`) moved whole to one new feature takes the new key and loses its string target; `:split` entries are an error; a feature moved in part or into several features is a note. The entry block is re-sorted by key (two pre-existing out-of-order keys moved: `Management.FleetDirectory` and `Reads.TelemetryLatest`).

## DEC-ORCH-14: D1 design review
- Approved: the package `Cadence.Contribution.*` with `ObservableKind` and `Settings.Section*`; a
  required `logical_sources` argument on `Frame` and `PlannedSourceRequest`; no mission-event Producer
  behaviour yet; the `runtime_activity_outcomes` registration in Reads' `layer.exs` until E1 and E10;
  `RuntimeCacheKey` stays in Workspace; the move tool resolves `@ <package>`.

## DEC-T1-1: the receipts read becomes `Reads.TelemetryReceipts`; the open-refusal read moves to `RelayRefusalAttention`
- Context: the design says `ProtocolAnomalies` "drops its `FleetStatus` read", but `OpenRefusals` judges "heard" by `FleetStatus.last_received_with_status`, and `ProtocolAnomalies` (mission_runtime) may depend on nothing in telemetry or workspace.
- Options: pass the receipts in from callers (`RelayRefusalAttention`, a telemetry feature, would then reach `FleetStatus` in workspace: the edge moves, not goes); keep `OpenRefusals` and read telemetry (a new mission_runtime -> telemetry edge).
- Choice: `last_received_by_spacecraft/2`, `last_received_with_status/2`, the live-inputs read (`live/2`) and the durable receipts cache moved out of `FleetStatus` into a new telemetry feature `Cadence.Reads.TelemetryReceipts` (`FleetStatus`, `SpacecraftDetail`, `SpacecraftDirectory`, `Administration.ConsoleRuntime` call it). `ProtocolAnomalies.OpenRefusals` moved to `Cadence.Reads.RelayRefusalAttention.OpenRefusals` (its only readers are that attention source and the console controller). The durable cache key is now `{TelemetryReceipts, :durable, org, mission}`. `ProtocolAnomalies.Names` (fleet directory, ids of the shown rows only) replaces `EntityNames` for it; `EntityNames` stays for `RawObservations`.
- Consequence: `Reads.ProtocolAnomalies` references only Platform and Management. `Reads.TelemetryReceipts` is mapped `{:telemetry, :read}`.

## DEC-T1-2: `AlarmEpisodes.QueueSource` reads the in-fleet ids from `FleetDirectory`
- Context: the `AlarmEpisodes -> FleetStatus` edge was `QueueSource` calling `FleetStatus.Members.fleet` (a full `FleetStatus.load`, memoized per attention load) only to know which craft are active.
- Choice: `FleetDirectory.spacecraft/2` (active craft of the mission, one statement). Same id set as `Spacecraft.list_spacecraft` (active); when no other source loaded the fleet this load it is cheaper, when one did it is one extra small statement.
- Consequence: none downstream.

## DEC-W1-1: `:mission_processes` is set in Control's `layer.exs`, not the root block, until the areas are apps
- Context: X0 section 6 puts `config :cadence_fleet, :mission_processes` in the root block. Fleet is not an app yet, and every project that starts missions (reads, data, web tests) reaches Control through `cadence_control/config/layer.exs`, not through the root's `config.exs`; `generation_observers` is set there for the same reason.
- Choice: `config :cadence_control, :mission_processes, [DeliveryListeners.MissionProcess, Contacts.MissionProcess]` in `apps/cadence_control/config/layer.exs`; `Cadence.Control.Missions.MissionProcesses` reads it. Both implementations are Control modules, so the `:config_inversion` count stays 0.
- Consequence: E-node for Fleet renames the key to `:cadence_fleet` and moves the line to the root block, with the implementations then in other apps. `MissionProcess` lives at `Cadence.Control.Missions.Contracts.MissionProcess` (target `Fleet.MissionControl.Contracts.MissionProcess`).

## DEC-W1-2: area supervisors are unnamed; the Control root keeps its name and Fleet's namespace holds it
- Context: the design gives Fleet a namespace of "registry, mission supervisor, recovery name" and names no supervisor. Two roots must coexist in one node (`root_lifecycle_test`), so a fixed name per area supervisor would collide.
- Choice: `FleetSupervisor`, `ContactsSupervisor`, `GroundNetworkSupervisor`, `DataConnectionsSupervisor` and `CommandingSupervisor` are started unnamed; their child id under `Cadence.Control.Supervisor` is the module. `Cadence.Control.Supervisor` keeps its name `Cadence.Control.Supervisor`, taken from `FleetSupervisor.ProcessNamespace.root_supervisor` (the field is kept, documented as the root that starts the area supervisors). `RootComposition.drain_order/1` returns `{root_name, child_id}` pairs.
- Consequence: every process that had a name keeps it; no new names. When an area app owns its root (E node), the area adds a `Supervisor.name/0` and `drain_order/1` lists that.

## DEC-W1-3: `Control.Application` and `Control.Supervisor` stay `:wiring` until E12; `Composition` and `ProcessNamespace` are gone
- Choice: the two modules that remain are roots that name every area's supervisor, so they keep the `{:wiring, :orchestration, :dissolve}` entries (the pseudo-area exists until AZ removes it). The old `Control.Composition` and `Control.ProcessNamespace` are replaced by the per-area ones. New map entries: `Control.FleetSupervisor`, `ContactsSupervisor`, `GroundNetworkSupervisor`, `DataConnectionsSupervisor`, `CommandingSupervisor`, each `{<area>, :orchestration, "<Area>.Supervisor"}`. The per-area `Composition` and `ProcessNamespace` modules are submodules of those features and take `<Area>.Composition` / `<Area>.ProcessNamespace` in their E node's manifest.
- Consequence: area findings 52 -> 50; wiring features pending 4 -> 2.

## DEC-W1-4: mission recovery starts last under the Control root and drains first
- Choice: `Missions.Recovery` is the last child of `Cadence.Control.Supervisor` (its child spec comes from `FleetSupervisor.recovery_children/2`), so it starts after every area's processes (design section 4, D-6) and `drain_order/1` stops it first, then Commanding, Contacts, Ground network, Data connections, Fleet. When the root moves to `Cadence.Application` (E12), recovery moves with it.
- Consequence: start order is Fleet (registry, mission supervisor), Data connections, Ground network, Contacts (settlers first), Commanding (consumers, dispatcher, verifier), recovery. Today's order differed in the places the design lists; the relative order inside each area is unchanged.

## DEC-W1-5: composition option keys stay flat and area-prefixed where they would collide
- Choice: `RootComposition.new!/1` still takes one flat keyword list. Option names are unchanged except the two namespaces that shared a prefix: `:control_process_namespace` is now `:fleet_process_namespace` (Fleet), Contacts reads `:contacts_process_namespace`, Commanding keeps `:command_process_namespace`. The Commanding composition fields keep their names (`control_contact_fact_consumer_opts`, ...). The two fact consumers' names moved from the Control namespace into `Commanding.ProcessNamespace` (`contact_fact_consumer`, `runtime_fact_consumer`), the pass-results close-out name into `ContactsSupervisor.ProcessNamespace`.
- Consequence: `RootComposition` fields: `platform`, `mission_runtime` (was `data`), `fleet`, `data_connections`, `ground_network`, `contacts`, `commanding`, `workspace` (was `reads`).

## DEC-D1-1: namespaces inside the contributions package, and two renames
- Context: design section 11.1. The package holds the contracts areas contribute (dashboards, mission events, audit, settings).
- Choice: `Cadence.Contribution.Dashboards.*`, `MissionEvents.Entry`, `Audit.{Source,Event}`, `Settings.*`, top-level `RuntimeActivityOutcomes` and `Maps`. `Kind` became `ObservableKind`; `SettingsSection*` became `Settings.Section*`; `SettingsProvider` became `Settings.Provider`.
- Consequence: downstream nodes alias these names; X0's older short names are gone.

## DEC-D1-2: `Frame.new/2` and `PlannedSourceRequest.new/2` take the logical sources explicitly
- Context: the opts form resolved the freshness policy inside Reads; the package cannot see Reads.
- Choice: the list of logical sources is a required argument; about 22 call sites and 12 tests changed shape. `FreshnessPolicy` lives in the package. No Workspace wrapper (it would be a facade).
- Consequence: any node adding a frame or request passes the sources.

## DEC-D1-3: kinds fingerprint through `Cadence.Boundary.Fingerprint`; `RuntimeCacheKey` stays in Workspace
- Choice: the observable kinds call the Boundary package for the fingerprint; the cache key module is not moved.

## DEC-D1-4: `RuntimeActivityOutcomes` registers under `:cadence_reads` now
- Choice: the registration sits in the reads layer config next to the kinds. E1/E10 renames the key to `:cadence_mission_runtime` and moves it to the root block.
- Consequence: removes `RuntimeObservables -> Control.Commanding`.

## DEC-D1-5: `maybe_put/3` is copied into `Contribution.Maps`
- Choice: a package cannot depend on `Platform.Params`; the three-line helper is copied. Unify if `Params` ever moves to a package.

## DEC-D1-6: the interval core is not under `Platform.OperationalEvents.Intervals.*`
- Context: the first implementation put the five moved modules there. The architecture check reported 18 `surface` errors (Platform features are sealed: only the feature's top module or `Contracts.*` is public).
- Options: delegate through `Platform.OperationalEvents` (a facade, forbidden); make the query modules Contracts (they query, Contracts must be pure).
- Choice: the pure `EffectiveInterval` and `Filters` became `Platform.OperationalEvents.Contracts.EffectiveInterval` and `Contracts.IntervalFilters`. The four query modules became Platform top modules: `Platform.ObservableIntervals`, `Platform.TransportIntervals`, `Platform.ObservableMetricSamples`, `Platform.IntervalSnapshots`, each with an area-map entry (`{:platform, :platform}`). `areas/scripts/D1/moves.txt` states the final names.
- Consequence: E11 (Workspace) keeps `Reads.OperationalIntervals` with four modules; the flight-named functions in `ObservableIntervals` remain a Platform charter follow-up.

## DEC-ORCH-15: D1 review
- DEC-D1-6 is accepted: the moved interval modules are four sealed Platform top modules
  (`ObservableIntervals`, `TransportIntervals`, `ObservableMetricSamples`, `IntervalSnapshots`) plus
  two Contracts. E11 revisits the flight-named functions in `ObservableIntervals`.

## DEC-G1a-1: both telemetry probes move to `Control.TelemetryProbes`, and the QuestDB schema is a registered contract
- Context: the design moves `Probes.Telemetry` only. `Probes.QuestDB` (reached by it) also reads `Data.Telemetry`, and `ManagedQuestDBProvisioning` applies the telemetry store's QuestDB migrations; both were the "2 files" of the `Control.DataSources -> Data.Telemetry` edge.
- Choice: `Probes.*` (both modules) moves to the feature `Control.TelemetryProbes` (area map `Telemetry.Probes`; E9 manifest gets the rule). The probe stays registered through the existing `probe_module` of the `telemetry` source adapter (`AdapterRegistry` already is the `Probe` seam; no new behaviour). Provisioning asks a registered `Control.DataSources.Contracts.QuestDBSchema` (`config :cadence_control, :questdb_schema`, implemented by `Control.TelemetryProbes.QuestDBSchema`) for `migrations_path/0` and `apply_migrations/1`.
- Consequence: E5 moves the contract with `DataSources`; E9 moves `TelemetryProbes` (schema module included). The `:questdb_schema` and `:switch_guard` keys are registered in Control's `layer.exs` (as `:mission_processes` is) until Workspace and Telemetry are apps, then move to the root block.

## DEC-G1a-2: `SwitchGuard` carries the five calls the write makes on `PlatformBindings`
- Choice: `Control.DataSourceWrites.Contracts.SwitchGuard` has `shared?/1`, `check_switch/2`, `source_ref/1`, `payload/4`, `audit/5`, the exact functions and arities `DataSourceWrites` called; `PlatformBindings` implements them with unchanged bodies (`config :cadence_control, :switch_guard`). The write names no implementation.
- Consequence: E5 renames the contract to `DataConnections.DataSourceWrites.Contracts.SwitchGuard`; E11 (Workspace) keeps the implementation.

## DEC-G1a-3: the watermark retention horizon is `Retention.operational_event_days(settings, :watermark)`
- Choice: `Data.SourceWatermarks.Retention` computes the cutoff from the rule's `settings`, which the Data tree already fills with `observation_days` (`Data.Retention.platform_settings/0`) for every rule. `Data.Retention.watermark_event_days/1` had no other caller and is deleted. The result is the same in a running node; a direct `sweep_chunk/3` call with settings that lack `:observation_days` falls back to Platform's default of 30 days instead of Data's configured value.

## DEC-G1b-1: Ground network's three Contacts ports are single-module registrations, not lists
- Context: grant revocation answers a count (`{:ok, n}`), archive `prepare/3` answers the ids and contacts to settle, and the provider event answers the inbox outcome. A list of listeners (the booking-outcome shape) would need a merge rule for each answer.
- Choice: one module per port, `config :cadence_control, :grant_revocation_listener | :reservation_listener | :archive_listener`, read with `Application.fetch_env!` at the call site, so an unregistered port fails loudly instead of silently doing nothing. Registered in the root config and Control's `test.exs`; pinned by the root composition and config-environments tests.
- Consequence: E6 moves the three behaviours with Ground network; Contacts keeps the implementations (`ProviderGrants`, `ProviderEvents`, `ProviderArchiveReservations`). C1 keeps the config keys when it re-homes them under Bookings.

## DEC-ORCH-16: G1a, G1b and F1a reviews
- G1a: DEC-G1a-1 (the extra `QuestDBSchema` contract that took the last `DataSources` → telemetry
  edge to 0) is accepted. So is DEC-G1a-3: a direct `sweep_chunk/3` call without `:observation_days`
  defaults to 30 days; running nodes always pass it. The job-handler capture moves at E5.
- G1b: DEC-G1b-1 is accepted: one registered module per port, read with `fetch_env!`, registered in
  the root block and in the prod-like root config test. E6 and C1 keep the keys.
- F1a design: approved with `PacketDefinitions.DefinitionRow`/`FieldRow` and short decision names.

## DEC-F1a-1: ModelRevisionDecisions reaches MissionModels rows through locked-revision operations
- Context: the design moved `MissionModels.RevisionDecisions` to Fleet whole, but it read and wrote `RevisionRow`, `RuntimePlanRow` and `DecisionRow` (schemas private to their feature); the checker reported 3 schema-internal edges.
- Options: leave the module in Models (keeps the 2 Fleet edges); move the row operations to Fleet (would take `RevisionRow` out of Models); give `MissionModels` a small public surface.
- Choice: `MissionModels` gains `with_locked_revision/4` (transaction, FOR UPDATE, hands a `Contracts.LockedRevision` with an opaque row), `transition_revision/4`, `runtime_plans_ready?/3`, `withdrawn_revision_ids/3` (an `Ecto.Query` used in a subquery, so `withdrawals/3` stays one statement) and keeps `list_model_decisions/2` (a read of revision rows only, body moved back from the decisions module). `DecisionRow` (table `mission_model_decisions`, only written and read by the decisions module) moved to `ModelRevisionDecisions.DecisionRow`.
- Consequence: E3 (Models) keeps these operations in `Models.MissionModels`; E4a moves `ModelRevisionDecisions` with its `DecisionRow`. `Reads.OrganizationAudit.ModelEvents` still calls `MissionModels.list_model_decisions/2` (Workspace -> Models).

## DEC-F1a-2: packet-definition rows are private to `Management.PacketDefinitions`
- Choice: `Governance` persists and loads packet definitions through `PacketDefinitions.persist/2`, `persist_all/2`, `fetch/1`, `fetch_all/1`; `Governance.resolve_packet_definition_versions/4` is deleted for `PacketDefinitions.resolve_versions/4`. Row modules renamed `DefinitionRow`, `FieldRow`.

## DEC-ORCH-17: C1 design review
- Approved: `Cadence.Contribution.PassContribution` in the package; Schedule as the contact ledger,
  ordered Schedule < Bookings < Settlement < Execution; the `:contact_reconciler` port and
  `Execution.LostBookingContacts` as the first booking-outcome listener (root block plus the
  prod-like test); Planning's calls through new top functions.
- Split: C1 (C1a: Control) then C1b (pass contributions in Reads and web).

## DEC-ORCH-18: F1b design review
- Approved: `ConfigKind.schema/2` and `label/2`; the `{:revision, [id]}` subject for `uses/4`;
  `packets/4` moved to `Reads.TelemetryDecom.Packets`; `ApplicationDefinition.requests_activation`;
  the registered `:application_status_providers`.

## DEC-F1b-1: `ConfigKind.schema/2` carries the tenant
- Context: the brief said `schema/0`; three kinds build their form from the mission (providers, catalog revisions, profiles, stations, transports).
- Choice: optional `schema(organization_id, mission_id) :: {:ok, [field]}` on `Cadence.Platform.ConfigKind`; the field builder is `Platform.ConfigFields.schema_field/4`. `Reads.ConfigKindSchema.fields/3` finds the registered kind and asks it; a kind without a form is `{:error, :unknown_kind}` as before.
- Consequence: Reads names no ground-network or fleet kind schema; each kind's form lives with the kind.

## DEC-F1b-2: `ConfigKind.label/2` is the kind's own wording of a change
- Context: path labels already come from `schema/2` plus Fleet's fallback; the only other-area wording in `ConfigLabels` was the transport listener choice.
- Choice: optional `label(item, fields) :: fields`; `Comms.ConfigKinds.TransportSchema.label/2` holds `listener_labels`. `ConfigLabels` resolves each kind module once per call.
- Consequence: `ConfigLabels` no longer names `Management.Comms`.

## DEC-F1b-3: `ApplicationDefinition.requests_activation`
- Choice: a boolean (default false; telemetry decom true) replaces `AppStatus`'s test of the application key; the mission binding set id is `Management.Applications.mission_binding_set_id/1` (Fleet's), and `TelemetryDecom.binding_set_id/1` is deleted.

## DEC-F1b-4: telemetry reads leave Fleet's Reads features
- Choice: `Reads.TelemetryDecom.{Configs,Status,Packets}` (telemetry). `Reads.Applications` reads its status providers from `config :cadence_reads, :application_status_providers` (registered in Reads' `layer.exs`, pinned by `root_config_environments_test`). `packets/4` moved with its web caller instead of being registered (one caller).

## DEC-F1b-5: Commanding answers "groups waiting on this revision"
- Choice: `uses/4` subject `{:revision, [id]}` -> `%{id => %{waiting_groups: %{groups, total}}}` from `Control.Commanding.GoUnreleased` (moved from Reads, reads Commanding's tables); `MissionModelApprovals` asks the registry; `Reads.CommandGroups.go_unreleased/4` is deleted. `Review` asks the participants' optional `review_contribution/3`; telemetry's participant lists `DerivedTelemetryKind` first, so the kind order is unchanged (`participants_order_test` changes only the module name).

## DEC-C1-1: the four Contacts features are ordered Schedule < Bookings < Settlement < Execution, and Schedule is the contact ledger
- Context: `ContactStore` writes realized and scheduled rows in one `Multi`, `ContactLifecycle` settles what it ends, and `Settlement` and `Execution` both call `Runtime`.
- Choice: Schedule holds all of `ContactStore`, the scheduled/realized/action/start-failure contracts, `Facts`, `OperationalEvents`, `KnownAtom`, `Validation`, `Runtime`, `OpenContacts`, the scheduler and its mission process. `ListenerRefusals` is Settlement's; `ProviderArchiveReservations`, `ConfigUses` and `ActivationParticipant` are Execution's; `ScheduleCancellations` is Bookings'. Calls go downward only; sub-features name each other's modules and contracts but never each other's row schemas (the checker's `schema_internal` rule is blocking inside a layer), so the row queries became functions of the owner.
- Consequence: X0 section 6's `Contacts.Schedule.ActivationParticipant` is `Contacts.Execution.ActivationParticipant` at E7. The abandoned-provider reads (`abandoned_provider_groups/3`, `abandoned_provider_count/3`, `expired_provider_abandonments/4`) are `Bookings` functions, backed by `Bookings.ProviderArchives`; the archive listener (`:archive_listener`) stays `Execution.ProviderArchiveReservations`. `Schedule.ContactChanges` holds the scheduled-contact rows a provider change or a late uplink moves, `ContactStore` the settlement sweep queries.

## DEC-C1-2: a lost booking cancels its contact through a second `BookingOutcomeListener`
- Context: `ProviderReservations` called `Execution.cancel_scheduled_contact` (upward) before `BookingOutcomes.lost`.
- Choice: `Execution.LostBookingContacts` (`booking_lost/1` is the old private cancel; `booking_settled/1` is `:ok`) is registered first in `:booking_outcome_listeners` (root block, Control `test.exs`, pinned in the root composition and prod-like config tests). `BookingOutcomes` already runs listeners in order and stops at the first error, so the order of effects is unchanged. `ProviderReservation.provider_reason/1` moved into the contract.
- Consequence: a deployment that drops the Execution listener leaves lost bookings' contacts open; the pin asserts the exact list.

## DEC-C1-3: the scheduler reconciles through a registered port
- Choice: `Schedule.Contracts.Reconciler` (`reconcile/1`, `reconcile/2`), implemented by `Cadence.Control.Execution`, one module in `config :cadence_control, :contact_reconciler`, read with `fetch_env!` at the call (DEC-G1b-1 style). Root block, Control `test.exs`, pinned. `Runtime.start_realized_contact/2` takes the lazy booked-station lookup (`Bookings.booked_ground_station_ref/1`) from `ContactLifecycle`; the dead `Runtime.second_connections_refused/3` is gone.

## DEC-C1-4: `PassContribution` lives in `packages/cadence_contributions`
- Choice: `Cadence.Contribution.PassContribution` (`decorate/3`, optional `attention_fields/1`), registry `Reads.PassContributions` (C1b), key `config :cadence_reads, :pass_contributions`. Commanding and Contact planning name no Contacts module.

## DEC-C1-5: `Reads.Contacts.UplinkPasses` and `GroupPasses` move to Commanding (C1b)
- They read `CommandGroups.Waiting` and `UplinkReadiness`; their callers are Commanding and Workspace. `HandStartedPasses` keeps a private copy of `spacecraft_by_endpoint`.

## DEC-ORCH-19: C1a review
- C1a's correction is accepted: sibling features may not read each other's row schemas (the checker
  blocks it), so the nine queries moved to their owners, one statement each. The abandoned-provider
  functions are `Bookings`'.
- BF-3 fixed six credo alias findings in two of C1a's tests. The agent guide now says how to read
  credo's output.

## DEC-C1b-1: pass contributions are registered in the root block and Reads' test config
- Choice: `config :cadence_reads, :pass_contributions` is `[PassUplink.Contribution, PassBooking]` in `apps/cadence/config/config.exs` and `apps/cadence_reads/config/test.exs`, pinned in `root_config_environments_test` and `root_composition_test`. `PassContactFields.detail` loses its `now` argument (only the queued block used it): `detail/3`. The detail call passes no `attention` in its request (no detail contribution reads it).

## DEC-ORCH-20: checkpoint before E1
- After every pre-node, all full suites pass at 13b4627e6:
  - control 1101, data 785, management 586, platform 364, Reads 1966, simulator 217, web 905,
    root 150;
  - all packages.
- Area findings: 4 cross-area edges (the attention edges, E2's), 1 role edge, 1 cycle.

## DEC-E1-1: runtime plug-ins capture their own configuration; the retention follows the plug-in that has an observation store
- Context: `Data.Composition.from_application/1` read Telemetry's three store keys (`telemetry_current_value_store`, `telemetry_storage`, `telemetry_history_store`) and `Data.Retention.observation_days/0` read `telemetry_observation_retention`. In `cadence_mission_runtime` that would be a read of a downstream area's keys.
- Choice: two optional callbacks on `Engine.Contracts.Plugin`: `application_options/0` (keyword merged into `Composition.from_application/1` before the explicit options; `Plugins.application_options/0`) and `observation_days/0` (first non-nil answer, default 30; `Plugins.observation_days/0`, read by `MissionRuntime.Retention`). The telemetry plug-in implements both with the same values as before.
- Consequence: no mission runtime module reads a `:cadence_data` key. E9 moves the keys with the plug-in. `retention_test` builds a plug-in that answers `observation_days/0`.

## DEC-E1-2: the mission runtime reads spacecraft and endpoint names from the fleet directory's views, not from the Fleet module
- Context: `ProtocolAnomalies.Names` (T1) called `Management.FleetDirectory`; Fleet may depend on `mission_runtime` (matrix), so `mission_runtime` cannot depend on the Fleet app at E4. ADR-026 section 4 gives the directory as views so another area's query can read identity in its own statement.
- Choice: `Names` runs two schemaless view queries (`management.fleet_spacecraft_directory`, `fleet_source_endpoint_directory`, `prefix: "management"`), the same statements and columns the directory module read, batches of 500.
- Consequence: the SQL checker lets any feature read the directory views (`AreaMap.directory_feature?/1`), writes still fail.

## DEC-E1-3: the checker's surface and SQL rules know roles; runtime plug-ins and runtime-role features may use the mission runtime's internals
- Context: the surface rule was keyed on layer, so `Data.Telemetry`, `Data.Commanding` and their `Runtime.*` plug-ins (other layer than the `:area` app) became "sealed" violations (17), and `ProtocolAnomalies` (a `read` feature of the area) reading `protocol_anomalies` was a SQL-table violation.
- Choice: `surface_candidate?/2` exempts a source that is a runtime plug-in (`Cadence.<Area>.<Feature>.Runtime.*`, now `Layer.plug_in?/1`, also used by the area rule) or a runtime-role feature when the sink is a `Cadence.MissionRuntime.*` module (the same reason as `runtime_reach`: the runtime role builds on the substrate). `SqlTables.foreign?/3` treats any `read`-role feature like Reads (reads any table, writes only a read feature's) and lets everyone read the directory views.
- Consequence: this is the checker form of X0 11.2 for `mission_runtime`; AZ may tighten the surface exemption to the plug-in pattern alone once `Data.Commanding`'s gateway calls (`admit`, `transmit`, `TransportRecords`) sit in `Commanding.Uplink.Runtime.*` (E10).

## DEC-E1-4: registrations, test config and the shared plug-in list
- `:cadence_mission_runtime, :runtime_plugins` (`Capabilities.BuiltIns` by default in the area's `layer.exs`), `:uplink_session_policy`, `:runtime_activity_outcomes` and `:cadence_control, :generation_observers` are set in the root's composition block and pinned by `root_config_environments_test` (they are set outside test config, BUG-X0-1). Apps that run a real runtime in their tests (`cadence_data`, `cadence_control`, `cadence_reads`) name the same plug-in list in their `config/test.exs` (the doubles pattern); `cadence_control` also names the generation observer, `cadence_reads` the outcomes module.
- `Cadence.Contribution.RuntimeActivityOutcomes` moved from the contribution package to `Cadence.MissionRuntime.RuntimeObservables.Contracts.RuntimeActivityOutcomes` (the checker reads documented ports from the app graph, which has no library modules); `config :cadence_reads, :runtime_activity_outcomes` became `:cadence_mission_runtime` (DEC-D1-4 anticipated the key rename).
- `:cadence_reads, :relay_refusal_open_window_s` stays: its reader, `OpenRefusals`, is a Telemetry feature since T1 (the design table predates that).

## DEC-E1-5: `cadence_data` has no application callback
- Its remaining processes are the plug-ins' children under `MissionRuntime.Supervisor`; `Data.Application` moved with the Data wiring (design 5.3). Its mix.exs keeps `ssl` and `crypto`, and `:os_mon` moved to the new app.

## DEC-E1-6: tests that need Data (telemetry, commanding) stay in `cadence_data` under `test/cadence/data/mission_runtime/`
- `check_test_homes` found 22 moved files (and 5 support modules) that need Data: engine tests on the sinks, the COP-1 gateway, the persistence policy, the file archives with telemetry fixtures, and the support (`RuntimeCase`, `RuntimeTestSupport`, `ConfigCase`, `ProcessDataCase`, `ReplayDiff`). They keep their `MissionRuntime` module names and sit in `apps/cadence_data/test/cadence/data/mission_runtime/<path>` so E9 and E10 can move them. Three files pinned with `planes:home` (a test that only reads plug-in config the app's test config registers: `definition_registry_test`, `mission_model_semantic_runtime_test`; `binding_set_storage_test` in Control needs Management, which has no mission runtime dependency).

## DEC-ORCH-21: E1 review
- DEC-E1-1..6 are accepted.
- DEC-E1-3 loosens the checker for the transition. AZ must tighten it: plug-in pattern only for
  runtime internals, and own tables plus the directory views for the read role.
- DEC-E1-2: views read directly where the Mix direction forbids calling Fleet. This is sanctioned
  (ADR-026 §4).

## DEC-E2-1: the generic issue builder is the Attention top module's `build/4` and `assemble/5`
- Context: A1 wants a generic builder so the four non-contacts sources stop naming `Reads.AttentionIssue`. The surface rule seals every area module but the top module and `Contracts.*`, so a callable `Attention.Issues.Builder` would be a new edge for every source.
- Choice: `Cadence.Attention.Issues.build/4` (generic path: P2 caution unless the source exports `rank/2`, no due time, wire object without station, pass or pass contribution) and `assemble/5` (the issue struct around an object the source built); `Issues.item_id/1` is the one definition of `attention:<source>:<id>`. `Issues.Builder` is internal. The contacts `AttentionIssue.issue/4` now calls `assemble/5` (no duplicated assembly) and stays contacts-mapped, with `AttentionObject`.
- Consequence: the four sources (`ActivationApply`, `WithdrawnApproval`, `ProviderEphemeris`, `RelayRefusal`) depend on Attention only: the 4 cross-area edges are 0.

## DEC-E2-2: the four sources' wire object changes in two ways
- `uplink: nil` (added to every attention object by the pass contribution) is absent for them: the console reader has `uplink` optional, and "no pass fields" is A1. Provider names for `provider_ephemeris` come from the source itself (one read of the mission's providers, memoized, none without items); the object no longer carries a spacecraft-name lookup these sources never used, so a load with only these items asks the directory one time less.
- Each source declares its own wire keys with the new optional `Source.wire_keys/0` (removed from `AttentionObject.SourceKeys`).

## DEC-E2-3: `:attention_sources`, `:attention_actors`, `:attention_directory`, `:action_queue_failure_lookback_s` are `:cadence_attention`
- The first three are set in the root composition block (outside test config, pinned by `root_config_environments_test`, which gained `attention_directory`; BUG-X0-1) and repeated in `cadence_reads`' test config. The lookback is unset in config (readers keep their default). The area has no `mod`, no config of its own beyond these, and `config/test.exs` is empty.
- `config/test_partition.exs` skips the Mission runtime journal path for `cadence_attention` (the app does not depend on it).

## DEC-ORCH-22: E2 review
- After E2: **0 cross-area edges, 0 cycles**; 1 role edge (`Data.Telemetry` → `SourceWatermarks`,
  owned by E9).
- DEC-E2-2 is accepted: four sources no longer send `uplink: nil` (the console reads it as optional;
  `gate all` passed) and drop one unused directory query.
- `new-node.sh` also fetches test-environment deps (a new app's test-only dependency was missing).

## DEC-E3-1: `:cadence_models` holds `job_handlers` and `withdrawn_decisions`; the area's layer.exs is imported by the apps that run it
- Context: `catalog_import_run` was Management's only job handler, and `withdrawn_decisions` (named by `CompositionPin`) a Management key set in the root block.
- Choice: both are `:cadence_models`. `:cadence_management` has no `job_handlers` and leaves `RootComposition.@job_handler_apps` (models comes first); `LayerJobRunner.for_layer(:management)` is `for_layer(:models)`. `withdrawn_decisions` stays in the root composition block (and Control's test config); `root_config_environments_test` pins it. `cadence_management`, `cadence_control`, `cadence_reads` and the root import `cadence_models/config/layer.exs` (before Management's); the area's `test.exs` names Platform's `TestPorts` and its own vocabulary.
- Consequence: later areas whose handlers move (Fleet, Contacts, ...) follow the same shape.

## DEC-E3-2: `Models.Application` runs `RevisionPlans`; the area's top modules gained three functions
- `Models.Application` (area map `{:models, :read}`) starts the plan cache before Reads; Reads' application and boot test no longer list it. Fleet's `ModelRevisionDecisions` needed `MissionModels.importer_actors/3` and `composition_evidence/1` (both bodies unchanged, in `CompositionApproval`) and now calls the existing `require_composition/3` and `fetch_comparison/3`; `SpacecraftDrafts` calls `Catalog.composition_of_catalog_revision/3`. The surface rule had flagged these as sealed-module edges.

## DEC-E3-3: tests that need Management, Reads or Data are homed there; four fixtures moved into Models
- `composition_fixtures`, `catalog_test_actor`, `mission_model_approval`, `mission_model_catalog_naming` moved to `cadence_models/test/support/models/` (they need only Models). Four tests that use `TelemetryDecomFixtures` or Governance sit in `cadence_management/test/cadence/management/models/` (module names unchanged); `revision_plans_test` in `cadence_reads/test/cadence/reads/models/`; `observation_provenance_test` (needs Data and `Catalog`) in `cadence_data`, which gained `cadence_models` as a test-only dependency. The Catalog and MissionModels tests that need Management, Control or Reads stay at their off-convention paths in those apps.

## DEC-E4a-1: Fleet's registrations that name Management-layer modules stay in Management's `layer.exs`, under `:cadence_fleet`; the root block and test pins carry the full lists
- Context: X0 section 6 puts `activation_participants`, `spacecraft_archive_listeners`, `application_definitions`, `application_input_sources` and `approval_tightening` in `:cadence_fleet`, root block. Their implementations (`Comms.ActivationParticipant`, `PassPredictionJobs.SpacecraftArchiveListener`, `TelemetryDecom`, `PacketBindingInputs`, `PlanningPolicies.GrantSuspension`) are still Management-layer modules, and the Management, Control and Reads test configs import Management's `layer.exs` for them.
- Choice: `config :cadence_fleet` in `cadence_fleet/config/layer.exs` holds only what the area owns (`activation_governance`, `activation_participants: [ChangeSets.FleetParticipant]`; test: the binding-set storage keys and an approval-tightening double). The five downstream registrations stay in `cadence_management/config/layer.exs` (set in dev and prod, not only under test) under the new namespace; the root block still sets the full participant list and `configuration_generation`; `root_config_environments_test` pins all of them for dev and prod (BUG-X0-1). Each moves to the owning area's `layer.exs` or the root block when that feature is extracted.
- Consequence: E6 (Comms participant, archive listener), E8 (`GrantSuspension`) and E9 (`TelemetryDecom`, `PacketBindingInputs`) take their line out of Management's `layer.exs` and add it to the root block, with the pin already in place. The checker needed a documented `Inversion (DEC-SP-4)` line on three Fleet behaviours (`DefinitionSource`, `InputSource`, `Governance.Contracts.ApprovalTightening`), added.

## DEC-E4a-2: `catalog_revisions`, `catalog_apids` and `composition_pins` are deleted; `configuration_generation` stays until E4b
- Context: X0 deletes four ports at E4. Fleet's profile and override kinds were the only readers of the first three; Models is a Fleet dependency now. `configuration_generation` is implemented by `Control.Configuration.Generation`, which is E4b.
- Choice: the kinds call `Models.Catalog.fetch_revision/3`, `Models.CatalogApids.apids/3`/`stray/2` and two new top-module functions `MissionModels.derive_composition_pin/4` and `composition_pin_errors/5` (bodies are `CompositionPin.derive/errors`, which stays internal). The `apids_in_catalog` check no longer has a "reader not configured" branch (the reader always exists). `:configuration_generation` is `:cadence_fleet`; Ground network's framing hold (a Management reader) asks the new top function `ChangeSets.changed_spacecraft/3` instead of reading Fleet's config.
- Consequence: E4b deletes the `configuration_generation` port when `Generation` joins Fleet, and `ChangeSets.changed_spacecraft/3` becomes a direct call.

## DEC-E4a-3: Fleet's surface for the Management features still in the plane app: top-module functions and four Contracts moves
- Context: leaving the Management layer made 27 same-layer references sealed (the DEC-S5b-era finding "48 Fleet and Contacts pairs reach another feature's internals inside one layer").
- Choice: the callers (Comms, ContactRequirements, Dashboards.Creation, PacketBindings, Settings) use the top modules `Fleet.Spacecraft`, `Fleet.SpacecraftTypes` and `Fleet.Applications`, which already forwarded; they gained `Spacecraft.active_fleet_query/2` (the routing statistics still join the fleet in SQL), `SpacecraftTypes.fetch_spacecraft_type_version/4` and `fetch_spacecraft_type_versions_in_batches/3`, `Applications.installed_by_ids/3` and `available/0`. Types other areas implement or construct moved into Contracts (`moves-2-contracts.txt`): `Governance.Contracts.DecisionRecord`, `Governance.Contracts.ApprovalTightening` (its `implementation/0` is now `ActivationPolicy.approval_tightening/0`, because a Contracts module may not read the environment), `Applications.Contracts.MissionBindingContribution`, `ChangeSets.Contracts.Document`.
- Consequence: no wrappers or aliases were added; the 31 findings (27 surface, 4 config inversion) are 0.

## DEC-E4a-4: tests that need Management's registrations or Fleet only
- Three tests that read the shipped `telemetry_decom` definition or a ground-station kind (`RegistryTest`, `ApplicationInstallationsTest`, `ChangeSetLanesTest`) sit in `cadence_management/test/cadence/management/fleet/` with a `planes:home management` pin and their `Cadence.Fleet.*` names. Everything `check_test_homes` placed in Fleet moved: the Management-named tests (`ActivationActorDocuments`, `SpacecraftFacade`, `SharedSchemaBackfill`, `ApidCompatibility`), the four Models tests E3 left in Management for want of Governance, the plane test `ActivationGovernanceTest` (`fleet: ["plane_test/fleet"]` in the root `@area_apps`), and the support modules `BindingFleet`, `BindingSetEquivalence`, `SourceEndpointFixtures`, `ActivationGovernanceFixtures` (pinned `fleet`: it reads only config), `TelemetryDecomFixtures`. Fleet's test config names `ApprovalTighteningDouble` for the hook (suspends nothing); the real one is pinned by Contact planning's tests.
- The Fleet app has no `mod` until E4b (`Fleet.Application`, `Fleet.Supervisor`), and depends on Platform and Models only (Mission runtime and Attention come with E4b's features).

## DEC-ORCH-23: E4a review
- DEC-E4a-1..4 are accepted. Registrations naming Management modules stay in Management's
  `layer.exs` under `:cadence_fleet`, pinned by the root test, until their features move.

## DEC-E4b-1: the Fleet application starts the registry and mission supervisor; recovery is the root's
- Choice: `Fleet.Application` starts `Fleet.Supervisor` (named `Cadence.Fleet.Supervisor`; children: the mission registry, then the mission supervisor, child id `:mission_supervisor`). `Control.Supervisor` no longer starts Fleet's tree and keeps the other four area supervisors in the same order. `Missions.Recovery` is a child of `Cadence.Supervisor` (the root application), after every area (D-6); `start_mission_recovery?` is `config :cadence_fleet, :mission_control` (was `:cadence_control, :control_supervisor`). `drain_order/1` stops recovery, the four area supervisors, then Fleet's mission supervisor.
- Consequence: isolated test trees start their own `Fleet.Supervisor` (unnamed, `name: nil`) beside `Control.Supervisor`. The mission supervisor's options come from `config :cadence_fleet, :mission_control, mission_runtime_opts: [...]` (empty in production): each registered mission process reads its own area's settings when its mission starts (they already fell back to config), so the contact scheduler's settings are read at mission start, not captured at boot; `ContactsComposition.mission_process_opts/1` stays for tests that capture them. `Fleet.ProcessNamespace` and `Fleet.Composition` are features of their own (like the Mission runtime's).

## DEC-E4b-2: registrations moved to `:cadence_fleet`, the root block names the implementations
- `generation_observers`, `mission_processes` and the new `application_status_providers` (was `:cadence_reads`) are `:cadence_fleet`; set in the root block and in Control's `test.exs` (the plane apps' test chains), pinned by `root_config_environments_test`. Their behaviours carry the `Inversion (DEC-SP-4)` line. The `configuration_generation` port and `GenerationBuilder` are deleted: Fleet calls `Fleet.Configuration.Generation` directly; `ChangeSets.changed_spacecraft/3` is gone and Management's framing hold calls `Fleet.Configuration.changed_spacecraft/3`. The contact scheduler's registry name moved from `MissionControl.MissionRuntime` to `Control.Schedule.scheduler_name/1,2`.

## DEC-E4b-3: test homes
- 20 tests moved by the tool, 57 more by `check_test_homes` (control and reads shrank). Tests that need the Data runtime case (`RuntimeCase`, invisible to the checker's reference scan), or a change-set kind registered by Control or Management, are homed above Fleet (Control, or Management with `planes:home management`/`control` pins): `ActivationGenerationsTest`, `CatalogRevisionSpacecraftTest`, `GenerationObserversTest`, `ParticipantsOrderTest`, `ActivationPreflightTest`, `ActivationResumeTest`, `FirstRevisionTest`, `MissionModelsTest`, `SpacecraftWorkspaceCostTest`, `ActivationVerticalSliceTest`, `DerivedTelemetryKindTest`, and in Management `StagingDuplicateDeleteTest`, `ActorNamesTest`, `LandedOwnResultTest`. `ConfigRevisionEventsTest` is in Reads. Support moved: `ActivationFixtures`, `FleetRevisionFixtures`, `RelayMissionFixture`, `IngressTestSupport`, `DerivedPointFixtures`, `MissionModelFixtures` to Fleet; `MonitoringPlanFixtures` to Data; `ExactCommandAuthoringFixtures`, `GroupReleaseFixtures` to Control.

## DEC-ORCH-24: E4b review
- DEC-E4b-1..3 are accepted. Contact scheduler settings are read at mission start, not at boot;
  production config is static.
- Fleet is complete and in `strict_areas`. BF-4 renamed a duplicated plane-test module.

## DEC-E5-1: the Data connections application starts the probe scheduler's supervisor; the Control root no longer does
- Choice: `Cadence.DataConnections.Application` starts `Cadence.DataConnections.Supervisor` (named, as Fleet's; `name: nil` starts an unnamed tree) from `Cadence.DataConnections.Composition` (the former `Control.DataConnectionsSupervisor.Composition`, a feature of its own like Fleet's). `Control.Supervisor` starts the other three area supervisors in the same order. The supervisor keeps `start_shared_resources?` (default true). Drain stops the probe scheduler by its child id under the area's supervisor (`DataConnections.Supervisor.name/0`, `probe_scheduler_id/0`); a scheduler that was never started (disabled) answers `:not_found`, which the drain accepts.
- Consequence: start order is unchanged relative to the other areas (Fleet's registry and mission supervisor, then Data connections, then Ground network, Contacts, Commanding, recovery). The probe scheduler is on in dev and prod and off in every test config, so no test tree started it before and none does now.

## DEC-E5-2: config keys and registrations
- `:cadence_data_connections` now holds `data_source_probe_scheduler`, `data_sources` (`persisted?`, `bootstrap_defaults?`; the root's post-start step and the dashboard registry read it), `data_source_health_events`, `data_source_watermark_events`, `job_handlers` (the two managed-source jobs) and, beyond X0's section 7 list, `data_source_health_touch_interval_ms` and `source_watermark_coalescing` (read by `SourceHealth` and the watermark coalescer). The area's `layer.exs` is imported by Management, Control, Data, Reads and the root; its `test.exs` names the probe scheduler off, the watermark plug-in (`:runtime_plugins`), a QuestDB schema double and its vocabularies.
- `:switch_guard` and `:questdb_schema` name Control modules (`PlatformBindings`, `TelemetryProbes.QuestDBSchema`), so they are set in Control's `layer.exs` under `:cadence_data_connections` (DEC-E4a-1 pattern), pinned by `root_config_environments_test`; both contracts carry the `Inversion (DEC-SP-4)` line. The area's own tests use `Cadence.TestSupport.QuestDBSchemaDouble`.
- The `ManagedQuestDBProvisioningJobs` / `TSDBBackendLifecycleJobs` policy capture left the root: `DataSourceOperations.job_handlers/1` takes the merged handler map and replaces the two registered `{module, :execute_enqueued_run}` entries by handlers over the policy captured from `:cadence_data_connections` now (same rule as before: a handler registered another way is left alone). `RootComposition` merges `:cadence_data_connections` job handlers (after Models, before Data). The root's bootstrap of the default managed sources calls `DataSources.ensure_default_managed_sources!/0` directly (X0 names a `DataConnections.ensure_default_sources!/0`, which would be a delegate: the feature's top module is `DataSources`).

## DEC-E5-3: the organization audit's data source events moved into the area
- `Reads.OrganizationAudit.DataSourceEvents` is `DataConnections.AuditSources.DataSourceEvents` (X0 design 6 and 10.2 step 4; mapped `{:data_connections, :read}`). It uses only the contribution package and `DataSourceViews.Inventory`. Its line in `config :cadence_reads, :organization_audit_sources` keeps its place (the merge order is unchanged); the list moves to Workspace with E11. E1 to E4 left their audit sources in Reads; the other areas' E nodes can follow this one.

## DEC-E5-4: test homes
- Moved by the tool: 6 tests (source health read windows, source state and data source contracts, watermark coalescer and retention). Homed by `check_test_homes` or by hand: the managed QuestDB provisioning tests (Control), three credential and binding tests (Management and Reads paths) into the area (renamed `DataSources.BindingPlatformInvariantTest`, `DataSourceCredentials.SecretCompatibilityTest`, `DataSourceCredentials.CredentialsTest`, manifest `moves-3-tests.txt`); `FactPublicationIsolationTest` (needs the telemetry store) to `cadence_data`; `OperationalEventsFixtures` (no longer needs Control) to `cadence_management`. The probe scheduler and data source write tests stay in Reads (they need Reads fixtures) under their `Cadence.DataConnections.*` names.

## DEC-ORCH-25: E5 review
- DEC-E5-1..4 are accepted. There is no bootstrap delegate; the root calls the owner.
- Audit sources move with their areas from now on (DAG note). E11 picks up the ones E1–E4 left in
  Reads.

## DEC-E6a-1: the Ground network app starts without an application; two Fleet registrations stay in Management's `layer.exs`
- Context: like Fleet at E4a, the first half has no process; the provider supervisors, listeners and job handlers are Control's until E6b.
- Choice: `cadence_ground_network` has no `mod:` (E6b adds `GroundNetwork.Application`), depends on Platform, Mission runtime, Models, Fleet (and the libraries), and is not in `strict_areas` (E6b adds it). `Comms.ActivationParticipant` and `PassPredictionJobs.SpacecraftArchiveListener` are Fleet-port implementations, so they are named in the root's block (renamed by the tool, pinned by `root_config_environments_test`) and still in Management's `layer.exs` for the planes' own test runs; the comment there says so. The area's own `test.exs` registers its participant after Fleet's for its tests.
- Consequence: E6b creates the application, moves `Control.GroundNetworkSupervisor`, the job handlers and the `provider_event_ingestion`, `pass_prediction_maintenance`, `ephemeris_upload_retries`, `provider_outbound` keys; E12 drops Management's `layer.exs` lines.

## DEC-E6a-2: `:provider_delivery_issuer` and `:provider_delivery_generations` are `:cadence_ground_network` keys
- Both are read by `ProviderDeliveryCredentials` (now Ground network). The issuer key moved in the web `runtime.exs`, web, simulator and docs references. The generations port (Reads implements it) stays until E6b moves `Reads.ProviderDeliveryGenerations` into the area; its line stays in the root's block under the new namespace, and the area's `test.exs` names `Cadence.TestSupport.ProviderDeliveryGenerationsDouble` (every binding unavailable). E6b deletes the port, as X0 section 6 says.

## DEC-E6a-3: the organization audit's provider account events moved into the area
- `Reads.OrganizationAudit.ProviderAccountEvents` is `GroundNetwork.AuditSources.ProviderAccountEvents` (`areas/scripts/E6a/moves-2-audit.txt`; mapped `{:ground_network, :read}`). It reads only `ProviderAccounts` and `ProviderAudit`. Its line in `config :cadence_reads, :organization_audit_sources` keeps its place (merge order unchanged); the list moves to Workspace with E11. The other audit sources named for Ground network in the map belong to Contacts (`ContactEvents`) or stay Workspace.

## DEC-E6a-4: test homes
- Moved by the tool: 14 tests. Homed by hand (`check_test_homes` said ground_network): the three change-set tests of the transport kind, `ScidHolds`, the two delivery credential tests, the station code integration test and the provider account retirement test, all renamed under `GroundNetwork.*`; `ReadyProviderFixtures` (support). `StationAvailabilityTest` needs the Management planner's evaluator and stays in `cadence_management` (`test/cadence/management/ground_network/`). `ProviderAndManagedResourceContractsTest` names a Ground network and a Data connections contract: pinned `planes:home management` (no area app below Management sees both). Doubles in the area's test support: `GroundNetwork.TestPorts` (first-party adapter and transport family keys), `ProviderDeliveryGenerationsDouble`. `check_test_homes`: 0 violations in the area, management, control, reads and root. The control, reads and root tests that need Control or Reads, and `EphemerisUploadFixtures`, `SharedListenerFixtures`, `FakeProviderClient`, move with E6b.
- `layer_test` used a `Cadence.Management.Contacts.Profile` string as a prefix fixture; the tool rewrote it into the new name, whose prefix gives another feature, so it now names a Management feature that remains.

## DEC-E6b-1: the area's supervisor starts the two maintenance sweepers; drain stops the event ingestion under it
- Context: W1 left `GroundNetworkSupervisor` (event ingestion) under `Control.Supervisor`, and the boot check and the two sweepers (daily predicted passes, ephemeris retry) in `Control.Application`.
- Choice: `GroundNetwork.Application` runs `GroundNetwork.Supervisor.boot_check!/0`, then starts `GroundNetwork.Supervisor` (named, `name: nil` for a test tree) from `GroundNetwork.Composition` (`Supervisor.Composition` renamed by `moves-2-supervision.txt`). The composition carries the three settings (`provider_event_ingestion`, `pass_prediction_maintenance`, `ephemeris_upload_retries`); `new!/1` leaves the sweepers off, so a hand-built tree never duplicates the application's named processes. The sweepers are siblings of the ingestion supervisor and not drained (as before); `drain_order/1` stops `{GroundNetwork.Supervisor.name(), ingestion_supervisor_id()}`. `Control.Supervisor` starts only Contacts and Commanding; `Control.Application` only `Control.Supervisor`.
- Consequence: the sweepers start before the Contacts and Commanding supervisors (they started after them); their first check is 30 s after start and only enqueues durable jobs, so no behaviour depends on it. E7 and E10 take `Control.Supervisor`'s remaining children.

## DEC-E6b-2: the two statement ports stay, inside the area (X0 section 6 said delete)
- Context: X0 deletes `:ephemeris_pairs` and `:provider_delivery_generations` because both ends are Ground network. Deleting them makes `Ephemeris` and `ProviderDeliveryCredentials` (non-read) call `EphemerisViews.Pairs` and `ProviderDeliveryGenerations` (read), and the checker's `read_referenced` role rule (blocking now that `ground_network` is strict) forbids it. Both statements join the tables of several features, which only a read feature may do (the raw SQL table rule), so they cannot become non-read.
- Choice: keep the two ports (`Ephemeris.Contracts.Pairs`, `ProviderDeliveryCredentials.Contracts.Generations`, the `Inversion (DEC-SP-4)` lines now name `:cadence_ground_network`) but register the real modules in the area's own `layer.exs`: no root-block line, no test double (`ProviderDeliveryGenerationsDouble` deleted, the area's tests run the real statements), pinned by the root config test. The old `:cadence_control` and `:cadence_management` keys are gone.
- Consequence: if AZ relaxes `read_referenced` inside one area, the two ports can be deleted then; nothing else depends on them.

## DEC-E6b-3: what Contacts, Contact planning and Commanding use of Providers became features
- Context: the pure move made Control's `Bookings`, `ContactPlanning`, `Settlement`, `UplinkQualification` and `Commanding` cross a layer into sealed `GroundNetwork.Providers` and `ProviderEvents` internals (18 surface edges).
- Choice (`moves-4-surface.txt`, `moves-5-evidence.txt`): `Providers.Scheduling(.RoutePins)` is `ProviderScheduling`, `Providers.Clients.*` is `ProviderClients.*` with the registry as the feature's top module `ProviderClients`, and `ProviderCredentialResolver`, `ProviderContact`, `DeliveryPolicyEvaluator`, `FleetOpportunitySearch`, `ProviderEvidenceStore` (with its `EvidenceRow` schema) are one-module features, each `{:ground_network, :orchestration}` in the map. No wrappers: callers call the module that holds the code.
- Consequence: E7, E8 and E10 move their callers onto these names; none adds a seam.

## DEC-E6b-4: the three listener keys are `:cadence_ground_network` keys; the area's tests name a double
- The keys `:grant_revocation_listener`, `:reservation_listener`, `:archive_listener` moved from `:cadence_control` to `:cadence_ground_network` (read by the area; implemented by Contacts). They stay in the root block, in Control's `test.exs`, and in `root_config_environments_test` and `root_composition_test`. The area's `test.exs` names `GroundNetwork.TestListeners` (nothing is booked: no reservations to mark, none to stop) for its own tests; Control's `test.exs` loads after it and wins.

## DEC-E6b-5: test homes
- Moved by the tool: tests under the moved names. Homed by hand (`check_test_homes`): the area holds 48 test files and the fixtures `FakeProviderClient`, `EphemerisUploadFixtures`, `ContactScheduleFixtures` (it references only Ground network and Fleet) and `ReadyProviderFixtures`; `ProviderAccountsTest`, `ProviderAuditTest`, `PredictedPassesScaleTest`, `StationGeometryTest`, `ProviderContractTypesTest`, `EphemerisNotReadyTest`, `EphemerisReconcileTest`, `EphemerisUploadsTest` moved in. `SharedListenerFixtures` stays in Control (it drives `Control.Schedule`), so the tests that use it or `RuntimeCase`/`ControlRuntimeTestSupport` are in `cadence_control/test/cadence/control/ground_network/` (the scheduling, provider-event processor and poller tests, `InboundDeliveryTLSTest`), and three screen tests that need Reads types in `cadence_reads/test/cadence/reads/ground_network/`. The root's three provider tests lost their `planes:home root` pins (the Reads module they needed is in the area). `GroundNetwork.TestPorts` is pinned `ground_network` (it names only Mission runtime modules but is the area's double).

## DEC-ORCH-26: E6b review
- DEC-E6b-1..3 are accepted: the area application owns the boot check, ingestion and sweepers; the
  seven promoted features are sealed with no wrappers; the sweepers start before Contacts and
  Commanding (first check after 30 s, durable jobs only).
- DEC-E6b-2's in-area ports stay until AZ relaxes the single-area join rule (DAG AZ note).

## DEC-E7-1: Contacts.Application starts the area's supervisor under a supervisor of its own; the drain stops it by child id
- Context: `Control.Supervisor` started `ContactsSupervisor` as a child (child id the module) and the drain ended it with `terminate_child(root, ContactsSupervisor)`. An area app's top process cannot be terminated by `terminate_child`.
- Choice: `Cadence.Contacts.Application` starts `Cadence.Contacts.ApplicationSupervisor` (as Models does) with one child, `Cadence.Contacts.Supervisor` built from `Contacts.Composition.from_application/0`. `Cadence.Contacts.Application.supervisor_name/0` is the name; `RootComposition.drain_order/1` gives `{ContactsApplication.supervisor_name(), Contacts.Supervisor}`, the same whole-area stop as before. `Contacts.Supervisor` is unnamed (tests start their own trees as before). `Control.Supervisor` now starts only Commanding and has no `:contacts` option; the root lifecycle test starts `Contacts.Supervisor` beside it.
- Consequence: start order is unchanged relative to the other areas (Contacts' app starts before Control's, as `ContactsSupervisor` started before `CommandingSupervisor`). `Composition` and `ProcessNamespace` are features of their own (`Contacts.Composition`, `Contacts.ProcessNamespace`, `moves-2-supervision.txt`). E10 takes `Control.Supervisor`'s last child.

## DEC-E7-2: the pass contribution behaviour is Contacts' port, not a package module
- Context: the checker's config-inversion rule wants the behaviour with the `Inversion (DEC-SP-4)` line in the reading area (or Platform); `Cadence.Contribution.PassContribution` sat in `packages/cadence_contributions` (C1b), invisible to the rule, so reading it from `Contacts.PassContributions` (key `:cadence_reads, :pass_contributions`) was two blocking config-inversion findings.
- Choice: `Cadence.Contribution.PassContribution` is now `Cadence.Contacts.PassContributions.Contracts.PassContribution` (`moves-3-pass-contract.txt`); the key is `config :cadence_contacts, :pass_contributions` (root block, Reads' `test.exs`, pinned in `root_composition_test` and `root_config_environments_test`). Commanding's `PassUplink.Contribution` and Contact planning's `PassBooking` implement a Contacts contract, which the area direction allows.
- Consequence: E8 and E10 move the two implementers and keep `@behaviour Cadence.Contacts.PassContributions.Contracts.PassContribution`.

## DEC-E7-3: config keys of Contacts, and which registrations stay in which block
- Keys `contact_scheduler`, `contact_scheduler_global_safety`, `provider_reservation_reconciler`, `single_booking_max_reach_days`, `opportunity_capability_secret`, `contact_settlement`, `booking_outcome_listeners`, `contact_reconciler`, `job_handlers` (`contact_schedule_operation`) and `pass_contributions` are `:cadence_contacts` keys (`apps/cadence_contacts/config/{layer,dev,test}.exs`, the web `runtime.exs` secret, `dev/ingress-benchmark`). Control's `dev.exs` is gone (its only key moved).
- The root block keeps `booking_outcome_listeners` (`[Execution.LostBookingContacts, ContactPlanning.BookingOutcomeListener]`, order asserted), `contact_reconciler`, `pass_contributions`, the three Ground network listener keys, the attention sources and actors, `:mission_processes`, the activation participants and the uplink session policy. The area's `test.exs` registers only what the area itself holds (Execution's lost-booking listener and reconciler, the three Ground network listeners, the mission process, three participants, the area's attention sources and actors and the event vocabularies); Control's `test.exs` still names Contact planning's listener and wins over it.

## DEC-E7-4: the organization audit's contact events are Contacts'
- `Reads.OrganizationAudit.ContactEvents` is `Contacts.AuditSources.ContactEvents` (`moves-2-supervision.txt`; mapped `{:contacts, :read}`); its line in `:organization_audit_sources` keeps its place. `CommandEvents` and `PlanEvents` read other areas' records and stay.

## DEC-E7-5: test homes
- The tool moved 53 tests; 42 of them need the Data runtime case (`RuntimeCase`, `ConfigCase`, `ProcessDataCase`), `ControlRuntimeTestSupport` or another Control/Reads fixture, which the Contacts app cannot see, so they went back to the app they came from (`cadence_control/test/cadence/control/contacts/`, `cadence_reads/test/cadence/reads/contacts/`) under their new names and carry a `planes:home` pin: `check_test_homes` does not see `RuntimeCase` (E4b note). 63 test files and `ProviderChangeFixtures`, `SharedListenerFixtures` are in `cadence_contacts`: the area's own, plus Control, Reads and Management tests that need only areas Contacts may use. 25 Control tests that need the Data runtime and Contacts at once (the checker would send them to `cadence_data`, which cannot depend on Contacts) are pinned `planes:home control`; two Reads tests (`BookingResolutionsTest`, `ContactSettlementTest`) moved to Control.
- Consequence: E9 and E10, which move `RuntimeCase`, can bring the pinned tests into Contacts.

## DEC-ORCH-27: E7 review
- DEC-E7-1..5 are accepted. `PassContribution` lives in Contacts' Contracts (config inversion needs
  the behaviour in the reading area). Planning and Commanding depend on Contacts by the matrix.
- The 42 tests with `planes:home` pins in Control and Reads (they need runtime cases) move once E9
  and E10 re-home those cases. E12 must leave no test in a dissolved app.

## DEC-E8-1: Contact planning has no application and no processes
- Context: X0 §10.3 says "No processes". The planner runs as durable jobs and inside callers' processes; nothing in `Control.Supervisor` belonged to it.
- Choice: `cadence_contact_planning` has no `mod:` and no `Application`/`Supervisor`/`Composition`; `RootComposition` and `drain_order/1` are unchanged. `BootTest` pins "no application module" and the area's registrations.
- Consequence: none for downstream nodes.

## DEC-E8-2: registrations of Contact planning
- `approval_tightening` (Fleet's port, implemented by `PlanningPolicies.GrantSuspension`) left Management's `layer.exs` for `cadence_contact_planning/config/layer.exs` (so the planes that chain the file keep it) and the root block; `root_config_environments_test` pins it for dev and prod. `cadence_management`'s own tests no longer see the registration (none needed it).
- The area's `test.exs` registers its attention source, its booking-outcome listener (second after `Execution.LostBookingContacts`) and its pass contribution for the area's own tests; the lists are replaced, not merged, so Contacts' entries are named again. Control's and Reads' `test.exs` and the root block still carry the full lists, unchanged.
- The organization audit's `PlanEvents` and `PolicyEvents` are `ContactPlanning.AuditSources.*` (`moves-2-audit.txt`, DEC-ORCH-25); their lines in `:organization_audit_sources` keep their place. (E7's note that `PlanEvents` stays was about `CommandEvents`; `PlanEvents` reads Contact planning's own records.)

## DEC-E8-3: names, test homes
- `Control.ContactPlanning` is `ContactPlanning.Planner` and its former child `Planner` is `ContactPlanning.Planner.Planner` (X0 §3). Four unconventionally placed tests that aliased both took `alias ... , as: Planning` for the top module before the move (the tool cannot tell the two uses apart).
- The checker sent 13 tests and 4 support modules (`FleetStartFixtures`, `AutomationGrantFixtures`, `ContactPlanExecutionFixtures`, `FleetRunFixtures`) to the new app, including tests of Contacts bookings, Ground network stations, Platform service accountability and Reads' planner tests that were not under the moved prefixes. Control keeps `plan_reads_test` (pinned `planes:home control`).

## DEC-ORCH-28: E8 review
- DEC-E8-1..3 are accepted. Follow-up for DOC or later: `ContactPlanning.Planner.Planner` reads
  awkwardly and four modules exceed 1000 lines (checker warnings, unchanged by the move).

## DEC-E9-1: Telemetry.Application starts the two read caches; the area has no supervisor
- Context: X0 section 4 gives `DurableReceiptCache` and `PointParameters` to `Telemetry.Application`; the area's other processes (the telemetry store's runtime health and fact consumer, the semantics runtime, the derived-telemetry evaluators) are runtime plug-in children under `MissionRuntime.Supervisor`.
- Choice: `Cadence.Telemetry.Application` starts `Cadence.Telemetry.ApplicationSupervisor` with the two caches, in the order `Reads.Application` started them. `Reads.Application` keeps its two supervisors. No `Telemetry.Supervisor`/`Composition`/`ProcessNamespace` (nothing else to start; plug-in start order and names are untouched), so `RootComposition` and `drain_order/1` are unchanged. Mapped `{:telemetry, :read}` (like `Models.Application`).
- Consequence: the caches start with the Telemetry app, before Control and Reads; they only read, so nothing depends on their start relative to the plane apps.

## DEC-E9-2: config keys of Telemetry, and which registrations stay in which block
- Keys `telemetry_current_value_store`, `telemetry_history_store`, `telemetry_observation_retention`, `telemetry_storage`, `job_handlers` (the six storage, limit and derived-telemetry jobs plus `replay_telemetry_scope`, which was Control's), `durable_receipts_ttl_ms`/`durable_receipts_timeout_ms` (and their old `fleet_*` spellings), `fleet_stale_after_s`, `relay_refusal_open_window_s`, `data_source_probe` and `derived_point_catalog` are `:cadence_telemetry` (`apps/cadence_telemetry/config/{layer,dev,test}.exs`, web `runtime.exs`, `dev/`). `cadence_data`'s `layer.exs` and `dev.exs` hold nothing of their own now; Control's `layer.exs` lost its `job_handlers` and its `questdb_schema` line. `RootComposition.@job_handler_apps` is models, data connections, ground network, contacts, telemetry, reads (`:cadence_data` and `:cadence_control` declare none). `LayerJobRunner.for_layer/1` has `:telemetry` in place of `:data` and `:control`.
- The area's `layer.exs` also sets the Fleet ports Telemetry implements (`application_definitions`, `application_input_sources`) and the Data connections `questdb_schema`; they left Management's and Control's `layer.exs`. The root block names them again and `root_config_environments_test` pins them (and `derived_point_catalog`) for dev and prod. The area's `test.exs` registers its plug-ins (storage, watermarks, semantics), its activation participant, generation observer, status provider and attention sources for its own tests.
- Consequence: a project that runs the Telemetry area imports `cadence_telemetry/config/layer.exs` after Fleet's and Data connections' (Control, Reads, root, and Data for its tests).

## DEC-E9-3: DEC-S3-6 resolved: the no-runtime write path runs the engine's sinks
- Context: `Storage.persist_samples/3` and `persist_prepared_results/3` (callers with no runtime: the QuestDB history store, tests) wrote, merged the watermarks through `SourceWatermarks`, and announced: the one `Data.Telemetry -> DataConnections.SourceWatermarks` role edge.
- Choice: `MissionRuntime.Engine.Sinks.persist_after/4` completes a batch a sink already wrote: the sinks after it persist over what it returned, then every sink publishes, exactly as `persist_all/3` does after the first sink. `Storage` writes with its own sink and finishes through the configured plug-ins' sinks over its policy (as `TelemetryPersistencePolicies.persistence/4` composes them), so the watermark merge and the semantic observations run in plug-in order and the facts follow. The `SourceWatermarks.enabled?/1` check moved from `Storage` into the watermark sink; `Storage` always derives the watermark attributes (a map per mission group).
- Consequence: role edges are 0. Behaviour of the runtime path is unchanged; the no-runtime path also runs the sinks of the other plug-ins (with no prepared results of their own).

## DEC-E9-4: the `derived_point_catalog` port stays, inside the area
- Context: X0 sections 6 and 10.3 delete the port ("Telemetry-internal after F1b"). The checker's role rule (a read feature must not be referenced by a non-read one) makes `DerivedTelemetryKind` (authoring) and the limit-definition kind (`Monitoring`, orchestration) unable to call `PointCatalog` (read); making the catalog authoring only moves the violation to the Fleet and Models reads it builds on.
- Choice: `Telemetry.DerivedPointIds` (authoring) stays the port, `PointCatalog` implements it, key `config :cadence_telemetry, :derived_point_catalog` set in the area's `layer.exs` (so every project that runs the area has it; it was set in the root block and Reads' test config under `:cadence_management`). Both kinds ask `DerivedPointIds.point_ids/2` (`DerivedTelemetryKind` had its own copy of the same lookup; it uses the port now).
- Consequence: no cross-area port; AZ may revisit it with the role rules.

## DEC-E9-5: Telemetry's test support and which tests it can hold
- The 16 `cadence_data` support modules (the telemetry stores and writers, the identity and sample fixtures, `TelemetryPersistencePolicies`, `RuntimeCase`, `ConfigCase`, `ProcessDataCase`, `RuntimeTestSupport`, `ReplayDiff`, the `MonitoringPlanFixtures`) are `cadence_telemetry/test/support/telemetry/`; they need the telemetry stores, so `RuntimeCase` is Telemetry's, not the Mission runtime's. Control's `QuestDBCase` (needs the TCP contact fixture) and `ControlRuntimeTestSupport` (needs Contacts' settlers) stay where they are, and so do the tests that use them (`planes:home` pins; `check_test_homes` cannot see an atom passed as `support:`).
- Tests: 138 test files and 16 support modules are in the new app (from Data 100, Reads 23, Control 9, Management 6), among them the 22 engine tests DEC-E1-6 parked, the QuestDB tests, the platform job tests that run a `RuntimeCase`, the registry and installation tests that need Telemetry's decom definition, and the two no-start engine tests that build a persistence policy from the telemetry stores (they are in the area's no-start list in the root `mix.exs`). The tool put 8 Reads tests there that use `ControlRuntimeTestSupport` or `QuestDBCase`; they went back to Reads (pinned `planes:home reads`). `definition_registry_test` stays in Data (it also needs the uplink gateway family). Four Control tests and one Reads support module "need Commanding" (`Control.Commanding` until E10) and are pinned. `check_test_homes` is 0 in every app.
- Consequence: Contacts and Commanding cannot use `RuntimeCase` (Telemetry is not below them); the 42 pinned Contacts tests in Control and Reads (DEC-ORCH-27) and the 25 Control ones stay pinned. E12 needs a home for them (see the report: a decision for the orchestrator).

## DEC-E9-6: the QuestDB tasks, the QuestDB migrations and the Data app
- `mix cadence.questdb.migrate|smoke` and `priv/questdb/migrations` moved with the QuestDB store (`:code.priv_dir(:cadence_telemetry)`); `Mix.Tasks.Cadence.Profile` (the ingress profiler) stays in `cadence_data` until E12. `cadence_data` gains `cadence_telemetry` as a test-only dependency (the Commanding plug-in's tests drive a runtime with Telemetry's sinks) and its config chain imports the Models', Fleet's and Telemetry's `layer.exs`.
- The organization audit's alarm events are `Telemetry.AuditSources.AlarmEvents` (`moves-2-audit.txt`, DEC-ORCH-25), mapped `{:telemetry, :read}`.

## DEC-E9-7: names
- `Data.Telemetry` is `Telemetry.Storage`, so its former child `Storage` is `Telemetry.Storage.Storage` (the pattern of `Planner.Planner`); `Data.TelemetryQuery` is `Telemetry.Query`, which meets its `Query` contract in the same file: two callers alias it `as: TelemetryQuery`. Four checker unit tests that spell synthetic `Cadence.Data.*` names keep them (the tool rewrote them; restored).

## DEC-ORCH-29: E9 review
- DEC-E9-1..7 are accepted. Role edges are 0: the no-runtime write path finishes through the
  registered sinks (DEC-S3-6 resolved).
- DEC-E9-4: the `derived_point_catalog` in-area port stays until AZ relaxes the single-area rule.
- DEC-E9-5: tests that need several areas' test support go to the root app's integration tests at E12
  (CLAUDE.md: tests driving several layers live there), not Workspace.

## DEC-E10-1: Commanding.Application starts the area's supervisor; Control.Supervisor has no child left
- `Commanding.Application` starts `Commanding.ApplicationSupervisor` > `Commanding.Supervisor` (the former `Control.CommandingSupervisor`) from `Commanding.Composition.from_application/0`, the pattern of Contacts (DEC-E7-1). `Commanding.Composition` (was `Commanding.Supervisor.Composition`) and `Commanding.ProcessNamespace` (was `Commanding.Queue.ProcessNamespace`, already holding the two consumer names) are features of their own (`moves-2-supervision.txt`).
- `Control.Supervisor` keeps its name (it is Fleet's `root_supervisor`, which dozens of tests and the drain name) and starts nothing; E12 deletes it with `Control.Application`. Start order is unchanged (Fleet, Data connections, Ground network, Contacts, Commanding, then recovery under the root): the Commanding app is a dependency of the Control app, so it starts first. `RootComposition.drain_order/1` stops `{Commanding.Application.supervisor_name(), Commanding.Supervisor}` where it stopped Control's root.
- The drain no longer reads `fleet.process_namespace.root_supervisor`; the pattern clause matches the struct only.
- Consequence: tests that start the commanding processes start `Commanding.Supervisor` themselves (`root_lifecycle_test`, with an id of its own, like Contacts).

## DEC-E10-2: config keys of Commanding
- `:cadence_commanding` (area `layer.exs`): `command_dispatcher`, `command_verifier_scheduler` (from `:cadence_control`), `command_group_bounds` (from `:cadence_control`, a deployment override), `command_preflight_contact_pages` (from `:cadence_reads`) and `command_group_fleet_reach_threshold` (from `:cadence_management`; the X0 table omits it). The area's `test.exs` keeps both processes disabled.
- The area's `layer.exs` also registers `config :cadence_mission_runtime, :runtime_activity_outcomes` (a port Commanding implements, as Telemetry's `layer.exs` does for Fleet's); the root block names it again and `root_config_environments_test` pins it. The root block keeps what names a downstream area: the runtime plug-in list, `pass_contributions` (Commanding's contribution first, then Contact planning's), participants, attention sources and actors; the new pin test checks Commanding's sources, actor and dispatcher settings in dev and prod.
- Reads' `layer.exs` still names `Commanding.CommandObservables.CommandQueueDepth` (an observable kind) and `Commanding.AuditSources.CommandEvents` (E11 moves those lists with Workspace).

## DEC-E10-3: Commanding's test support and which tests it holds
- Support modules now in `apps/cadence_commanding/test/support/commanding/`: the seven command fixtures (`CommandAuthoringFixtures`, `CommandMemberFixtures`, `CommandReviewFixtures`, `ExactCommandAuthoringFixtures`, `GroupReleaseFixtures`, `CommandGroupFixtures`, `CommandHistoryFixtures`), `DataLinkResolverFixtures` (renamed from `Cadence.Reads.Dashboards.DataLinkResolverFixtures`, `moves-3-fixtures.txt`: it needs the command queue and its `Reads` prefix forced the home) and `ControlRuntimeTestSupport` (it needs Fleet, Contacts and Telemetry's `RuntimeCase` support, and Commanding is the first area that sees all three; the `planes:home control` pin is gone). Control, Reads, Web and the root use them through the dependency.
- Tests: 49 test files from Control, Reads, Data and Management live in the app besides the 48 the tool moved (the checker, with the support modules now visible, put every test that used a command fixture or the commanding modules there), among them the gateway engine tests DEC-E1-6 parked (`cop1_checkpoint_test`, `definition_registry_test`, `plugins_test`; the first two keep their module names) and four plane tests. `plugins_test` names a `Cadence.MissionRuntime.NoSuchPlugin` instead of a Data one. `definition_registry_test` is pinned `commanding` (it needs the plug-ins this app's test config registers). Data keeps its boot test and one more; `plane_test/data` and `plane_test/control` are gone (their `@area_apps` lists are empty).
- Three Control tests keep a `planes:home control` pin with a new reason (they need `ControlRuntimeTestSupport` through Telemetry's `RuntimeCase` for something Control alone sees until E12) and `c1_names_470_test` goes back to Reads with a pin (it needs the Management settings history and the command history).
- Consequence: `check_test_homes` is 0 in commanding, control, reads, management, data, telemetry and the root. The pinned Contacts tests of DEC-ORCH-27 could now compile in Commanding (it sees Contacts, Telemetry and the support) but are Contacts tests; they stay for E12's integration home (DEC-ORCH-29).

## DEC-E10-4: audit sources and names
- `Reads.OrganizationAudit.CommandEvents` and `CommandLines` are `Commanding.AuditSources.CommandEvents` and `CommandLines` (DEC-ORCH-25), the registration stays in Reads' list. Area map: `Commanding.Application` and `Commanding.AuditSources` added, `Commanding.Composition` and `ProcessNamespace` features of their own; `commanding` is in `strict_areas`.
- Two checker unit tests that spell synthetic `Cadence.Control.Commanding...` names (`dependency_boundary_test`, `layer_test`) were restored after the tool rewrote them.

## DEC-ORCH-30: E10 review
- DEC-E10-1..4 are accepted. `Control.Supervisor` is empty but kept as Fleet's root supervisor
  name until E12. The pinned multi-area tests (3+42+25 in Control, 8+1 in Reads) go to the root
  integration tests at E12.

## DEC-E11a-1: what E11a moved beyond the four features, and the checker's call rule
- The dashboards family is `DashboardDefinitions` (from `Management.Dashboards`), `Dashboards`, `OperationalEvidence`, `OperationalIntervals` (the X0 table lists it as E11a although the node text names four) and `SourceTelemetry`, plus `MissionEvents` (E11b in the table): `Dashboards.DataLinkResolver.EventTargets` and `OperationalEvidence` call `MissionEvents.Projection`, and the app is below Reads, so a Reads module cannot stay behind them. `MissionEvents` has no Reads dependency (6 files, 1 test). The moves are `areas/scripts/E11a/moves.txt` (6 rules, 340 modules, 324 files, 458 files rewritten).
- `Mix.Tasks.Cadence.Dashboards.Validate` moved from `cadence_management` to the new app (it only calls `DashboardDefinitions`); the test fixtures `test/fixtures/dashboards` (31 JSON documents) moved with it, and the dashboard test support and `Reads.TestPorts` (now `Workspace.TestPorts`, owner of the logical sources) from Reads, `OperationalEventsFixtures` from Management.
- The checker's call-write rule (`reads_write`, "a Reads file calls a write function of a module it depends on") flagged 7 calls once the engine's own modules were `:area` layer modules (`ExecutionMonitoring.record_result`, `SourceCircuitBreaker.record_success`, `MissionEvents.Projection.persist_entries` ...): they were Reads to Reads before. A read-role target is Reads' own state (a projection, a cache, a breaker), so `call_write_findings` now skips read-role targets, as `schema_write_findings` already did. Calls into a plane or a non-read area feature are checked as before.
- Consequence: after E11b nothing in Reads is a plane module, and the same rule covers Workspace's read features calling each other.

## DEC-E11a-2: no application yet; `Dashboards.Supervisor` takes explicit options; tests that need Reads' processes are pinned
- `cadence_workspace` has no `mod:`. The dashboards' processes (`RuntimeCache`, `SourceCircuitBreaker`, `RuntimeFactConsumer`) are all in this half, but their supervisor is built from `Reads.Composition` (E11b: it also holds the projection consumers and the mission-health sampler, and `RootComposition`'s `workspace` field is that struct). Starting them from Workspace would split that struct and the root's two-instance lifecycle test now, for no benefit before E11b.
- `Workspace.Dashboards.Supervisor` no longer reads a `Reads.Composition` (the app is below Reads): it takes `:name`, `:runtime` (the `RuntimeComposition`), `:event_bus` and `:fact_consumer_opts`, and `Reads.Composition.dashboards_supervisor_opts/1` builds them from the same fields as before. `Reads.Application` starts it with those options; children, order and names are unchanged. E11b moves the composition and the application and deletes the helper.
- Eight test files stay in Reads with `planes:home reads` and a reason, because the processes they need are still Reads': `document_store_test`, `current_versions_test`, `observation_identity_states_test`, `data_sources_default_cache_compatibility_test` (the cache and the invalidation consumer), `mission_events_runtime_test`, `data_link_resolver_operational_events_test`, `data_link_resolver_recovery_test` (the Reads fact consumers that project mission events), `data_source_writes_test` (the switch guard, `Control.PlatformBindings`). E11b unpins and moves them.

## DEC-E11a-3: config keys of Workspace (first half) and the root project's name
- `:cadence_workspace` (area `layer.exs`): `job_handlers` (`mission_event_rebuild`; `RootComposition`'s list of apps names `:cadence_workspace` in place of `:cadence_reads`), `data_source_adapters` (the four logical sources and Telemetry's probe; the root's `ExtensionCatalog` reads it by `compile_env`), `operational_observable_kinds` (the ten kinds of five areas), `dashboard_source_circuit_breaker`, `dashboard_source_execution`, `dashboard_source_readiness_policy`, `dashboard_runtime_cache`, `dashboard_runtime_invalidation`. It names only areas below it, so they stay in the area's file and the root's chain imports it; `root_config_environments_test` pins them in dev and prod (BUG-X0-1). Still `:cadence_reads` (E11b): `organization_audit_sources`, `organization_audit_ttl_ms`, `organization_audit_overlap_ms`; `settings_sections` is `:cadence_management`.
- Test config: the Workspace `test.exs` is the sum of the areas below it plus the dashboards' (vocabulary list, `Workspace.TestPorts`, circuit breaker off). Management's and Control's test vocabulary lists no longer name `DashboardDefinitions` (they cannot compile it); Reads' test config lists the vocabularies itself.
- The root Mix project was `app: :cadence_workspace` (module `CadenceWorkspace.MixProject`), which is the name X0 gave the area app, and the `workspace` tool refuses two projects of one name. The root project is now `CadenceMonorepo.MixProject`, `app: :cadence_monorepo` (nothing referred to the old name).

## DEC-E11a-4: `ObservableIntervals`' flight-named functions stay in Platform
- `connection_state_intervals/2,3` and `link_rf_state_intervals/2,3` are used by Ground network's observable snapshots and by `Workspace.OperationalEvidence`, over one event stream whose payload keys (`ground_station_id`, `link_id`, `transport_id`) are filters of the generic observable state events. Moving them into Ground network would make Workspace call Ground network for evidence it already reads through the Platform event store, with no behaviour gain, and the charter question (is a state interval a Platform concept) is not E11a's. Kept as DEC-D1-6 left them; the follow-up stays with the Platform charter.

## DEC-ORCH-31: E11a review
- DEC-E11a-1..4 are accepted. `reads_write` skips read-role targets (read code never writes). The
  root Mix project is `:cadence_monorepo`. The `ObservableIntervals` flight functions stay in
  Platform (two areas use them).

## DEC-E11b-1: which audit sources leave Reads, and which stay Workspace's
- `Reads.OrganizationAudit.RevisionEvents` (reads `Fleet.ChangeSets`) and `ModelEvents` (reads the Fleet mission model approval revision rows with `Models.Catalog` and `MissionModels`, so it needs Fleet) are `Fleet.AuditSources.RevisionEvents` and `Fleet.AuditSources.ModelEvents` (`areas/scripts/E11b/moves.txt`; new map feature `Fleet.AuditSources`, `{:fleet, :read}`). Models cannot host `ModelEvents` because Models does not see Fleet. No Mission runtime source was left in Reads.
- The other five stay `Workspace.OrganizationAudit.*`: `SettingsEvents` (reads `Platform.ScopedSettings`), `AccessEvents`, `AccountEvents` (read `Platform.Accounts`), `PlatformEvents` (reads `Workspace.Administration.PlatformAudit`), `DashboardEvents` and `DashboardConfigEvents` (Workspace's own dashboards). They read only Platform and Workspace records; Platform hosts no audit and the console audit is where they are shown.
- `:organization_audit_sources` keeps its 15 positions (merge order unchanged) and is now `config :cadence_workspace` in the area's `layer.exs`: every module it names is below Workspace. `organization_audit_ttl_ms` and `organization_audit_overlap_ms` are `:cadence_workspace` too. The root's `root_config_environments_test` pins the list in dev and prod.

## DEC-E11b-2: Workspace application, composition, `settings_sections`
- `Cadence.Workspace.Application` (from `Reads.Application`) is the app's `mod:`; the supervisor is named `Cadence.Workspace.ApplicationSupervisor` (was `Cadence.Reads.ApplicationSupervisor`); children, order (`Workspace.Supervisor`, then `Workspace.Dashboards.Supervisor`) and their names are unchanged. `Composition.dashboards_supervisor_opts/1` is gone: the application builds the options from the same composition fields in a private function. `cadence_reads` has no `mod:` and no config file of its own left (`layer.exs` deleted); it is a test-only shell until E12.
- `settings_sections` moves from `:cadence_management` to `:cadence_workspace` (X0 section 7); `root_config_environments_test` pins it.
- The checker's compiled-graph loader no longer refuses a plane app with no production source left (it required one file): an app with an empty `lib` and an empty manifest passes, a stale or partial manifest still fails. `cadence_reads` is the first such app.

## DEC-E11b-3: tests homed, registrations that follow the moved modules
- The 8 tests E11a pinned are unpinned and moved into the Workspace app (the cache, the invalidation consumer, the fact consumers and the switch guard are Workspace's now), with 27 other Reads tests the checker now places in Workspace (`organization_audit_*`, `fleet_status_*`, the `Contacts`/`Fleet`/`Management`-named cases that read the Workspace screens) and the no-start `FactConsumersTest` (`plane_test/workspace`, listed in the root `@area_apps`). Their folder names (`test/cadence/workspace/control/...`) follow the old paths, as in E11a. Workspace's test config now names the root's full attention list (the moved cases need the contacts and fleet sources).
- Reads keeps 17 test files: 15 pinned (`planes:home reads`) multi-area tests (`plane_supervision_test` among them), one test that needs only Reads and the new `BootTest` that asserts Reads starts nothing; E12 moves them to the root integration tests. `plane_supervision_test` (restarts Control's and Workspace's supervisors) is pinned too.
- `config :cadence_data_connections, :switch_guard, Workspace.PlatformBindings` moved from Control's `layer.exs` to the root's composition block (it names a higher area), and to Workspace's `test.exs`; the root pin test already covered it.

## DEC-ORCH-32: E11b review
- DEC-E11b-1 and -2 are accepted: `Fleet.AuditSources` holds revision and model events; Workspace's
  application supervisor is renamed; the `compiled_graph` tolerance for an empty plane app is
  temporary (E12 or AZ removes it).
- Left for E12: management (1 mix task, 6 tests, TestPorts); control (application, empty supervisor,
  2 mix tasks, 79 pinned multi-area tests, 2 support modules); data (1 mix task, boot test); Reads
  (17 tests).

## DEC-E12-1: where the plane apps' tests went
- Context: `check_test_homes` unpinned said 73 of the 79 pinned Control tests "need" one area (fleet, telemetry, contacts, ...), but it cannot see an atom passed as `support:`. 73 of the 82 moved tests run on Telemetry's runtime case with Commanding's `RunningMissionsTestSupport`, which needs Contacts and Telemetry together.
- Choice: the tests that use `RunningMissionsTestSupport` (and the questdb and ingest ones with their `QuestDBCase` and `TCPContactFixture`, now `apps/cadence/test/support/root/`) are root integration tests under `apps/cadence/test/cadence/root/integration/<area>/...`, pinned `# planes:home root` with the reason in the file (DEC-ORCH-27, -29). The plane-only ones went to the lowest app: `schema_triggers_test` to Platform, `generation_observers_test` to Telemetry, the Contacts plane test to `plane_test/contacts` (listed in the root `@area_apps`). The four Management-named change-set tests went to Ground network, not Fleet: they stage a ground station kind that only Ground network's `layer.exs` registers (Management's config chain imported it; Fleet's does not). `probe_scheduler_test` (Data connections, moved there by E5) went to Workspace: it probes through Workspace's `DashboardSourceTestAdapter`, named by an atom, and failed 5 tests in its old home.
- Boot tests of the four apps are deleted with them; the not-running assertions that named `Cadence.Control.Supervisor` name `Cadence.Fleet.Supervisor` in apps that sit below Fleet and drop it elsewhere.
- Consequence: `check_test_homes` is 0 in every app (105 root files carry the pin). `Cadence.ControlRuntimeTestSupport` is `Cadence.RunningMissionsTestSupport` (it stays in Commanding, pinned there: the checker misses its call into Telemetry's support). Test modules named `Cadence.<Management|Control|Data|Reads>.*` carry their app's area namespace (`Cadence.Integration.*` in the root).

## DEC-E12-2: homes of the four Mix tasks
- `cadence.config.framing_drift` is in Ground network, not Fleet: it calls `GroundNetwork.Comms`, which Fleet cannot see. `cadence.data_sources.managed_questdb_provision` is in Data connections, `cadence.repairs.backfill_pairing` in Contact planning (it calls `Planner`), `cadence.profile` in the Mission runtime (it calls `MissionRuntime.Ingress` and Platform only). Task names are unchanged. `check_test_homes`' task table says the same.

## DEC-E12-3: no Control root; Fleet's `root_supervisor` is Fleet's own supervisor
- `Control.Application` and `Control.Supervisor` (empty since E10) are deleted. `Fleet.ProcessNamespace.default/0` names `root_supervisor: Cadence.Fleet.Supervisor`, `registry: Cadence.Fleet.Registry`, `mission_supervisor: Cadence.Fleet.MissionSupervisor`, and `Fleet.Supervisor.start_link/1` registers under the composition's `root_supervisor` unless `name:` says otherwise (it was `Cadence.Fleet.Supervisor` for every namespace), so a namespaced Fleet tree is found under its own root name as the Control root was. Start and drain order are unchanged. The tests that started an empty `Control.Supervisor` no longer do.

## DEC-E12-4: config namespaces that named a dissolved app
- `config :cadence_management` keys read by Contact planning (`template_fan_out_limit`, `fleet_planning_requirements`, `provider_confirmation_window_ms`) are `:cadence_contact_planning`. `spacecraft_archive_listeners` was set only by Management's `layer.exs`; it is in the root's composition block (the root pin test already named it). The effective config of every project, dumped before and after (`Config.Reader` on each `config.exs`, test, dev and prod), differs only in key order and the removed `reloadable_apps` entries.

## DEC-E12-5: what stays of the plane vocabulary
- The checker keeps its plane vocabulary (`Layer` planes, `:wiring` and `:dissolve` in `AreaMap`, the synthetic `Cadence.Control.*` names of its unit tests); the area map has no plane key left. AZ removes it with the strict flip. Prose in module docs and comments that cite `Control.*` or `Management.*` names was not rewritten (the DOC node), and two string identities keep their old text on purpose (`Cadence.Control.Activations.ExecutionLock` advisory lock key, `Cadence.Control.Contacts` as a fact producer label).

## DEC-ORCH-33: E12 review
- DEC-E12-1..5 are accepted. The four plane apps are deleted. Multi-area tests are in root
  integration. `framing_drift` is in Ground network. Fleet owns its root supervisor names.
- AZ removes the checker's plane vocabulary. DOC fixes the stale prose.

## DEC-DB-1: baselines live in each area's app; a test database is the area's stack
- Context: X0 5.8 option B kept every baseline in Platform so each app's test database was the full one, and said DB restores the stacks.
- Choice: `apps/cadence_<area>/priv/repo/<area>/{baseline.sql,migrations/<version>_<area>_baseline.exs}` for the eleven areas that own tables (Attention has none). `Repo.migration_paths/0` walks the areas in baseline order and takes the `priv/repo/<area>/migrations` of every area app that is on the code path (`:code.priv_dir/1` answers an error for an app that is not), so a run of one app migrates that app's area and the areas it depends on, and a release, the root, web and the simulator migrate all eleven. `cadence_test_<app>_<p>` (already per app since X1) is therefore the stack; the full database stays `cadence_test_full_<p>`. `verify_baselines.sh` step D migrates each area's stack alone (computed from `apps/*/mix.exs`) and fails if a baseline names a table outside its stack.
- Consequence: a test of an area cannot touch a table of an area it does not depend on. Eleven app suites ran from dropped databases with one failure (a stale qualifier in a test) and one test moved: `schema_triggers_test` (it counts the trigger functions of every schema) is a root test again (`apps/cadence/test/cadence/root/platform/persistence/`), which DEC-E12-1 had put in Platform.

## DEC-DB-2: foreign keys that point at a later area are added by the later area's baseline
- Context: two pairs of tables reference each other's area in both directions: `contacts.provider_reservations` -> `contact_planning` (plan version, requirement version, opportunity snapshot; 3 keys) while `contact_planning.contact_plan_execution_items` -> `contacts.provider_reservations`; and `models.mission_model_authored_versions` -> `fleet` (change set, revision; 2 keys) while `fleet.mission_model_decisions` -> `models`. A per-area baseline cannot hold both.
- Options: drop the five keys (changes the error results the code maps from them: `authored_version_revision_unknown`, the reservation changesets' `foreign_key_constraint`s); move the tables (they belong to their features); add the key in the baseline of the later area.
- Choice: `generate_baselines.sh` takes every key whose referenced schema is later in the baseline order (platform, mission_runtime, models, fleet, data_connections, ground_network, contacts, contact_planning, telemetry, commanding, workspace) out of the earlier area's dump and appends it, as `ALTER TABLE ONLY ... ADD CONSTRAINT`, to the later area's baseline under a "Foreign keys of earlier areas' tables onto this area's tables" heading. The full database has every key, and the same names, as before. The earlier area's stack has none of them, which cannot matter: it has no later-area rows to refer to. `cadence_authored_version_applied` (Models' trigger function) names `fleet.mission_config_change_sets` in its body, resolved at fire time, so inserting an authored version needs Fleet's schema (all its tests are in Fleet, Commanding and the root).

## DEC-DB-3: schemas, functions, versions
- Eleven schemas: `platform`, `mission_runtime`, `models`, `fleet`, `data_connections`, `ground_network`, `contacts`, `contact_planning`, `telemetry`, `commanding`, `workspace` (220 tables and the two fleet directory views). The table's area is the area of its schema module's namespace (`scripts/db/schema_map.tsv`, with the schema the table had before); Attention owns no table.
- The four platform trigger functions stay in `platform`; the nine of `management` move to the area of the tables whose triggers call them (`scripts/db/function_map.tsv`): Models 6 (packet definitions, composition, withdrawn revision, authored version), Fleet 2 (binding sets), Ground network 1 (delivery credentials). The directory views are in `fleet`. The S5b table migration (`20261217000801`) and the S6 views migration (`20261217000901`) are folded into the baselines and deleted.
- Baseline versions are `20261217003801..11` in baseline order (the DB node's range); the platform baseline refuses a database that still has the per-layer schemas, as it refuses the pre-squash `public` one. The CI migration-version step now takes `20261217003811` as the last baseline.
- `generate_baselines.sh` derives from the per-layer tree at `OLD_REF` (`e26296bab`, areas/integration at E12), the way ADR-025's DB node derived from the pre-squash tree; a later baseline change is a hand edit of `baseline.sql` and a re-run of `verify_baselines.sh`, or a new migration beside the baseline.

## DEC-DB-4: the cross-schema read rule, and the sixteen findings it found
- Rule (`SqlTables`, `DependencyBoundary`): a file whose feature is in the area map names only tables of its own area's schema, Platform's and the fleet directory's views, in SQL strings and string sources (any role, read or write), and a read-role feature may reference only schema modules of its own area, Platform's and the directory's (`:schema_internal`). `:schema_prefix` is the schema map's per-area schema. The old "a read-role feature may read any table" exemption is gone. Before the fixes the check reported 9 schema-internal and 7 raw-SQL findings; after, 0 everywhere.
- Fixes, none with a join given up (each was a single-area statement): the query moved to the owner and the caller calls its top module. Fleet's `MissionModelApprovals.RevisionRows` and `SpacecraftViews.ConfigurationCatalogs` read only Models' tables: moved with the move tool to `Models.ApprovalRows` and `Models.CatalogChoices` (`areas/scripts/DB/moves.txt`). `Commanding.UplinkPasses` read only Contacts' tables: `Contacts.UplinkPasses`. New owner functions: `MissionRecords.transport_action_requests/4` and `transport_capability_records/3` (over `Engine.TransportRecords`), `Telemetry.Query.sample_evidence/3` (over `SampleRecords`), `ProtocolAnomalies.relay_refusals/3`, `Replay.run_label/3`, `PacketDefinitions.packet_name/4`; the same SQL, now over the owners' row schemas. Ground network's ephemeris pairs read the source endpoint's reference from `fleet.fleet_source_endpoint_directory` (`id` for `source_endpoint_id`), in the same statement.

## DEC-ORCH-34: DB review
- DEC-DB-1..4 are accepted: 11 area schemas (Attention has no tables), stacked test databases, and
  per-area baselines `20261217003801..11`.
- Residual coupling, kept on purpose and recorded as a follow-up: five foreign keys point from an
  earlier area to a later one (`contacts.provider_reservations` → contact_planning ×3,
  `models.mission_model_authored_versions` → fleet ×2). The later area's baseline adds them. Removing
  them is a design change for a future node.
- X2 merges `areas/integration` without squashing, so DB's `OLD_REF` stays reachable.

## DEC-WB-1: Console modules are grouped by area by the console feature they serve
- Context: ADR-026 §7 groups the web by area. Every `CadenceWeb.Console.*` controller, JSON view, params
  module, channel and test module moved to `CadenceWeb.Console.<Area>.*` (files under
  `lib/cadence_web/console/<area>/`, the path the move tool derives from the name; the old
  `controllers/console` and `channels/console` folders are gone). Routes, paths, JSON shapes, plugs and
  pipelines are unchanged.
- Rule: the area of the console feature (reads.md §4), else the area of the module the controller
  calls. Ambiguous cases, decided:
  - `ActionQueueController`, `AttentionController` (and their tests): Attention, the area that owns
    "what needs an operator" (the lead's brief said Workspace; the Attention area exists).
  - `CatalogController`, `CatalogImportController`: Models (reads.md lists "catalog" under Fleet, the
    code calls `Cadence.Models`).
  - `MissionModelRevisionController`: Fleet (it calls `Fleet.MissionModelApprovals`, `ModelPromotion`).
  - `ReadinessController`, `ProfileController`, `ProfileDetailController`: Fleet (console feature),
    though the reads live in Workspace today.
  - `SourceTelemetryController`: Telemetry (feature). `TelemetrySampleController`,
    `SpacecraftPassesController`: Workspace (Investigate).
  - `SettingsController`: Platform (feature "settings"). `MissionController`: Platform.
  - `DevIngestController`: Fleet (it calls `Fleet.Ingress`).
  - `ProtocolAnomalyController`: Telemetry (feature "protocol").
  - `MissionChannel`, `DashboardChannel`: Workspace; `SpacecraftChannel`, `ConfigLive`, `FleetPush`,
    `FleetSource`: Fleet; `CommandGroupChannel`: Commanding.
- Stays at `CadenceWeb.Console.*` (edge infrastructure, not one area's): `SPAController`,
  `NotFoundController`, `Access`, `ServiceAccess`, `Capabilities`, `ChannelAccess`, `Problem`, `Shell`,
  `WireValue`, `WindowParams`, `WindowPageParams`, `DevIngestRoutes`, `Plugs.*`; and `CadenceWeb.API.*`,
  `HealthController`, `ConsoleSocket`.
- Consequence for downstream: DOC may cite the new names; `scripts/refactor/move.exs` replays the
  manifest `areas/scripts/WB/moves.txt`, but the router's bare controller aliases and
  `DevIngestRoutes`' quoted route lines are hand edits (see `areas/nodes/WB.md`).

## DEC-ORCH-35: WB review
- DEC-WB-1 is accepted: web console modules are `CadenceWeb.Console.<Area>.*` under
  `lib/cadence_web/console/<area>/`; the attention and action-queue controllers are in Attention;
  the catalog controllers in Models. The routes are identical (347, empty diff).

## DEC-CI-1: `test.planes` keeps its name; CI keeps two partitioned core jobs
- Context: the per-area aliases `test.<area>` already come from `@area_apps` (X1). `test.planes` runs
  every area app's boot test and its no-start (`plane_test/<area>/`) files. The folders, the
  `CADENCE_TEST_PLANE` variable and nine `test_helper.exs` files still use the plane words.
- Options: rename to `test.boot`/`test.nostart` (touches mix.exs, CI, CLAUDE.md, docs, nine helpers);
  keep. Per-app jobs; grouped jobs.
- Choice: keep `test.planes` (planes remain the ADR-026 roles, and the no-start suites are about them).
  Measured locally with compile, one partition: workspace 76 s, platform 48, commanding 45, contact
  planning 33, telemetry 33, mission runtime 32, contacts 30, fleet 23, ground network 18, data
  connections 9, attention 7, models 6; about six minutes for all twelve. `test-core` therefore stays
  one job in two partitions (each job pays ~2.5 min of setup), with a step per app that runs even if
  an earlier one failed. If it passes ~15 minutes, split workspace, commanding and telemetry out.
- Selective CI by area is deferred: a per-app path filter needs the dependency closure of each app
  (Platform and Mission runtime reach all), and the existing `backend` filter already skips docs and
  console-only changes.

## DEC-CI-2: test homes run in CI and the gate; four ground-network tests are pinned
- `check_test_homes` was in no workflow. It now runs in the `quality` job and in `scripts/gate backend`
  for the root and every area app with a `test/` directory (web and simulator hold no home folders).
- It found four `too_high` ground-network tests (`needs fleet`, they stage a ground station kind that
  only Ground network's config registers). They carry `# planes:home ground_network`; the reason was
  already in their first comment line.

## DEC-ORCH-36: CI review
- DEC-CI-1 and -2 are accepted: `test.planes` keeps its name (planes remain roles), and selective CI
  per area is deferred. The test-home check runs in CI and the gate. DOC updates CLAUDE.md and
  `docs/ci/plan.md` for the area aliases.

## DEC-AZ-1: strict areas are the only mode; the ratchet and `--areas-strict` are gone
- Context: DEC-BS-1 kept the checker; every area was on the strict ratchet by E11b.
- Choice: cross-area edges, role edges, area cycles and unmapped features always fail (`Areas.blocking/1`). The `--areas-strict` switch, `area_policy.exs`, `AreaMap.strict_areas/1` and the pending-targets line are deleted. `scripts/gate` also requires every count on the `Architecture areas:` line to be zero. The only informational output is the `Architecture sibling-internal references` line and its `info:` rows (DEC-AZ-4).
- Consequence: a new feature needs its `{area, role}` map entry in the same commit, as before; there is no way to defer a finding.

## DEC-AZ-2: the surface rule applies between areas; plug-ins are the only exemption
- Context: the rule was cross-layer only, so two areas reaching each other's internals were invisible once the layers became areas.
- Choice: an edge into a feature of another area (or Platform, or from the console) must end at the feature's top module or `Contracts`. The console keeps its access to read-role features' modules (the screen queries); an area does not. The Mission runtime's internals are open to `Cadence.<Area>.<Feature>.Runtime.*` only: DEC-E1-3's runtime-role exemption is removed. DEC-ORCH-3's `Cadence.<Area>.Runtime.*` pattern was not adopted: the plug-ins the code has (E1-E10) are all `<Feature>.Runtime.*`, and the checker already matched it.
- Findings (20) fixed with the move tool and three small splits, no wrapper: `Commanding.Uplink`'s runtime half is `Uplink.Runtime.Transmission` (admit, transmit, prepared sends; `Uplink` keeps `encode/2`); `Telemetry.Storage.Storage`'s no-runtime finishing is `Storage.Runtime.PluginSinks`; `Storage.Handlers.*` is `Storage.Runtime.Handlers.*` and `Storage.RuntimeHealth` is `Storage.Runtime.Health`; the helpers other areas read became one-module features or Contracts: `Models.CatalogRequesters`, `Models.CatalogRevisionBase`, `Fleet.ActiveModelBasis` (was `.ActiveBasis`), `Fleet.AppStatus.Contracts.Status`, `Fleet.ApplicationViews.Contracts.StatusProvider`, `Contacts.ReservationContactSummary`, `Telemetry.TelemetryDecomConfigs`, `MissionRuntime.ProtocolAnomalyNames` (`areas/scripts/AZ/moves.txt`).
- Consequence: the config key of `StatusProvider` and the config values are unchanged; only the behaviour's module name moved.

## DEC-AZ-3: inside one area a statement of any role reads all the area's tables
- Choice: `SqlTables`: a file may read (and join) the tables of every feature of its own area; a write verb on another feature's table is still a finding unless both are read-role. The `read_referenced` role rule applies only across areas. Cross-schema reads stay findings (DB).
- Deleted (DEC-E6b-2, DEC-E9-4), each replaced by a direct call, with its `layer.exs` line, its root-config pin and its `Contracts` behaviour: `GroundNetwork.Ephemeris.Contracts.Pairs` (`Ephemeris.buckets/pending/bound_pairs` wrappers go; `EphemerisUploads` and the tests call `EphemerisViews.Pairs`), `ProviderDeliveryCredentials.Contracts.Generations` (`ProviderDeliveryCredentials.generations/5` goes; `DeliveryListeners` and `Comms` call `ProviderDeliveryGenerations`), `Telemetry.DerivedPointIds` (the two kinds call the new `PointCatalog.point_ids/2`). The other in-area-looking config keys (`withdrawn_decisions`, `approval_tightening`, `application_*`, `questdb_schema`, ...) have their implementation in another area and stay.
- Consequence: same statements, same round trips; only the indirection through config is gone.

## DEC-AZ-4: sibling-internal references are counted, not blocking
- Choice: `Areas` finding kind `:sibling_internal`: a reference from one feature to a module of another feature of the same area that is neither its top module nor under `Contracts`, one row per (source feature, sink feature), printed as `info:` and summed on `Architecture sibling-internal references (informational): N file edges in M feature pairs.` At the end of AZ: 482 and 200.
- Consequence: a later pass can lower it by promoting what siblings share to a top module or `Contracts`; nothing fails on it.

## DEC-AZ-5: the plane vocabulary is out of the checker
- Choice: `Layer` knows `:platform`, `:area`, `:web`, `:library` and `:composition` (the `Cadence.Management|Control|Data|Reads` prefixes classify nothing; such a module is unclassified); `AreaMap` entries are `{area, role}` only (no target, no `:wiring`, no `:dissolve`); `read?` comes from the area map alone; `runtime_features` is no checker option. The unit tests use real area namespaces. `LibraryPurity` forbids library modules in the `Cadence.Platform` namespace only. The move tool still understands three-element entries (it is a script, not the checker).

## DEC-ORCH-37: AZ review
- DEC-AZ-1..5 are accepted. Strict areas are the only mode, the surface rule applies across areas,
  plug-ins are `<Feature>.Runtime.*`, same-area joins are allowed in any role, the three in-area
  ports are deleted, the plane vocabulary is gone, and sibling rows print only with `--siblings`.
- Follow-up: the config-inversion check should require the behaviour in the reader's area or
  upstream.

## DEC-ORCH-38: MS2 result
- `GATE_ALL_TESTS=1 scripts/gate all`: all 52 steps passed.
- Every project's full suite passed, from fresh test databases:
  - attention 19, commanding 458, contact_planning 339, contacts 341, data_connections 55,
    fleet 312, ground_network 359, mission_runtime 325, models 31, platform 372, simulator 217,
    telemetry 638, web 905, workspace 1188, root 557;
  - packages: boundary 6, capabilities 7, catalog 89, contributions 34, semantics 25, ccsds 295,
    sgp4 20, xtce 11.
- Area findings: 0 cross-area, 0 role, 0 cycles, 0 unmapped.
- Not run: `dev/stack reset` and the REST seeds (Docker/OrbStack was not running); CI; browser e2e;
  the scale workflow.

## Bugs found while building

Bugs found while executing [DAG.md](DAG.md) (format in [AGENT_GUIDE.md](AGENT_GUIDE.md)).

## BUG-S4-1: the action-queue request costs 127 queries before S4a and 112 after, above the 50-per-request budget
- Node / area: S4a / attention (the Now queue, `GET /api/v1/missions/:id/action-queue`)
- Symptom: on an empty mission with read models seeded, the request runs 127 Repo queries before S4a and 112 after
  (harness: a Repo telemetry counter around the request, `apps/cadence_web/test/cadence_web/console/attention_query_cost_test.exs`).
  `Attention.load` alone went 52 -> 38 (the per-load counts pass is gone; a load derives its counts from the issues);
  `Attention.counts` stays 24 and `GET /counts` 50. The count is fixed per source, not per spacecraft, but it is above
  the 50-per-request budget, so the ADR-026 section 5 trigger for an Attention projection is met.
- Suspected cause: each of the 19 sources reads on its own (items and resolutions are two passes), plus the queue's
  own six builders (fleet, alarms, commands, readiness, contacts, change sets). No projection is built in S4 by decision.
- S4b: the queue kinds became sources too; `GET /action-queue` stays at 112 queries (before S4b 112, after 112: the
  same reads, now shared under one memo; `Attention.load` is now the whole queue at 103, +9 for the members the request
  names). Still above the budget; the fix is the Attention projection, not built.
- Files: `apps/cadence_platform/lib/cadence/platform/attention.ex`, the `Reads.*Attention` sources and the
  `Reads.*.QueueSource` modules
- Status: open

## BUG-MS1-1: unboxed race-test cleanup broke on S6's directory views, leaking a committed fixture
- Node: MS1, found in the control suite. 19 failures: every later test creating a listen transport on
  127.0.0.1:5100 got `listen_endpoint_claimed`.
- Cause: `ProjectionRaceTest` (unboxed) deletes its committed fixture from every relation with an
  `organization_id` column. Postgres passes a DELETE on the S6 views through to `mission_spacecraft`
  before `contact_requirement_versions`, so the cleanup hit a foreign key and left the fixture
  committed. Listen claims span every organization, so the leaked transport claimed the port for
  everyone.
- Fix (BF-1): the cleanup lists base tables only.
- Status: fixed.

## BUG-MS1-2: S5b's audit table identity columns lacked bytewise collation
- Node: MS1, root `IdentityTextCollationTest`.
- Fix (BF-1): `collation: "C"` on `organization_id`, `entry_key`, `entry_id` and `scope_mission_id`
  in the S5b migration.
- Status: fixed.

## BUG-X0-1 (orchestrator fix BF-2): booking-outcome listener registered only in tests
- `config :cadence_control, :booking_outcome_listeners` was set only in Control's `test.exs`, so in
  dev and prod a settled or lost booking never reached its plan (a regression from S2). The root test
  passed because the test env loads Control's test config.
- Fix: registered in the root `config/config.exs`, confirmed set in `MIX_ENV=dev`. Every other DEC-SP-4
  port was checked: all are set outside test config.
- Status: fixed (BF-2). X1 no longer needs to carry it.

## BUG-E4b-1: intermittent listen-port collision in ProviderStage3BoundaryTest
- Node: E4b, seen once in a full `cadence_control` run (1039/1040). It passes alone.
- Suspected cause: a fixed listen host/port shared with another test running at the same time.
- Status: open (watch at MS2).

## BUG-E12-1: a test restored the wrong config namespace
- Node / area: E12 / contacts. `profile_acceptor_runtime_test` put `:contact_settlement` under `:cadence_contacts` and restored it under `:cadence_control`, so `deadline_ms: 2_000` leaked into later tests of the run. Fixed in the moved test (restore under `:cadence_contacts`).
- Status: fixed.

## BUG-ORCH-E12: dissolved app dirs left behind locally broke the gate
- After E12 merged, the orchestrator worktree kept the untracked `deps/`, `_build/` and `tmp/` of the
  four deleted apps. The gate's `apps/*` loop found them and failed.
- Fix: delete the leftover dirs (local only; git never had them). Any other worktree created before
  E12 needs the same. CI is unaffected.
- Status: fixed locally.
