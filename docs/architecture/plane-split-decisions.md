# Plane split: decision log

Between 2026-12-12 and 2026-12-13 the codebase was split into three planes (Data, Management, Control)
plus Platform and Reads, each its own Mix app, with pure shared code in `packages/`; the design is
[ADR-025](../decisions/025-three-planes-platform-and-libraries.md). The split ran as a DAG of nodes
(P2, PF1, L2a, D1, C2, Z1, AP, AZ and so on), each logging its choices here.

The `DEC-<node>-<n>` ids below are cited from code comments and docs, so they stay stable. The log
is kept verbatim from the run, with these exceptions: paths of the run's scaffolding directory (per-node
`moves.txt` manifests, `config_keys.tsv` tables, node reports, `sealed_features.txt`, the landing
notes) are written without their old top directory, since that directory was deleted at the end of the
run (it is in git history), and the tools that live on were moved: the module move tool is
`scripts/refactor/move.exs`, the test-home check `scripts/architecture/check_test_homes.exs`, the
baseline tools `scripts/db/`, the pre-push gate `scripts/gate`. "Node reports" and "BUG-..." ids refer to
the run's records; the bugs still open are listed under "Open follow-ups" at the end.

DEC-ORCH-n entries are the orchestrator's.

## DEC-ORCH-1: Pure shared code goes to packages (user, 2026-12-12)
- 96 of the 98 files classified `shared` are pure (no Repo, processes, ETS or schemas) and are used by both management and data. They become pure packages under `packages/` (nodes L1, L2) instead of being assigned to one plane or to platform.

## DEC-ORCH-2: Nothing launches until the user says go (user, 2026-12-12)
- Other agents were still finishing work on the laptop.

## DEC-ORCH-3: Stage 2 and per-layer suites join the DAG (user, 2026-12-12)
- Added T1 (per-layer test aliases and boot isolation, before MS2) and stage 2: S0 design, DB per-layer Postgres schemas and squashed migrations, then the app extractions AP, AD, AM, AC, AR and the AZ wrap-up, ending at MS3.
- Stage 1 still ends at MS2, where the user may choose to land it before stage 2 starts.

## DEC-ORCH-4: Not in this run (user, 2026-12-12)
- Retiring one of the two limit systems (ground limits vs semantic monitoring): the user hasn't decided which survives. If it's picked up later, start with a design node that compares them.
- One binding-set storage form: the user prefers membership only (a compression refusal becomes a validation error), but it isn't scheduled here.
- The console lane (feature boundaries with 93 deep imports, the `now/` cycle, the three API files near 400 lines), the shared archive writer, and the ADR-016 rewrite.
- A node that touches these areas moves them as they are and doesn't redesign them.

## DEC-ORCH-5.1: The public-surface rule is enforced per sealed feature (orchestrator, 2026-12-12)
- `sealed_features.txt` lists `Layer.Feature` entries. A node that leaves a feature in its final shape adds it (AGENT_GUIDE, rule 3). Z1 widens the rule to every feature.

## DEC-ORCH-5.2: Each plane's own ProcessNamespace lives in that plane (orchestrator, 2026-12-12)
- `Data.ProcessNamespace` for runtime, `Control.ProcessNamespace` for control. The shared `Cadence.Platform.ProcessNamespace` stays in Platform; ADR-025's Platform list refers to the shared one only.

## DEC-ORCH-5.3: Composition MAP rows get real layers (orchestrator, 2026-12-12)
- A layer's supervisor or registry belongs to that layer; `Jobs.*` and `Platform.*` supervisors go to platform. Only `Application`, `ExtensionCatalog`, `Smoke.*`, Mix tasks and the root modules are composition. Edited in the P1 commit "Give composition and adapter MAP rows real layers".

## DEC-ORCH-5.4: The three adapter rows (orchestrator, 2026-12-12)
- `Contacts.KnownAtom` is control; `Management.DataSources.Writes` and `.PlatformBindings` are management. C2 and C7 may re-home them (and must edit the MAP row when they do).

## DEC-ORCH-5.5: A schema is internal to its feature (orchestrator, 2026-12-12)
- A module with `use Ecto.Schema` may not be referenced from another feature in any layer; Reads reading any schema is the one exception. It is namespace-derived, applies between two namespaced (moved) modules, and has no baseline. It replaces the legacy cross-context row-edge check at Z1.

## DEC-ORCH-5.6: The Reads write proxy (orchestrator, 2026-12-12)
- Clause-level: a foreign schema named together with a Repo write or `Ecto.Multi` call in one function clause. The gap (a write in another function than the changeset) is documented in `Cadence.Architecture.ReadsWrites`.

## DEC-ORCH-5.7: Baseline entries survive moves by module name (orchestrator, 2026-12-12)
- `wrong_way_baseline.tsv` is keyed by module names so P2's textual rewrite carries it along. `baseline_test.exs` proves an entry survives a plain textual rename.

## DEC-ORCH-5.8: "Namespace disagrees with MAP" is informational until Z1 (orchestrator, 2026-12-12)
- It is printed on the third summary line. A node must leave zero disagreements among its own MAP rows; Z1 makes the count a failure.

## DEC-ORCH-6.1: L1 split approved: 50 library files, 46 re-homed (orchestrator, 2026-12-12)
- DEC-ORCH-1's intent is code that more than one plane needs; single-plane files go to their plane. L2a must re-verify every re-homed file's users against the compiled graph on the post-PF1 tree and correct MAP before any move.

## DEC-ORCH-6.2: PF1 is untouched; L2a moves `Platform.Ids` (orchestrator, 2026-12-12)
- L2a moves `Platform.Ids` and the other `Platform.*` helpers of the boundary list into `cadence_boundary`. `JSONBoundary` goes to Platform in L2a.

## DEC-ORCH-6.3: ContentBasis and the duplicate Ids (orchestrator, 2026-12-12)
- L2a renames `Platform.ContentBasis` to `Cadence.Boundary.ContentBasis` and deletes `Catalog.Ids`.

## DEC-ORCH-6.4: Config reads live in ExtensionCatalog (orchestrator, 2026-12-12)
- `ExtensionCatalog.adapter_policy/0` and `registered_algorithms/0` (composition). Where a caller can take the policy or registry as an argument, it is passed in.

## DEC-ORCH-6.5: Source health and watermarks are data (orchestrator, 2026-12-12)
- Reads projects them; it does not own them. DAG C7 text edited.

## DEC-ORCH-6.6: One `persistent_term` exception (orchestrator, 2026-12-12)
- The `Ids` boot nonce. `LibraryPurity` allow-lists exactly that call, with the reason in a comment.

## DEC-ORCH-6.7: Package names (orchestrator, 2026-12-12)
- `cadence_boundary`, `cadence_semantics`, `cadence_capabilities`, `cadence_flight_types`; the user may rename them later (the move tool makes that cheap).

## DEC-PF1-1: RootComposition is composition, `Cadence.RootComposition` (PF1)
- Context: `Cadence.Platform.RootComposition` builds the immutable process addresses and policies for every plane's supervisors. That is assembling the application, so it cannot live in platform (22 wrong-way edges).
- Options: fold into `Cadence.Application` (it is about 540 lines and tested on its own); a composition name in the fixed list.
- Choice: renamed to `Cadence.RootComposition` and added to the composition list in `Cadence.Platform.Architecture.Layer`. The list is now `Cadence`, `Application`, `ExtensionCatalog`, `RootComposition`, `CadenceWeb`, `Smoke.*`, `Mix.Tasks.*`.
- Consequence: it may name any layer, and only assembles (it reads config and builds child specs).

## DEC-PF1-2: Metric catalog attaches to event names (PF1)
- Context: `Observability.Metrics.Catalog` called `Profiler.ingress_result_event/0`, `TCPSocket.Instrumentation.receive_event/0` and `RuntimeInvalidation.telemetry_event/0`.
- Choice: the catalog holds the three event names as literals (module attributes); `catalog_test.exs` pins each plane's accessor to the catalog's list, so a plane renaming its event fails its test. Planes emit, observability attaches to names.
- Consequence: a plane that adds a metric adds its event name to the catalog; it does not import it from the plane.

## DEC-PF1-3: The mission-health sampler is a read (PF1)
- Context: `MissionHealthSampler` samples contacts, commanding, runtime, current telemetry values and mission runtime gauges, then reports metrics through the platform `Reporter`.
- Choice: `Cadence.Reads.MissionHealthSampler` (Reads may read every layer and use platform). Its child spec moved out of `Platform.Observability` (platform cannot name a read) into `Cadence.RootComposition.configured_mission_health_children/0`, which only reads the `:otel_metrics` config and builds the spec.
- Consequence: R1 may fold or rename it within Reads.

## DEC-PF1-4: `Listing.Page` un-nested (PF1)
- The move tool cannot rename a nested module apart from its parent, so `Cadence.Listing.Page` became its own file before the move.

## DEC-PF1-5: The repo keeps its telemetry prefix `[:cadence, :repo]` (PF1)
- Ecto derives the prefix from the module name, so `Cadence.Platform.Repo` would have emitted `[:cadence, :platform, :repo, :query]` and silently broken repo tracing, request-cost and the metric catalog. `config/config.exs` now sets `telemetry_prefix: [:cadence, :repo]` explicitly (a `use` option is ignored by Ecto).

## DEC-PF2-1: Feature names under Platform keep the context names (PF2)
- Choice: `Cadence.Platform.Accounts`, `.Administration`, `.Auth` (incl. `Auth.Scope`), `.Missions`, `.Organizations`; no rename beyond the prefix. They already named flight/tenancy concepts, and every caller reads the same short alias as before.
- Consequence: none of the five is sealed yet; their structs (`Organization`, `Mission`, `User`, `Scope`) are referenced everywhere, so sealing needs Contracts types (Z1).

## DEC-PF2-2: Platform had no plane edges; the PF2 violations were cross-feature schema reads (PF2)
- Context: the moved files call nothing in management, control, data or Reads (checked by grep and by the checker: 0 wrong-way edges). The only new findings were 7 `schema_internal` edges: `Accounts.PlatformDirectory`, `Accounts`, `InvitationTokens` and `InvitationResponses` queried `OrganizationRow`, `MissionRow`, `ServiceIdentityRow` and `ServiceAccountableRow`, which belong to other features.
- Choice: each feature answers for its own rows through its top module. `Organizations` gained `search/3`, `fetch_listing/1`, `display_names/1`, `summaries/1`, `list_organizations_by_ids/1`, `slug_taken?/1`; `Missions` gained `counts_by_organization/1`, `listing/2`, `listing_with_organizations/1`, `display_names/1`; `Auth` gained `list_service_identity_views/2` and `fetch_service_identity_view/2`. `PlatformDirectory` keeps only people, memberships and invitations. The former joins are now a second keyed query merged in Elixir (the mission list walks organizations in slug order, 50 at a time, so it stays bounded by its limit).
- Consequence: API shapes unchanged. `ConsoleOrganizations`, `ConsoleServiceIdentities` and `PlatformAudit` call the owning top modules; `list_user_memberships` still orders by organization name.
## DEC-ORCH-8: Cross-feature screen queries go to Reads, not Elixir-side merges (orchestrator, 2026-12-12)
- PF2 first satisfied `schema_internal` by turning organization/mission joins into keyed second queries plus a 50-at-a-time organization walk. Per-request cost got worse, and the query was a screen read anyway.
- Rule: a query that serves a screen across features lives in `Cadence.Reads` and keeps its join. A plane feature exposes only what its own write paths and non-screen callers need.

## DEC-PF2-3: Screen queries that span features are Reads, with their joins (PF2, supersedes the fix in DEC-PF2-2)
- Context: DEC-PF2-2 satisfied `schema_internal` with keyed second queries and a 50-at-a-time organization walk. That cost more requests per screen (DEC-ORCH-8).
- Choice: `Cadence.Reads.PlatformDirectory` holds the admin directory's organization, member, invitation, mission and service-identity listings with their original single-statement joins. `Accounts.PlatformDirectory` keeps only `display_names/1` (people's names for `PlatformNames`, which stays Platform). `ConsoleOrganizations`, `ConsoleServiceIdentities` and `PlatformAudit` call the directory, so they moved to `Cadence.Reads.Administration.*` (MAP rows now `reads`); `OrganizationCreation.suggestion/1` (slug variants) stays Platform because `ConsoleAdmin` uses it on create, and `ConsoleAdmin.revoke_service_identity` reads the name through the existing `Auth.service_identity_names/2`. The user's pending-invitation list and organization list became `Cadence.Reads.PendingInvitations.for_user/1` and `Cadence.Reads.UserMemberships.for_user/1`, with their joins; `Accounts.list_pending_invitations_for_user/1` and `list_user_memberships/1` are gone.
- Kept in a plane: `InvitationTokens.inspect_token` makes one keyed `Organizations.fetch_organization/1` (a single token's organization, not a listing). Every function added to `Organizations`, `Missions` and `Auth` for the directory was deleted; those three are back to their pre-PF2 content.
- Consequence: the admin console and session code call Reads; Platform calls no Reads module.

## DEC-L2a-1: SourceHealthEvent and SourceWatermarkEvent stay `library` until EV lands (L2a)
- Context: re-verification confirmed both are data's (produced by its probes; control, data and Reads use them). Re-homing them to `data` makes `OperationalEvents.Event` and `.Event.SourceEvents -> SourceHealthEvent/SourceWatermarkEvent` four new platform -> data edges, which the baseline may not take (EV owns removing them).
- Choice: MAP layer `library`, node `C7`, until EV merges. Their own edges (`Fingerprint`, `Ids`) are legal because both helpers are libraries now.
- Consequence: when EV is merged, the orchestrator (or C7, at the latest when it moves them to `Cadence.Data.*`) changes the two rows to layer `data`; the namespace check reports a disagreement if that is forgotten. All other 44 re-homed rows are final.

## DEC-L2a-2: `ContentBasisTest` stays in cadence_catalog; cadence_boundary depends on jason (L2a)
- `ContentBasis` calls `Jason.encode!/1`, so the "no dependencies" line of the L1 design is `jason` for the package (lock committed). The test feeds a `Catalog.MissionModel.Reference` to prove the basis rejects structs; the boundary package cannot depend on catalog (catalog depends on it), so the test, renamed `Cadence.Boundary.ContentBasisTest`, remains in `packages/cadence_catalog/test/cadence/boundary/`. `content_basis_canary.exs` is untouched.

## DEC-L2a-3: apps declare `cadence_catalog` with `override: true` (L2a)
- The new libraries depend on `cadence_catalog`, and a dependency's own `Mix.env()` is `:prod`, so `env: Mix.env()` in an app diverges from the library's declaration. The three apps keep `env: Mix.env()` and add `override: true`.

## DEC-L2a-4: LibraryPurity covers every package and has no baseline (L2a)
- `Cadence.Platform.Architecture.LibraryPurity` scans `packages/*/lib` (all packages, not only the new ones) from `mix cadence.architecture.check`; its violations count with the boundary failures. It found one real violation in an existing package: `ImporterDescriptor` named the app module `Cadence.Catalog.Artifact` in a typespec; it now defines `catalog_family` itself. The one `:persistent_term` allowance is `get/2` and `put/2` in `Cadence.Boundary.Ids`.

## DEC-L2a-5: The 50 library MAP rows carry their package's node (L2a)
- Node `L2b` (18, semantics), `L2c` (19, capabilities), `L2d` (13, flight types), so the checker's "owner is X in MAP" rule applies to the baseline entries those nodes still own (`SemanticRuntime -> PlanIndex` L2b, `Validation -> RedactedJson` L2d).
## DEC-ORCH-7.1: Envelope facets stay in the event store (orchestrator, 2026-12-12)
- Categories, severities and actor kinds are the operational event envelope's own facets and stay in `Cadence.Platform.OperationalEvents.Contracts.Event`, as long as none of them names a plane module. Kinds, subject kinds and source-record kinds are registered by the planes.

## DEC-ORCH-7.2: Event builders sit at today's feature names (orchestrator, 2026-12-12)
- Each plane's builder and vocabulary module is `Cadence.<Feature>.Contracts.OperationalEvents` at the feature's legacy name (for example `Cadence.Contacts.Contracts.OperationalEvents`). Its MAP row carries the owning node's id and layer, and the owning node renames it with its prefix move.

## DEC-ORCH-7.3: The vocabulary list is a platform config key (orchestrator, 2026-12-12)
- `config :cadence, :operational_event_vocabularies` in `apps/cadence/config/config.exs` lists the vocabulary modules. Config is composition, so listing plane modules there is assembly, not a platform dependency. The store reads it into one snapshot per call.

## DEC-ORCH-7.4: Replay may call Data's Contracts (orchestrator, 2026-12-12)
- `Cadence.Replay` builds managed-record events through `Cadence.Runtime.Contracts.ManagedOperationalEvents`. D2 is slated to move Replay to data; if it does not, control calling Data's `Contracts` is allowed.

## DEC-ORCH-7.5: EffectiveInterval is a Platform Contracts type for now (orchestrator, 2026-12-12)
- `Cadence.Platform.OperationalEvents.Contracts.EffectiveInterval` is a pure value type and may belong in a library package; B0 or L2d can re-home it.

## DEC-EV-1: Interval projections are Reads logic (EV)
- Context: `OperationalEvents` held about 1,200 lines of interval and sample projections that interpret plane payloads and call `Governance`.
- Choice: `Cadence.Reads.OperationalIntervals.{BindingSets, CatalogRevisions, SourceBindings, SourceHealth, Transport, Observables, ObservableMetrics, Filters}`. A projection reads events through the store's `list_events` and keeps its own interpretation of the payload keys; it is not a cross-feature join (DEC-ORCH-8), so nothing changes in its queries.
- Consequence: `Reads.OperationalEvidence`, `OperationalState` and its `Snapshots` call these modules directly; `list_binding_set_interval_events` became `list_events(select: :envelope)`.

## DEC-EV-2: Plane builders and vocabularies live in each plane's `Contracts.OperationalEvents` (EV)
- Choice: twelve modules (activations, catalog, contacts, dashboards, data sources x2, ground networks, limits, runtime x3, telemetry). Each implements `Contracts.Vocabulary` (kinds with their retention, subject kinds, source-record kinds, retention classes) and keeps the old `from_*` function names. `Event.new/2` and `EventRow.to_domain/2` validate against a `Registry.snapshot/0`; unregistered kinds still raise `ArgumentError`.
- Consequence: the 22 EV wrong-way edges are gone. A plane adds a kind by registering it in its own vocabulary; the composition test fails if a vocabulary module is missing from the config.

## DEC-EV-3: Housekeeping and retention classes are declared by the owners (EV)
- `Reads.MissionEvents.housekeeping_kind_patterns/0` owns what the timeline calls housekeeping; the store takes `exclude_kinds_like:`. Retention classes come from the vocabularies, walked in the order the config lists them (the order the sweeper's cursor used before).

## DEC-L2d-1: The adapter policy is built in ExtensionCatalog and always passed in (L2d)
- Context: `AdapterRegistry` read `Application.compile_env(:cadence, :data_source_adapters)` and had a policy-less arity for each function; a package cannot read the app's config.
- Choice: `Cadence.ExtensionCatalog.adapter_policy/0` builds the policy (`AdapterRegistry.policy/1`) from the config. The registry has only policy-taking arities; `default_policy/0` and the policy-less arities are deleted. Every caller passes `ExtensionCatalog.adapter_policy()` (the `:data_source_adapter_policy` option still overrides it where one existed).
- Consequence: management, reads and dashboards now call the composition module for the policy. The architecture check accepts it (0 new edges); a later node may pass the policy down from control instead.

## DEC-L2d-2: `Validation.sanitize/1` is gone; callers use `Platform.RedactedJson` (L2d)
- `RedactedJson` stays in Platform (`Cadence.Platform.RedactedJson`); control, management and contacts code call it directly. The test of the sanitizer keeps its assertions and calls `RedactedJson.sanitize/1`.

## DEC-L2d-3: EffectiveInterval stays in Platform for now (L2d)
- Context: DEC-ORCH-7.5. After EV, no Platform module uses `Platform.OperationalEvents.Contracts.EffectiveInterval`; its only users are `Reads.OperationalIntervals.*` and the Dashboards source-registry modules (B0 homes: reads/data).
- Choice: not moved into `cadence_flight_types`. It is one layer's read model today (reads, plus dashboards that B0 re-homes), not a type two layers share; B0 should rename it into `Reads.OperationalIntervals` (or the dashboards feature) rather than make it a library type.

## DEC-ORCH-9: EffectiveInterval goes to B0 (orchestrator, 2026-12-13)
- L2d found it is one layer's read model (Reads.OperationalIntervals and the dashboards source registry), not a shared value type. B0 re-homes it from `Platform.OperationalEvents.Contracts` into Reads or the dashboards feature.
- Planes calling `ExtensionCatalog.adapter_policy()` directly (DEC-L2d-1) is accepted for now. Z1 reviews composition references from planes.
## DEC-L2b-1: All 18 rows stay in `cadence_semantics` (L2b)
- Context: `verify_homes.exs` (NODE=L2b) on the post-L2a tree. Five rows show one application layer plus library referrers: `Derived.ExpressionEvaluator` (data), `Derived.ExpressionParser` (management), `ExpressionEvaluator`, `IdBasis`, `MonitoringResult` (only library files).
- Choice: no re-homing. Those referrers are the package's own modules, which data, management, control and reads all reach (`Semantics`, `PlanDecoder`, `State`, `Result` have two to five layers); splitting the evaluator and parser from the package would re-create a wrong-way edge.
- Consequence: none for downstream nodes.

## DEC-L2b-2: `PlanIndex` split, `PlanSource` protocol; the ETS form is `Cadence.Data.Semantics.CachedPlan` (L2b)
- Choice: the library owns `Cadence.Semantics.PlanSource` (`monitoring_for/3`, `algorithms_for_input/2`, `algorithms_with_id/2`, `empty?/1`, no default arguments) and `Cadence.Semantics.PlanIndex` (map form, `from_plan/1`, `wrap/1`, `by_input/1`). `Semantics.process/3` and `timer` accept a plan map or any struct. Data's node-cache form is `Cadence.Data.Semantics.CachedPlan` in `apps/cadence/lib/cadence/data/semantics/` (already the name D1 gives it, so D1 has nothing to move). The MAP row `SemanticRuntime.PlanIndex` is gone.
- Consequence: callers write `PlanSource.monitoring_for(source, parameter_id, spacecraft_id_or_nil)`. D1 should benchmark `monitoring_for/3` once (consolidated protocol dispatch).

## DEC-L2b-3: The registered-algorithm registry is a required argument (L2b)
- Choice: `RegisteredRegistry.configured/0` is deleted. `RegisteredRegistry.bind/2`, `PlanDecoder.decode/2`, `validate/2`, `registered_execution_basis/2`, `registered_execution_basis_current?/2` and `MissionModelPlanDecoder.validate/2` take the registry. `Cadence.ExtensionCatalog.registered_algorithms/0` reads `:semantic_algorithm_implementations` (DEC-ORCH-6.4); callers pass it, or the `registry` they already held (`MonitoringPlanCache`).
- Consequence: tests that set the app env keep working because they pass `ExtensionCatalog.registered_algorithms()`.

## DEC-L2b-4: `Terms` loads the library's application and its own prefix (L2b)
- Context: the move tool rewrote the string prefix `Elixir.Cadence.SemanticRuntime.` in `Terms` and in two dev scripts to the new name, which names no module in `:cadence`.
- Choice: `Terms.load_semantic_modules/0` loads every module of `:cadence_semantics` plus the `:cadence` modules under `Cadence.SemanticRuntime.`. The dev scripts call it instead of repeating the filter. `terms_test` also asserts a library struct module loads in a fresh VM.
- Consequence: persisted snapshots carry the new struct names; `dev/stack reset` as already required. The pinned golden term in `alarm_rules_test` was re-encoded with the new struct names (same fields and values).

## DEC-RN-1: Runtime becomes the `Cadence.Data.Runtime` feature; ProcessNamespace is its own feature (RN)
- Context: `Cadence.Data` itself may not be a module (checker `no_feature`), and D1/D2 add features such as `Data.Telemetry` and `Data.Ingress` beside it.
- Choice: `Cadence.Runtime` and everything under it moved to `Cadence.Data.Runtime.*` (186 modules, 169 files, one prefix rule); `Runtime.ProcessNamespace` is `Cadence.Data.ProcessNamespace` (DEC-ORCH-5.2). The 12 `Runtime.Contracts.*` modules moved with the prefix (`Cadence.Data.Runtime.Contracts.OperationalEvents` and its siblings).
- Consequence: D1/D2 may split features out of `Data.Runtime` (ingress, transport, commanding records) later; the move tool makes that cheap. Nothing is sealed yet.

## DEC-RN-2: Name-matched module strings were fixed by hand (RN)
- `Contacts.ContactStartFailure` recognised failing children by `"Cadence." <> "Runtime.TransportRuntime"` style suffixes; they now read `Data.Runtime.*`. Test fixtures in `LayerTest` and `BaselineTest` that used `Cadence.Runtime.*` as a fake legacy name now use `Cadence.Commanding.*` (a `Cadence.Data.*` name is classified, so it no longer stands for "unplaced").

## DEC-ORCH-10: Full suites only after the whole DAG (user, 2026-12-13)
- MS1 closed on the local gate (26/26 green at ce753af95). The user wants the full suites and CI run once the DAG is complete, not at each milestone. MS2 likewise closes on the local gate; the full Elixir suites, CI and e2e run at the end (MS3).

## DEC-R1-1: Projection tables become features of Reads named for what they hold (R1)
- Context: `Cadence.Projections.*` was one prefix over unrelated tables. A `Reads.Projections.*` drawer would only rename it.
- Choice: `Reads.TelemetryLatestValues`, `Reads.DerivedTelemetryLatestValues`, `Reads.TelemetryLatestLimitStates` (each with its `Run` and `RebuildRunRow`); the mission timeline projection is `Reads.MissionEvents.Projection` beside the existing query module `Reads.MissionEvents`, with `Entry`, `MissionEventRow` (was `Store.MissionEventRow`), `Run` and `RebuildRunRow` under it; the three fact subscribers are `Reads.FactConsumers.{Domain, Runtime, Telemetry}`; the projection supervision tree is `Reads.Supervisor`; `Ops.PointCatalog` is `Reads.PointCatalog`; `Applications.Status` (used only by `Reads.AppStatus`) is `Reads.AppStatus.Status`.
- `Projections.DataSources.*` is C7's (source health and watermarks are data, DEC-ORCH-6.5) and did not move.
- Consequence: C7 and B0 call `Reads.*` names for the rest; job-handler and rebuild config in `config/` carries the new names.

## DEC-R1-2: No plane-to-Reads edge appeared; BUG-T1-1 had nothing left to fix (R1)
- After the move the checker reports 0 new wrong-way edges: the control/telemetry/applications edges the DAG expected are either the tagged baseline entries (M2, C1, C5, C7: `Reads.MissionModels.ActiveBasis`, `Projections.DataSources.Health`, which those nodes own) or a comment. The consumers register through `config/` and `RootComposition`, which are composition.
- `Reads.FactConsumers.Domain` (ex `DomainFactConsumer`) holds no mission-to-organization cache (the state is only the `project_fact` function), and `BUGS.md` has no BUG-T1-1; the only mission-to-organization cache in the tree is `Platform.Auth.MissionOrganizationCache` (Platform, ETS, confirmed pairs only, a mission never changes organization), which is not part of this move. Not fixed; if the bug was against that table it is Platform's (PF2).

## DEC-ORCH-11: Plane processes leave Reads.Supervisor (orchestrator, 2026-12-13)
- R1 found `Reads.Supervisor` starting telemetry `RuntimeHealth` and the dashboards runtime cache and circuit breaker. A plane's processes belong in that plane's supervisor and restart domain (ADR-015 target, T1).
- D1 moves `RuntimeHealth`'s child spec under the data supervisor. B0 designs where the dashboards cache and breaker live, and B2/B3 implement it. `Reads.Supervisor` keeps only Reads' own consumers and projections.
- BUG-T1-1 (the cleanup's DomainFactConsumer mission-to-org cache) was not found in `Reads.FactConsumers.Domain`. The only such cache is `Platform.Auth.MissionOrganizationCache`. T1 looks at it when it re-cuts the per-layer test suites.

## DEC-D2-1: Feature names of the ingress family (D2)
- Choice: `Data.Protocol`, `Data.Ingress`, `Data.IngressArchive`, `Data.IngressJournal`, `Data.Cfdp` (was `CFDP`), `Data.ProviderAdapters` (kept: it names the live-delivery adapters operators configure), `Data.Replay`, and `Data.Dispatch` (was `ApplicationDispatch`: the four stateful dispatch files). One prefix rule each.
- No routing-rule authoring was found in these files; nothing went to management.

## DEC-D2-2: The replay store moves to data with Replay (D2, re-homes five C5 rows)
- Context: `Control.Replay.Store` and its seven row schemas (C5 rows) are the persistence of Replay's own output, written only by `Replay` and read by test support. With Replay in data they were 7 data -> control schema edges and a control feature owning only a table.
- Choice: `Cadence.Control.Replay.Store.*` -> `Cadence.Data.Replay.Store.*` (MAP rows now `data`, node D2). Table names unchanged.
- Consequence: C5 has no replay store to carry; control callers (none today) would call the data feature.

## DEC-D2-3: Replay still reads management/control configuration (D2, left for SP)
- Context: `Data.Replay.execute_run` calls `Governance.fetch_binding_set/3` and `Cadence.Activations.recorded_content_sha256/3` at job time (the job carries only the binding-set id and version). `Data.ProviderAdapters.InboundSocket.Authorization` (the baseline D2 entry) reads `Comms.ProviderDeliveryListenerRead` and subscribes to its change events at runtime. All three are "data reads mutable configuration at runtime", the SP node's job (exact runtime spec); none was wrapped or baselined.
- Consequence: SP replaces them with spec-carried values (for replay: the job args carry the binding set and its recorded hash; for the listener: the listener spec carries the delivery-credential generations and a push channel for revocation). The checker reports the two Replay edges as new until then; the Authorization edge stays in the baseline under D2.
## DEC-M1-1: Feature names under Management (M1)
- Choice: `Management.Catalog`, `.MissionModels`, `.Governance`, `.Configuration` (change sets, ledger, reviews). `Configuration` keeps its context name because the console, docs and tests all say "configuration"; it cannot collide with the C5 facades (`Management.ConfigKinds`, `ConfigurationSettingsSection`). The library package `cadence_catalog` keeps `Cadence.Catalog.*`; the app's `Cadence.Catalog.*` modules are gone, so the two namespaces no longer share a prefix (exact rules in the manifest, no prefix rule, so library modules were not touched). `Catalog.SpacecraftConfigurationInput` is M2's and still reads `Cadence.Catalog`.

## DEC-M1-2: Catalog setup choices are a Reads query (M1)
- `Catalog.ConfigurationChoices` joined catalog revisions, databases and mission-model revisions for the spacecraft setup form (a screen). Per DEC-ORCH-8 it is now `Reads.Spacecraft.ConfigurationCatalogs.list/2` (same statement, the delegate is gone); the MAP row is removed.

## DEC-M1-3: Catalog and mission models meet through ids (M1)
- `Catalog.CompositionPins` joined catalog revision rows with mission-model layer rows. The mission-model half is `MissionModels.CompositionProvenance` (`one_layer_composition/3`, `carriers/3`, `number/3`); the catalog half stays. `for_catalog_revision/3` now costs 3 small keyed queries instead of 2 (catalog row, imported layers, stored check); `catalog_revision_for/3` stays at 2. This is the one place a join became two statements; it is not a screen read, so DEC-ORCH-8 does not send it to Reads, and no Reads caller can serve control and management.

## DEC-M1-4: `revision_at/4` and `revisions_at/3` live with the generation receipts (M1)
- Management delegated them to `Reads.MissionModels.ActiveBasis` (the baselined M1 edge). They answer from generation receipts and fleet snapshots, so they are now `Activations.GenerationReceipts.revision_at/4` / `revisions_at/3` (control, C5 renames), calling the management `FleetSnapshot.revision_assignments_query/3`. Callers: `Reads.RevisionsInUse` and `Control.MissionRuntimeReconciler`. The delegates are deleted.

## DEC-M1-5: Control reads management rows through values (M1)
- `Control.WithdrawnPins` no longer queries `DecisionRow`/`RevisionRow`: `RevisionDecisions.withdrawals/3` and `withdrawal/3` return plain maps (`revision_id, actor, decided_at, reason, operation_id`). `Control.AuthoredVersions` no longer holds `ChangeSetRow`/`ReviewRow`: `Configuration.ChangeSetStore.lock_monitoring_approval/4` settles the apply's approval and `record/5` takes any map with `change_set_id` and `policy_document`. `Governance.Accountability` asks `Platform.Auth.fetch_service_identity/2` and the new `Auth.service_identity_ids/2` instead of querying `ServiceIdentityRow`.

## DEC-D1-1: Source watermarks move to `Cadence.Data.SourceWatermarks` with their own fact topic (D1)
- Context: baseline edges `Telemetry.Storage` and `WatermarkCoalescer` -> `Projections.DataSources.Watermarks` (the watermark journal and status store). DEC-ORCH-6.5 says watermarks are data, so the edge was a data module in the wrong namespace, not a data -> reads need.
- Choice: `Watermarks`, `EventRow`, `StatusRow`, `Retention` moved into `Cadence.Data.SourceWatermarks.*` (MAP rows re-homed: layer data, node D1; they were reads/C7). The module published its facts through `Cadence.DataSources.Facts` (a management-owned shared topic, which would be a new data -> management edge), so it now has `Cadence.Data.SourceWatermarks.Facts` (topic `{:cadence, :source_watermarks, :facts}`). The dashboards' `RuntimeFactConsumer` subscribes to both topics.
- Consequence: C7 owns source health and `DataSources.Facts`; it may fold the two topics. Tests that asserted a watermark fact on the data-sources topic assert the new one.

## DEC-D1-2: `RuntimeHealth` records dashboards' invalidation events by name (D1)
- Context: `Telemetry.RuntimeHealth` called `Dashboards.RuntimeInvalidation` (event name) and built its `Event` struct for each invalidation.
- Choice: the event name is a literal in `RuntimeHealth` (as DEC-PF1-2); it counts the boundary from the event metadata and stores the raw recent event. `Dashboards.RuntimeInvalidation.Event.from_recent_event/1` (already there) builds the struct for a consumer, so `:runtime_event` is no longer in the recent-event map. `runtime_health_test` pins the name against `RuntimeInvalidation.telemetry_event/0`.
- Consequence: B0 may move `RuntimeInvalidation` freely; renaming the event needs the literal changed, and the test says so.

## DEC-D1-3: `RuntimeHealth` is started by the data supervisor (D1, DEC-ORCH-11)
- `Data.Runtime.Supervisor` starts it with the resource children (`runtime_health_children/1`, options from `RootComposition.runtime_health_child_opts`); `Reads.Supervisor` no longer does. The projections boot test asserts it is not started there; the data boot test asserts it is.

## DEC-D1-4: Feature layout of the telemetry family (D1)
- `Cadence.Data.Telemetry`, `.Limits`, `.Alarms`, `.DerivedTelemetry`, `.ActionRequests` (prefix swap), `Cadence.Data.Semantics.*` (the `SemanticRuntime` modules, beside `CachedPlan`), `Cadence.Data.Semantics.Observations.*` (was `SemanticObservations`). The move used exact rules because `cadence_catalog` keeps `Cadence.Telemetry.{FieldDefinition,PacketDefinition}` (a library may not take a `Data` name). `Terms` loads modules under `Cadence.Data.Semantics.`; the `planes:keep-name` markers are gone.
- `MonitoringSeed` read `LatestAlarmStateRow` (another feature's schema); it calls `Observations.latest_states_in/3`.

## DEC-ORCH-12.1: Data gets only `Data.TelemetryQuery` (orchestrator, 2026-12-13)
- B0 found the sources, registry and materializer read cross-plane projections and build frames, so they are Reads. Data owns a sealed, backend-agnostic series query (`Query`, `Target`, `Result`). Z2 rewords ADR-025 §1.

## DEC-ORCH-12.2: `Reads.Dashboards.Supervisor` is a Reads-owned sibling (orchestrator, 2026-12-13)
- The runtime cache, breaker and fact consumer hold frames and plans derived from cross-plane reads: Reads state, not plane state. DEC-ORCH-11's plane home applied to plane processes.

## DEC-ORCH-12.3: `Data.TelemetryQuery` is its own sealed feature (orchestrator, 2026-12-13)
- `Data.Telemetry` is large and unsealed; a small query surface with its own `Contracts` is the better boundary.

## DEC-ORCH-12.4: Reads may write Platform audit events from the resolve path (orchestrator, 2026-12-13)
- Capability-posture and selected-clock events go through the Platform event store. That is a Platform audit write, not plane state, so ADR-025's "Reads never writes plane state" holds. The writing modules document it.

## DEC-ORCH-12.5: Seal `Management.Dashboards` and `Data.TelemetryQuery` only (orchestrator, 2026-12-13)
- `Reads.Dashboards` stays unsealed.

## DEC-ORCH-12.6: Publish readiness is a function option (orchestrator, 2026-12-13)
- Publishing Management use cases take `publish_readiness:`, supplied by the web layer from `Reads.Dashboards.PublishReadiness`.

## DEC-ORCH-12.7: D1 owns its RuntimeHealth edges; B1 owns the rest of B0's baseline (orchestrator, 2026-12-13)
- D1 removed `RuntimeHealth -> RuntimeInvalidation`; `RuntimeHealth` holds the event name as a literal and the consumer builds the `Event`. B0 owns 366 entries after D1's prune; re-tag every remaining B0 entry to B1.
## DEC-D2-4: Control resolves a replay's configuration into a ReplaySpec (D2, supersedes the plan in DEC-D2-3 for Replay)
- Context: a replay job carries only the run id, and `BindingSet` is a struct tree that the run row's JSON `metadata` cannot hold (no migrations in stage 1), so the spec cannot ride in the job args.
- Choice: `Cadence.Control.Replay` is the caller and the job handler (`replay_telemetry_scope` now points at it). It fetches the run, calls `Governance.fetch_binding_set/3` and `Activations.recorded_content_sha256/3`, and passes the resolution (`{:ok, ReplaySpec} | {:error, reason}`) to `Data.Replay.execute_enqueued_run/2` or `replay_telemetry_scope/5`. `Cadence.Data.Replay.Contracts.ReplaySpec` carries the binding set and the recorded hash (nil when never activated; Replay still refuses with `:binding_set_hash_not_recorded`). A resolution error marks the run failed exactly as before. Resolving at execution time keeps the old semantics (the set is read when the job runs). `Data.Replay.start_replay_telemetry_scope/4` is unchanged (no configuration read); the unused `start_replay_telemetry_evidence` arities were deleted, and the evidence arities of the synchronous replay moved to `Control.Replay`.
- Consequence: `Data.Replay` has no management or control reference. The `InboundSocket.Authorization -> Comms.ProviderDeliveryListenerRead` entry stays in the baseline for SP.

## DEC-M2-1: Feature names for the setup family (M2)
- Choice: `Management.Comms` (transports, ground stations, routing rules, listen claims, station availability; with `Comms.ConfigKinds`), `Management.Spacecraft` (the struct, `Spacecraft.ConfigKinds`, `StagedScids`, `ConfigurationInput`, and the store folded in as `Spacecraft.SpacecraftStore` with its `Bulk`, `Directory`, `Overrides` and rows), `Management.SpacecraftTypes` (`SpacecraftType` and `SpacecraftTypeStore` as children; no top struct), `Management.SourceEndpoints`, `Management.Applications`, `Management.Extensions`. The store keeps its last segment (`SpacecraftStore`, `SpacecraftTypeStore`) because a bare `Store` would alias-collide in 24 files with `PredictedPasses.Store` and with each other. `Catalog.SpacecraftConfigurationInput` becomes `Spacecraft.ConfigurationInput` (M1 left it to M2; it is the spacecraft's configuration document). Prefix rules were safe: no library package shares these namespaces.

## DEC-M2-2: Reading and building from the active generation is Control's (M2)
- Context: `SpacecraftConfiguration.Active` (the active generation's configuration entries), `Review` (builds the next fleet from them and requests the activation) and `Authors` (who saved versions since the active one) read `Cadence.Activations` rows (control) through `Reads.MissionModels.ActiveBasis`. Their callers are control (approval, configuration and monitoring generation, spacecraft configuration, switches), Reads, and tests; no management module calls them. This was the 3 baselined M2 edges and more (`Active` was the only path to the active row).
- Choice: they move to `Cadence.Control.SpacecraftConfiguration.{Active, Review, Authors}` (MAP target management -> control), call `Cadence.Activations.fetch_active_activation/2` directly (the `ActiveBasis` delegate is bypassed), and `Authors` reads assignments through two new `Assignments` functions (`versions_of_revisions/3`, `saved_by/5`) instead of the `AssignmentRow` schema. Same statements as before.
- Consequence: C-nodes will rename these under `Control.*` features; they have no management caller.

## DEC-M2-3: The decom desired-plus-applied projection is a Reads query; `activation_applied` takes control's check (M2)
- `TelemetryDecomProjection` joined saved configuration heads with the applied fleet of the latest generation receipt, for status screens and readiness. It is now `Reads.Applications.TelemetryDecomConfigs` (`list/3`, `fetch/3`, `by_spacecraft/3`, same queries); `TelemetryDecom.fetch_config`, `list_configs` and `status_configs_for_spacecrafts` are deleted and their callers (`TelemetryDecomStatus`, `Readiness`, tests) call the Reads module.
- `TelemetryDecom.activation_applied/3` (called by control after an activation applies) checked that the binding set is still the active one by reading the active activation. Control now passes `fetch_active`, a zero-arity function returning the active activation, which management calls inside its configuration lock, so the check stays atomic with the stamp and management reads no control state. A bare value would have made the check racy.

## DEC-M2-4: The capabilities remainder goes to `Cadence.Data.Capabilities` (M2)
- The DAG text says Management; the MAP rows (classification) and the code say data: `ManagedApplication`, `TransportExtension` (UplinkGateway COP-1 framing, HeartbeatMonitor), the family `Registry` and the CFDP receive and packet-counter applications are runtime execution, and `Management` may not hold code the data plane runs. Moved with a prefix rule (`Cadence.Capabilities.*`); the library package keeps `Cadence.Capability.*`, so the two namespaces no longer share a name. No wrong-way edge appeared.

## DEC-B1-1: `Dashboards.Management` splits into `Sharing`, `Library` and `Playlists` (B1)
- Context: the 553-line module held three unrelated stores (shares, snapshots and export deployments; library items and versions; playlists) behind one name that B0 forbade carrying over.
- Choice: `Cadence.Management.Dashboards.{Sharing, Library, Playlists}`, split by function with the function names unchanged, so the callers changed their module and nothing else. The split landed before the move, as non-move commits.
- Consequence: B3's `Cadence.Dashboards.*` rule never meets a management name. `Reads.Dashboards.Library` and `Management.Dashboards.Library` are different modules; a file that needs both aliases one with `as:`.

## DEC-B1-2: The top module `Cadence.Management.Dashboards` forwards; four screen reads moved to Reads (B1)
- Context: sealing needs Reads and the console to stop naming stores. About 45 calls crossed the seal.
- Choice: `Management.Dashboards` is one-line forwarding functions (no `defdelegate`, the EV precedent) for the keyed reads and the use-case commands. Reads that only a screen uses went to Reads instead of the top module: the settings screen's snapshot, share, snapshot and deployment pages (`SettingsStore` to `Reads.Dashboards.Settings`, which keeps `with_settings_snapshot/4` public because a test pins its transaction), the editor's placed-library-items lookup (`Reads.Dashboards.Editor`), and the library listing's live-items query (`Reads.Dashboards.LibraryRows`). Same statements, same cost.
- Consequence: `Documents` (15 `defdelegate`s over `DocumentStore`) stays as an internal module; the top module forwards to it. Z1 can fold it into `DocumentStore`.

## DEC-B1-3: Version changes are a fact; the consumer starts whenever invalidation is on (B1)
- Context: `DocumentStore` and `CurrentVersions` called `RuntimeInvalidation` directly (two baseline edges).
- Choice: `Contracts.Facts.publish_version_changed/1` publishes `{:dashboard_version_changed, filters}` on topic `{:cadence, :dashboards, :facts}` at the two places that called it. `Dashboards.RuntimeFactConsumer` subscribes and calls `RuntimeInvalidation.dashboard_version_changed/2` with its own cache. Because the console's refresh broadcast now depends on the consumer, `Reads.Supervisor` starts it when `runtime_invalidation?` is on, not only when the cache is (a three-line edit in B3's area, which B3 keeps).
- Consequence: invalidation is asynchronous in production (the bus is `:sync` in tests). B3 checks that `RuntimeCacheKey.plan` embeds the document version, so a late fact only cleans.

## DEC-B1-4: Publish readiness is passed as `publish_readiness:`; the console builds it in one place (B1, DEC-ORCH-12.6)
- Choice: `DocumentStore.publish_document/5`, `CurrentVersions.{create,save,restore}`, `Documents.{clone,import}`, `Creation.create/5`, `DirectoryActions.execute/5`, `Authoring.execute/6`, `LibraryAuthoring.execute/5`, `SettingsAuthoring.execute/6` and `StatelessAuthoring.{save,copy,restore}` take it in their opts, with `Keyword.fetch!` and no default (`Creation.create/5` fetches it outside its `rescue`, so a missing check raises instead of becoming `{:error, :unknown}`). `CadenceWeb.Console.DashboardReadiness.opts/2` builds it from `PublishReadiness.validate/3`; every console module and controller that publishes calls it.
- `StatelessAuthoring` returns `{:error, {:invalid_dashboard_document, %ValidationResult{}}}` and the authoring controller presents it (`{:not_ready, ...}` is gone from Management). Responses are unchanged.
- Consequence: B3 renames `PublishReadiness` to `Cadence.Reads.Dashboards.PublishReadiness`; the helper is the only web reference.

## DEC-B1-5: Baseline accounting (B1)
- B0 owned 366 entries after D1. 7 were fixed by commit 1 (`AsCode`/`DocumentStore`/`Engine -> Contracts`, `DocumentStore`/`CurrentVersions -> RuntimeInvalidation`, `Lifecycle`, `StatelessAuthoring -> Authors`) and pruned; the other 359 went stale when the rows re-homed (Management to B1, Reads and former `dashboards:data` to B3) and were pruned. None survived, so none needed re-tagging to B1 and none are left for B2 or B3. B3 and B2 own no baseline entry.

## DEC-ORCH-13.1: SP splits into SP1 and SP2 (orchestrator, 2026-12-13)
- SP1 (listener authorization) precedes C2 and Z1; SP2 (SCID routes push) precedes Z1. C4 -> SP1 is a hard edge (both touch `provider_delivery_credentials.ex`). `ProviderDeliveryCredentials` belongs in management; C4 does not touch `provider_delivery_listener_read.ex`.

## DEC-ORCH-13.2: Listener authorization stays fail-closed (orchestrator, 2026-12-13)
- A control outage longer than the 60 s lease drops live listener peers, as a database outage does today. The contract's moduledoc says so.

## DEC-ORCH-13.3: SCID routes are pushed, no interim exception (orchestrator, 2026-12-13)
- SP2 implements the push design.

## DEC-ORCH-13.4: The `uplink_session_policy` inversion is sanctioned (orchestrator, 2026-12-13)
- Under DEC-SP-4's rules (data-owned behaviour, data names only the behaviour, a config key holds a module only if the behaviour documents it). Z1 enforces them.

## DEC-ORCH-13.5: Follow-ups (orchestrator, 2026-12-13)
- Z1 checks raw-SQL string-table joins across layers; Z2 adds the exact-spec and lease rule to ADR-025 section 6; C2 seals `Data.ProviderAdapters`.
## DEC-B2-1: Data owns the store reads; Reads keeps planning, frames and warnings (B2)
- Context: B0 said to carve the "fetch half" of `Sources.Telemetry`, `QueryOptions`, `PhysicalSampleRequest`, `RevisionState` and `SampleInspection`. In the code, the fetch half is the per-point `HistoryStore`/`CurrentValueStore` calls plus one batch read of observation identity states; everything else in those modules is dashboard meaning (time axis fallback warnings, live window, sampling caps, scope-to-endpoint resolution through `Reads.OperationalState`, frame building, revision warnings and actions).
- Choice: `Cadence.Data.TelemetryQuery.run/2` (`Query` + `Target` -> `Result`) and `inspect_sample/2` (`SampleQuery` + `Target`). `QueryOptions` still decides every value but returns a `Query` (and a `Target` from the adapter options) instead of a keyword list. `PhysicalSampleRequest` (compiles a planned request into a `PhysicalSampleQuery`, a D1 type) and `SourceRegistry.SampleInspection` (binding checks, breaker, timeout) stay Reads and call Data only for the store lookup. `RevisionState` keeps frame annotation; Data reads the states.
- Consequence for B3: these Reads files move unchanged in shape. Nothing in `Cadence.Data.TelemetryQuery` names Reads, management or dashboards.

## DEC-B2-2: Test hooks become a stub `HistoryStore`/`CurrentValueStore` backend; the captured policies reach the reads (B2)
- Context: `history_fun`, `latest_fun`, `decimated_history_fun`, `watermark_fun` and `identity_states_fun` let tests replace the store calls, and the history policy captured by `RuntimeComposition` was only used for physical sample lookups (the adapter's history reads took the configured policy).
- Choice: the hooks are gone from the adapter. `Target.history_store_policy` and `Target.current_value_store_policy` carry the policies the adapter was given (nil falls back to the configured policy, as before); tests build them with `Cadence.TestSupport.TelemetryStub.source_opts/1`, which keeps the old function signatures and key names but installs them as backends. The identity state read goes to the database, so the one test that fed fake states (`telemetry_revision_state_test`) inserts rows.
- Consequence: a runtime that captures a policy other than the configured one now reads history and latest values through it, which is what `RuntimeComposition` documents. The Limits source keeps its own `*_fun` hooks (it is not part of B2).

## DEC-B2-3: `Target` carries identity and connection only; Reads decides native decimation and watermark support (B2)
- Context: the B0 sketch put `capabilities` (native decimation, watermarks) on `Target` and `capabilities/0` on the top module.
- Choice: Reads reads `data_source.capabilities` and the sampling vocabulary (`:raw_series`, `:decimated_envelope`) to choose the query kind, so the capability declaration stays on `Sources.Telemetry.capabilities/0`. Data answers a kind it is asked; an unsupported one is the store's `{:unsupported_history_capability, ...}` error.
- Consequence: no `Data.TelemetryQuery.capabilities/0`. A second backend still changes nothing in `Query`/`Result`.
## DEC-C4-1: Feature names and tops for ground networks (C4)
- Context: `Cadence.GroundNetworks.*` mixed authored setup with provider calls. Every three-segment module is a feature's public surface, so a feature named after its store has no wrapper.
- Choice: management: `Providers` (the mission-provider store is the top module; `Contracts.{MissionProvider, DeliveryPolicy, ProviderConfiguration}`), `ProviderAccounts` (also `rename/3` and `retire/3`), `ProviderAccountGrants`, `ProviderCredentials`, `ProviderAudit` (with the `provider_audit_recorded` vocabulary), `ProviderDeliveryCredentials`, plus the one-module `ProviderAccountDetail`. Control: `Providers` (the old `GroundNetworks` top module folded in), `ProviderEvents` (inbox top; evidence, poller, processor), `ProviderCursors`, `PassPrediction` (was `PredictedPasses`), `ElementSets`, `Ephemeris` (was `EphemerisStates`). Value types used by other layers are `Contracts.*`. `Cadence.GroundNetworks` is gone.
- Delegates deleted: `GroundNetworks.{persist,fetch,list,version,archive}_provider...` callers call `Management.Providers`; `validate_provider`, `sync_provider`, `provider_context`, `context_from_provider`, `record_provider_failure` are `Control.Providers`; `fetch_provider_evidence` is `ProviderEvents.EvidenceStore.fetch`. `Management.Providers.operational_configuration/3` moved into the store.
- Sealed: `Management.{Providers, ProviderAccounts, ProviderAccountGrants, ProviderCredentials, ProviderAudit, ProviderDeliveryCredentials}`, `Control.{ProviderEvents, ProviderCursors, PassPrediction, ElementSets, Ephemeris}`. `Control.Providers` is not sealed: the console calls `MissionProviderWrites` and `ProviderAccountGrantWrites` (C5 rows) directly.
- Consequence: C2 moves contacts to `Control.Contacts` and calls `Control.Providers.*` (`ProviderContext`, `ProviderError`, ...) and `Management.Providers`; `Control.Contacts.ProviderEvents` and `Control.ProviderEvents` share a short name (alias with `as:`).

## DEC-C4-2: Administered rows re-homed to management (C4)
- `ProviderDeliveryCredentials` and its Issuer and rows (MAP said control), `ProviderAccountRename` and `ProviderAccountRetirement` (folded into `ProviderAccounts`) are authorized by Policy and write management tables: management. `Reads.Ephemeris.Findings` (was `EphemerisFindings`) is a read over the ephemeris pairs for a screen: Reads. Rows edited in MAP.
- The old facade rows `Management.Providers` (C5) and `GroundNetworks` are deleted; the checker needs one row per module.
- Consequence: SP1 finds `generations/5` for the credential owner in `Management.ProviderDeliveryCredentials`; `Management.Comms.ProviderDeliveryListenerRead` is untouched.

## DEC-C4-3: Cross-feature queries moved to their owners (C4)
- `ProviderAccountRetirement` read mission-provider rows: `Providers.active_for_account/2` now owns the query. `ProviderCredentials` read audit rows: `ProviderAudit.recorded_since?/4` does. `Archived.archived_since/3` is `Providers.archived_since/3`. Same statements.
## DEC-C1-1: Feature layout of commanding (C1)
- Context: `Cadence.Commanding.*` (56 modules plus the 1217-line root), `Control.Commanding` (10 delegates and a `LegacyCommanding` alias), and `Management.Commanding` (3 delegates) were three halves of one feature.
- Choice: `Cadence.Management.Commanding` holds request validation (`RequestValidation`) and, under `Contracts`, the values and rules both planes apply: `CommandRequest`, `CommandApproval`, `ApprovedCommand`, `AuthoringIdentity`, `CommandPolicy` (the two-person rule, now also `approval_required?/4`) and `ArgumentDocument`. `Cadence.Control.Commanding` holds the rest: the request, approval, queue, attempt and verifier rows and stores, the release, lanes, dispatcher, verifier scheduler, groups, drafts and the process namespace (`Control.Commanding.ProcessNamespace`, DEC-ORCH-5.2). The root module `Cadence.Commanding` is `Cadence.Control.Commanding.Release`. `Cadence.Data.Commanding` holds the encoder, session admission and transmission, with `Contracts.TransmitCommand`.
- Consequence: no `Cadence.Commanding.*` module remains. `Management.Commanding` and `Control.Commanding` are real modules (no `defdelegate`, no `Legacy*` alias). `ReviewAccess` was folded into `Management.Commanding` (same code, same checks: `authorize/2`, `capabilities/1`).

## DEC-C1-2: The request and approval rows are control's; their values are management's contracts (C1, re-homes five rows)
- Context: MAP put `CommandRequestRow`, `CommandApprovalRow`, `RequestStore` and `LifecyclePolicy` in management. Every write to `command_requests` and `command_approvals` is control's (`Groups.GroupStore` inserts members and approvals; release, cancellation, expiry and the verifiers update the lifecycle), and `LifecyclePolicy` holds the queue-entry release guards. With the rows in management, 15 control modules referenced a management schema (`schema_internal`).
- Choice: rows, `RequestStore` and `LifecyclePolicy` go to `Control.Commanding.*` (MAP layers edited). The structs they read into (`CommandRequest`, `CommandApproval`) stay management's, as `Management.Commanding.Contracts.*`, because management validates a `CommandRequest` and `ApprovedCommand` is built from both. `CommandPolicy` (MAP: control) moves to management (`Contracts.CommandPolicy`): the brief puts policy in management and it is pure; control and the console apply it.
- Consequence: authorization is unchanged: who may request, approve or release is decided by the same `Management.Commanding.authorize/2`, `GroupDecision`'s self-approval and two-person checks and `CommandPolicy.evaluate/3`, none edited.

## DEC-C1-3: Management validates against a basis control hands in (C1; fixes the C1 baseline entry and C5's `CommandDrafts` entry)
- Context: `RequestValidation` read the active generation through `Reads.MissionModels.ActiveBasis` for the authoring snapshot, each target's basis, and the basis a stored request pinned. Management may depend only on platform and libraries.
- Choice: the command half of `ActiveBasis` moves to `Control.Commanding.ActiveBasis` (`with_command_catalog/3`, `command_catalog_snapshot/2`, `for_targets/2`, `fetch_command_runtime_basis/3`; the unused `for_target/2` is deleted). The generic half (`fetch_activation`, `applied_fleet`, `active_revision_id`) stays in `Reads.MissionModels.ActiveBasis`. `RequestValidation.prepare/3` and `validate_on_snapshot/4` take `bases_for` (`ActiveBasis.bases_for(snapshot)`), a function from the targets management read to each target's basis, because the targets come from management's own `FOR SHARE` read inside the transaction (the same shape as DEC-M2-3's `fetch_active`). The `resolve_basis*`, `resolve_keyed` and `pinned_plan_id` family (what a stored request runs against, used by release, the encoding preview, the brief and the command screens) moves to `Control.Commanding.RequestBasis`.
- Consequence: both baseline entries (C1 `RequestValidation -> ActiveBasis`, C5 `CommandDrafts -> ActiveBasis`) are gone. Behavior and statements are unchanged.

## DEC-C1-4: `Data.Runtime.Commanding` and `TransmitCommand` become `Data.Commanding` and its contract (C1, re-homes two RN rows)
- Context: the DAG says encoder and transmit go to data; the transmit request (`TransmitCommand`) and its executor (`Data.Runtime.Commanding`: encode, admit, transmit) were left in `Data.Runtime` by RN.
- Choice: `Cadence.Data.Runtime.Commanding` -> `Cadence.Data.Commanding` (top module), `Cadence.Data.Runtime.TransmitCommand` -> `Cadence.Data.Commanding.Contracts.TransmitCommand`, `Commanding.Encoder` -> `Data.Commanding.Encoder`. Control (`Release`) builds the request and calls the top module directly; `Control.Commanding.encode_command/admit_release/transmit_release_attempt` (a delegate chain) are deleted.
- Consequence: `Data.Commanding` is sealed. D-nodes that touch `Data.Runtime` internals see no change.

## DEC-C1-5: Top modules carry only what outsiders call; `Control.Commanding` is not sealed (C1)
- Choice: `Control.Commanding` keeps its real functions (prepared-send review and reconciliation, release resolution with its policy check) and gains the reads and entry points other features, Reads and the console call: `fetch_/list_command_requests`, `..._queue_entries`, `..._release_attempts`, `..._verifier_instances`, `newest_command_requests_by_pair`, `notify_release_target_available`, `evaluate_command_verifiers`, `evaluate_transport_command_verifiers`, `release_group_to_contact`. Internal callers (dispatcher, lane dispatcher, verifier scheduler, group release) call `Release` directly. `Management.Commanding` forwards `validate_request`, `prepare_validation` and `validate_prepared` (one line each, the B1 precedent) so control can call validation without naming `RequestValidation`.
- Not sealed: `Control.Commanding` has 32 outside references to internals (console: the group workflows `GroupSubmission`, `GroupDecision`, `GroupNotes`, `GroupAbort`, `GroupRelease`, `CommandDrafts`, `Groups.GroupStore`, `Groups.Validation`, `Groups.ExpiredGroupAttention`; Reads: `Groups.GroupStore` (8 files), `RequestBasis` (3), `Groups.{Waiting, AuditRecords, MemberCheck, CommandGroup, Validation}`, `ActiveBasis`, `ReleaseTargetGuard`, the queue entry and attempt structs). Sealing it means a top module of about 30 functions or moving the group screen reads to Reads; that is Z1's call with the console. `Management.Commanding` and `Data.Commanding` are sealed.

## DEC-C1-6: The queue lane advisory-lock identity keeps its old atom (C1)
- `QueueLaneLock.key/3` hashes `{:"Elixir.Cadence.Commanding.QueueLaneSequence", org, mission, lane}`. The move tool rewrote the atom; it is restored (`planes:keep-name`) so the lock key stays the one the sequence allocator and every running node already use.

## DEC-ORCH-14: C1 rulings (orchestrator, 2026-12-13)
- Confirmed: the C5 entry `CommandDrafts -> ActiveBasis` was fixed by the same redesign as C1's own, and stays removed.
- `Control.Commanding` stays unsealed. Z1 seals it by moving the group screen reads that reach `GroupStore` into Reads and giving the console workflows a top-module surface.
- The `Control.Providers` writes the console calls (C4's note) are C5's to surface; Z1 seals `Control.Providers` if C5 does not.
## DEC-B3-1: `Reads.Dashboards.Supervisor` is an Application sibling named by the composition (B3, DEC-ORCH-12.2)
- Choice: the frame cache, the source circuit breaker and the dashboard fact consumer are children of `Cadence.Reads.Dashboards.Supervisor`, started by `Cadence.Application` after `Cadence.Reads.Supervisor`. `RootComposition.dashboards_supervisor_name` names it (default the module), like `projections_supervisor_name`, so two roots can coexist in tests. The consumer still starts whenever `runtime_invalidation?` is on (DEC-B1-3); the cache and breaker keep their own enable flags.
- Consequence: `Reads.Supervisor` holds only the three fact consumers, the probe scheduler and the health children. A crash in either Reads supervisor restarts only that one.

## DEC-B3-2: `RuntimeCacheKey.plan` already embeds the document version (B3, confirms DEC-B1-3)
- The key's `document` part holds `document_version` (the `:document_version` option, else the document's `metadata.version`, which `Document.put_version/2` sets on every load) and a fingerprint of the whole document. A request for a new version therefore misses the old plan even before the asynchronous invalidation fact arrives; the fact only cleans. `runtime_cache_key_test` pins this with two documents that differ only in version.

## DEC-B3-3: `EffectiveInterval` is a Reads model (B3, DEC-ORCH-9)
- `Cadence.Reads.OperationalIntervals.EffectiveInterval`; MAP row re-homed from platform/EV to reads/B3.

## DEC-SP2-1: The SCID routes basis lives in `MissionAdmission`, not the coordinator (SP2)
- Context: SP-design 4.2 has the coordinator hold the basis beside `runtime_spec`. But a partition owner is started by the coordinator (inside its `ensure_partition_owner`), and reads what it needs at init from `MissionAdmission` (`{:partition_spec, key}`), because a call back into the coordinator would deadlock. The admission also outlives a coordinator restart, and losing it retires the execution tree (so a lost basis always comes with a re-apply, which pushes again).
- Choice: `MissionAdmission` holds the newest `ScidRoutesBasis` (`put_scid_routes/2`, newest `issued_at` wins, equal `content_sha256` is a no-op); `Missions.update_scid_routes/2` stores it and casts it to the running source-endpoint partitions; a partition reads `MissionAdmission.scid_routes/2` at init and at each activation. The cache no longer calls `{:active_sources, ...}` (deleted): control restricts the origins to the generation's sources when it builds.
- Consequence: no data-plane pull of any kind remains; `ScidRoutesCache` has no clock.

## DEC-SP2-2: Routes are pushed before the generation is applied (SP2)
- Context: the first partition used to get real routes at init. Partitions start lazily on the first batch, so a push after `GenerationApplied` leaves a window with routes that check nothing.
- Choice: `MissionRuntimeReconciler.apply_state` calls `Control.ScidRoutes.Reconciler.push/3` with the new `MissionRuntimeSpec` before `Missions.apply`. A push that fails does not fail the apply (a doubt refuses no frame); the clock retries. Test: `monitoring_replay_ids_e2e_test` "the first partition of a generation starts with its routes" (fails if the push is moved after the apply).
- Consequence: `Control.ScidRoutes.Reconciler` is a child of `Control.MissionRuntime`, before the mission reconciler.

## DEC-SP2-3: Refusals travel on a topic of their own (SP2)
- Context: `Data.Runtime.Facts` is one global topic carrying every persisted-record fact; a per-mission control owner subscribing to it would receive the whole runtime's traffic to find a rare event.
- Choice: `Facts.publish_scid_refused/1` and `subscribe_scid_refused/1` use the topic `{:cadence, :runtime, :scid_refused, mission_id}`. The partition publishes at most one `ScidRefused` per `retry_ms` (5 s) while frames keep being refused; the reconciler coalesces (1 s) and reads again only the refused endpoints.

## DEC-SP2-4: A craft's SCID edit triggers a push (SP2)
- Context: SP-design asked to verify whether the spacecraft write announces itself. It does: `:spacecraft_configuration_changed` through `ScopedReadUpdates`.
- Choice: the reconciler subscribes (once it knows the organization) and pushes every source endpoint again after a 1 s coalescing delay; the 60 s clock still covers relay-set edits (`write_relay` announces nothing).

## DEC-SP2-5: A replay is handed its routes in `ReplaySpec` (SP2)
- Context: `ReplaySession` hosts partition owners with no admission, which used to pull routes through the config key. Dropping the pull would have silently stopped relay routing in replays.
- Choice: `ReplaySpec.scid_routes` (a `ScidRoutesBasis` or nil), built by `Control.Replay` from the applied generation's sources as for the live runtime; `ReplaySession.process/3` takes `scid_routes:` and passes `scid_routes_basis:` to the owners it starts.

## DEC-SP-1: Listener authorization is a leased push, not a spec-only value (SP1)
- Context: ADR-025 section 6 says control builds a runtime spec with an exact basis. A listener's credential index must follow a revocation within seconds and a contact cannot restart to revoke a certificate, so a run-start spec alone is too static.
- Choice: control derives a `Data.ProviderAdapters.Contracts.ListenerAuthorization` (binding keys, verdict, leaves, `issued_at`, `lease_ms`, `content_sha256`), puts it in the spec at start and pushes it with `UpdateListenerAuthorization` while the contact runs. Data answers with `ListenerAuthorizationApplied` and reports what it holds with `ListenerAuthorizationStatus` (`listener_authorizations/1`). Control reconciles desired against applied: a tick every 30 s against a 60 s lease, the credential fact for the binding it names, and the mission's `:configuration_changed` and `:providers_changed` read updates. Data never reads management.
- Fail closed (DEC-ORCH-13.2): the lease is measured from receipt on the monotonic clock; a lapsed lease answers `:stale_index` to handshakes and drops a connected peer. A control outage over 60 s drops live listener peers, as a database outage did. The `ListenerAuthorization` moduledoc says so.
- Consequence: the adapter's periodic refresh timer, its PubSub subscriptions and `refresh/1` are gone. Cost per tick is one resolve (two statements) per distinct binding instead of two statements per adapter.

## DEC-SP-2: The authorization is outside the spec's content hash (SP1)
- Context: `RealizedContactRuntimeSpec.content_sha256` is the identity of the exact static content.
- Choice: `listener_authorizations` (provider binding id to authorization) is dropped from the hash in `new/1`. A lease renewal or a revocation is a new authorization, not a new spec, so it never changes the spec's identity or restarts a contact.
- Consequence: two specs with equal hashes may carry different authorizations. Data trusts an authorization by its own identity (`content_sha256`, `issued_at`) and its binding keys, never by the spec's.

## DEC-SP-3: Revocation is sticky and ordered by `issued_at` (SP1)
- Context: pushes can be duplicated (several nodes run a reconciler), delayed or reordered. Management never un-revokes a generation; a reissue is a new fingerprint.
- Choice: the adapter ignores a push older than the one it holds (`:ignored_older`), renews on equal content, and records every fingerprint revoked in any push it sees, even an older one. A recorded fingerprint is refused (`:revoked`) for the life of the adapter, whatever a later push says. An authorization for another organization, mission, binding or credential is `:rejected_mismatch` and changes nothing. An initial authorization whose lease already lapsed on the wall clock (an adapter restart re-runs its start options) is not installed: the listener refuses until control's next push.
- Consequence: behaviour is the same or stricter than the database read: a revoked fingerprint is never re-granted, and an adapter restart can wait up to one tick (30 s) for its authorization instead of reading it at once. Follow-up: `PathCoordinator` could hand a restarted adapter the latest authorization it was pushed.

## DEC-SP-4: Rules for the sanctioned data-owned behaviour (SP1, from the SP design)
- Context: `Data.Runtime.SessionQualification` (`config :cadence, :uplink_session_policy`) lets data ask control to verify provider evidence synchronously. DEC-ORCH-13.4 keeps it.
- Choice, enforced by Z1: (a) the behaviour module lives in data; (b) the data call site names only the behaviour, never a control module; (c) a config key may hold a module of another layer only if the behaviour's moduledoc documents it. `:scid_routes` fails (a) and (c) and is replaced by SP2's push.
- Consequence: no code change in SP1.

## DEC-SP-5: SCID routes are pushed (SP1 records, SP2 implements)
- Context and choice as DEC-ORCH-13.3: control pushes `ScidRoutesBasis`; the partition owners read it locally; `config :cadence, :scid_routes` is deleted.
- Consequence: SP1 touches none of it.

## DEC-SP-6: The credential generations read lives with the credential owner, and its liveness rule is one contract function (SP1)
- Context: the six-table SQL (credential, mission provider, grant, account, generations) was `Management.Comms.ProviderDeliveryListenerRead.generations/5`. It reads tables of three management features by string and must stay one statement (DEC-ORCH-8).
- Choice: `Management.ProviderDeliveryCredentials.generations/5`, a function on the sealed top module, returns `Contracts.CredentialGeneration` rows from the same single statement, because the question it answers ("which certificates may this binding's listener accept") is the credential's. `CredentialGeneration.valid_until/1` and `live?/2` are the one rule for a generation's end (current: expiry; previous: the earlier of expiry and overlap end; unknown bound: never live). `Management.Comms.check_binding/5` and control's `Eligibility` both use it, instead of one copy per layer. A previous generation with no overlap end is now refused (it crashed before), which is stricter.
- `Management.Comms` (new top module) owns `transport/3` (the active transport version for a binding, `Contracts.ListenerTransport`) and `check_binding/5`. `ProviderDeliveryListenerRead` is deleted. The fact is `Management.ProviderDeliveryCredentials.Contracts.Facts` (`{:delivery_credentials_changed, filters}` on the EventBus), published after issue, rotate and revoke beside the existing `:provider_delivery_credentials_changed` read update, which stays for Reads.
- Consequence: the SQL still reads provider, grant and account tables by string. Z1's string-table check should flag it; a Reads or owner-side view could replace it later without changing callers.
## DEC-C3-1: Feature layout of contact planning (C3)
- Context: `Cadence.ContactPlanning.*` (80 modules) was one feature with its rows in `Management.Contacts.Store` and `Control.Contacts.Store` (C5 rows) and its handoff and result persistence in `Management.Contacts`.
- Choice: two features, named for what they do. `Cadence.Management.ContactPlanning` holds what operators author and what is stored about it: requirements and templates (with their versions, schema and targets), contact plans, plan versions and approvals, fleet planning policies and their narrowing, planning runs and their results (`PlanningResults`, `FleetSnapshotReader`), repair links, automation grants (decisions, review, narrowing, suspension, separation), the fleet optimizer (pure scoring, kept with the policy it applies), and the rows (`Store.*Row`). `Cadence.Control.ContactPlanning` holds what runs: the planner, fleet planner and search, fleet automation and its actions, repairs (`FleetRepairs`, `RepairChain`, `RepairPairing`), plan executions and execution items, booking outcomes, and the two rows control writes (`Store.ContactPlanExecutionItemRow`, `Store.FleetAutomationActionRow`). Sub-modules keep their names; no sub-feature split (a schema is internal to its feature, DEC-ORCH-5.5, and the plan, requirement and run stores join each other's rows).
- Consequence: `Cadence.ContactPlanning.*` is empty. MAP layers were right (management 66, control 14); no row of the 80 changed layer. Tests moved with their modules; six tests with no module of the same name got explicit rules (manifest). `Management.Contacts` (C2's 16-delegate facade) is untouched except that the tool rewrote its aliases.

## DEC-C3-2: Planning rows and the approved-plan handoff re-homed from the contacts folders (C3, re-homes 28 C5 rows)
- Context: all 25 files in `Management.Contacts.Store` (21 rows plus `PlanDemandCounts`, `TemplateDayCounts`), `Management.Contacts.{ApprovedContactPlan, PlanningResults, FleetSnapshotReader}` and two rows in `Control.Contacts.Store` belong to planning. Left there, every planning module referenced another feature's schema (`schema_internal`).
- Choice: management rows to `Management.ContactPlanning.Store.*`, control rows to `Control.ContactPlanning.Store.*`, `PlanningResults` and `FleetSnapshotReader` to `Management.ContactPlanning`, and the approved-plan handoff `Management.Contacts.ApprovedContactPlan` to `Management.ContactPlanning.Contracts.ApprovedContactPlan` (control consumes it; the handoff is a contact-planning artifact, not a contacts one). MAP node tags edited C5 to C3. C2 should not look for these under `Management.Contacts`; its facade's `ApprovedContactPlan` alias already points at the new name.
- Consequence: `Management.Contacts.Store` now holds nothing of planning; `Control.Contacts.Store` keeps only the reservation and provider-change rows (C2).

## DEC-C3-3: The operation and submission records are their own schema modules (C3)
- Context: `PlanOperations`, `GrantOperations` and `PlanSubmissions` were the Ecto schema and the logic in one module, so the three control modules that call them (`Control.PlanApproval`, `PlanResubmission`, `PlanningGrantDecisions`) were `schema_internal` edges.
- Choice: the schemas are `Store.PlanOperationRow`, `Store.GrantOperationRow`, `Store.PlanSubmissionRow` (fields, `@primary_key` and table unchanged); the three modules keep their functions and call the row. No statement changed, no authorization changed (idempotency digests and the compare rules are as they were).

## DEC-C3-4: `Control.ContactPlanning` is sealed with seven forwards; `Management.ContactPlanning` is not (C3)
- Control: outsiders used `RepairChain` (5 functions, from Reads and the console), `FleetRepairs.next_attempt`, `ContactPlanExecutions.list` and `Planner.list_snapshots`. The top module forwards the first three groups (`load_repair_chain`, `lost_bookings`, `repair_source_run`, `repair_review_passes`, `repair_replacements`, `next_repair_attempt`, `execution_items`); `PlanAlternatives` (Reads) now calls `Management.ContactPlanning.PlanningResults` directly instead of the planner's pass-through. Sealed.
- Management: not sealed. 132 references reach 48 internal modules: 46 from `Control.ContactPlanning` itself (planner and fleet planner use the plan, requirement, policy and run stores), about 50 from the C5 workflow modules `Control.{PlanApproval, PlanResubmission, PlanConfirmation, PlanSkippedPasses, Planning*, Scheduling}`, 26 from Reads and 10 from the console. A top module for them would be 40 forwards, the shape ADR-025 section 4 is meant to avoid. The right move is Z1/C5: fold the `Control.Plan*`/`Control.Planning*` workflows into this feature (their approval parts are management acts), give the console a small top-module surface, move the value structs the console names (`ContactPlan`, `AutomationGrant`, ...) into `Contracts`, then seal.
- Not in scope and unchanged: who may approve a plan or issue, narrow, suspend or resume a grant (`ContactPlanApprovals`, `AutomationGrants`, `GrantSeparation`, `GrantSuspension`, `PolicyNarrowing`); the files moved verbatim.

## DEC-C7-1: Feature layout of data sources (C7)
- Context: `Cadence.DataSources.*` (13 modules plus two contract modules), `Management.DataSources` (a 39-delegate facade over `Store`, `Inventory` and `Credentials`), `Projections.DataSources.Health` and the control probe modules were one feature split across four namespaces.
- Choice: management `Management.DataSources` is the definition store itself (the old `Store` module renamed to the top; the facade file is deleted, no delegate remains; its rows stay `Store.*Row`). Under it: `Lifecycle`, `ExecutionPolicy`, and `Contracts.{DataSourceEvent, Facts, ProbePolicy, SourceProbe, OperationalEvents}`. Credentials are their own feature, `Management.DataSourceCredentials` (top = the old `Credentials`, with its resolvers, rows and `SourceCredentialEvent`). Data: `Data.SourceHealth` (the old `Projections.DataSources.Health`, rows `EventRow`/`StatusRow`, `Contracts.{SourceHealthEvent, SourceHealthStatus}`), `Data.SourceWatermarks.Contracts.{SourceWatermark, SourceWatermarkEvent, SourceWatermarkStatus}` beside D1's store, and `Data.SourceState.Contracts.{SourceCapabilities, SourceStateEvents, Facts}`. Control: `Control.DataSources` (probe boundary, unchanged API except the deleted wrapper below), `ProbeScheduler`, `DeploymentStatus`.
- Value types stay where the L1 design put them (data and management, not library): `SourceCapabilities`, health and watermark types are produced by data and read by Reads; `SourceProbe` and `ProbePolicy` are management contracts that control applies.
- Deleted: `Control.DataSources.record_health_observation/2` (a wrapper over `Data.SourceHealth.record_source_health/2`; its one caller, `dev/sre_observability_demo.exs`, calls the data function). `Reads.DataSources` keeps its `defdelegate`s (R1's row; it is the Reads boundary over all three planes plus the watermark flush) and now delegates to `Inventory`, `Credentials` and the data modules directly. Z1 may collapse it.

## DEC-C7-2: One data fact topic for source health and watermarks (C7, folds DEC-D1-1's two topics)
- Context: health facts were published on the management-owned `{:cadence, :data_sources, :facts}` topic, which made `Health -> DataSources.Facts` a data -> management edge once health became data; D1 had already given watermarks a topic of their own.
- Choice: `Cadence.Data.SourceState.Contracts.Facts`, topic `{:cadence, :source_state, :facts}`, carries `SourceHealthEvent` and `SourceWatermarkEvent` (the two data owners publish through it; the facts are told apart by struct). `Management.DataSources.Contracts.Facts` keeps `{:cadence, :data_sources, :facts}` for `DataSourceEvent` (definition and binding changes). The dashboards' `RuntimeFactConsumer` subscribes to both (it already subscribed to two). Tests that waited for a health event on the data-sources topic wait on the state topic (forwarders in `data_sources_probe_test` and `probe_scheduler_test` subscribe to both).
- Consequence: any out-of-tree subscriber to `{:cadence, :source_watermarks, :facts}` or to health facts on `{:cadence, :data_sources, :facts}` must move; none exists in the repo.

## DEC-C7-3: The console write use cases and the platform-binding switch are control; `Inventory` is a Reads module (C7, re-homes four rows)
- Context: MAP (DEC-ORCH-5.4) put `Writes` and `PlatformBindings` in management. `Writes` authorizes a scope, then calls the definition store, credentials, `Control.DataSources.probe` and `Control.ManagedResources`; `PlatformBindings` counts the blast radius of a switch from missions, bindings and live provider reservations. A management module may not call control, and both execute operator intent against other features.
- Choice: `Cadence.Control.DataSourceWrites` and `Cadence.Control.PlatformBindings`, one-module features (the top module is the store, as C4's `ProviderAccountDetail`), called by the two console controllers. The one query that read management's binding rows is `Management.DataSources.mission_ids_with_active_binding/2` (same statement). `Management.DataSources.Inventory` (paged reads of four management tables for the screens) is `Cadence.Reads.DataSources.Inventory`: a Reads module may read any schema (DEC-ORCH-8).
- Consequence: MAP rows `Writes`, `PlatformBindings` (adapter/management to control) and `Inventory` (management to reads) edited. No statement or authorization changed. `ProviderReservations.live_on/2` is C2's (control); C2 keeps the name or updates this one call.

## DEC-C7-4: The probe scheduler starts under `Control.Supervisor` (C7)
- Context: `Reads.Supervisor` started `ProbeScheduler`, so Reads supervised a control process that calls control and writes health (a Reads -> control start, and the baselined `ProbeScheduler -> Reads.DataSources` edge was the scheduler listing sources through Reads).
- Choice: `Control.Supervisor` starts it among the shared resources (same config key `data_source_probe_scheduler`, same `enabled?` gate); the scheduler lists sources through `Management.DataSources.list_data_sources/2`. It starts with `start_shared_resources?`, as the other control schedulers do.
## DEC-C5-1: Feature layout of activations and the old plane folders (C5)
- Context: `Cadence.Activations.*` (the generation ledger), `Control.Activations.*` (the executor) and about 60 loose `Control.*` modules were features only by accident of naming; `Control.Contacts`, `Management.Contacts` and the `Cadence.Contacts.*` rows belong to C2 and were not touched.
- Choice (manifest `scripts/C5/moves.txt`): `Control.ActivationGenerations` (the old `Activations`: records, active basis, `Receipts`, `SpacecraftAdmission`, facts, `Contracts.{BindingSetActivation, Facts, OperationalEvents}`) and `Control.ActivationExecution` (the old `Control.Activations`: apply, approval, preflight, resume, lock, `Execution`, `ExecutionRow`); `Control.ActivationRequests` and `Management.Activations` keep their names. Mission models: `Control.ModelPromotion` (the old `MissionModelPromotion`) with `ApprovalGate`, `Withdrawal`, `WithdrawnPins`, `SpacecraftBindings`. Mission runtime: `Control.Missions` with `MissionRuntime`, `Reconciler`, `RuntimeStatus`, `RuntimeGauges`, `Recovery`. Change sets: `Control.Configuration` with `Generation`, `Rollback`, `Selections`, `Switches`, `Apids`, `ConfigUsers`, `MonitoringGeneration`, `MonitoringPolicyKind`, `LimitDefinitionKind`, `AuthoredVersions`, `SpacecraftOps`, `SpacecraftTraffic`, `ScidSharing`. Commanding: `Control.Commanding.{Brief, EncodingPreview, ContactFactConsumer}`. `Control.UplinkQualification.Session`. Management: `Settings.{ApprovalAccess, ConfigurationSection, PassReviewSection, ConsoleSettings, History}`, `Comms.Transports` and `Comms.ConfigKinds.Transport`, `ManagedResources.Contracts.ManagedResourceRequest`. One-module features that were already in feature form stay as they are (`Alarms`, `Ingress`, `DerivedTelemetry`, `ManagedResources`, `ScidRoutes`, `UplinkReadiness`, `PassResultsCloseOut`, `RuntimeFactConsumer`, the provider account presenters).
- Consequence: `Cadence.Activations` and the `Control.Activations` namespace's old contents are gone. `ActivationExecution.ExecutionLock.key/1` keeps the old module atom in its hash (`planes:keep-name`), as C1's queue lane did, so nodes on old and new code contend for one advisory lock. Delegates deleted: `Control.DerivedTelemetry.{fetch_run, execute_enqueued_run}` (the job handler config names `Data.DerivedTelemetry`), `Control.Configuration.permissions` (callers use `Management.Configuration.Access`), `Control.MissionModelPromotion.manifest` (callers use `Management.MissionModels`), `Control.ManagedResources.{list_managed_questdb_runs, list_tsdb_backend_runs, enqueue_managed_questdb}` (callers use the job modules), `Management.ManagedResources.{fetch_data_source, list_data_sources}`. `Configuration.Generation.switch_impact/3` is a one-line function, not a delegate, because management's switch compatibility check calls it through the `:configuration_generation` config key (the same inversion the other `*_impact` reads use; Z1's config-key rule covers it).

## DEC-C5-2: Plan approval and confirmation run in control; the rest of the planning workflows are authoring (C5, DEC-C3-4)
- Context: DEC-C3-4 asked for the `Control.{PlanApproval, PlanResubmission, PlanConfirmation, PlanSkippedPasses, Planning*, Scheduling}` workflows to fold into contact planning, as each module's behaviour dictates.
- Choice: management (they touch only management and platform): `PlanResubmission`, `SkippedPasses` (was `PlanSkippedPasses`), `PlanningGrants`, `PlanningGrantDecisions`, `PlanningOperations`, `PlanningPolicy`, `PlanningRequirements` (+ `Schema`), `PlanningTemplates`, all under `Management.ContactPlanning`. Control: `PlanApproval` (one transaction that records the approval through `ContactPlanApprovals` and accepts the plan's execution items through `Control.Contacts.approve_and_accept_plan`) and `PlanConfirmation` (the confirmation window over execution items) under `Control.ContactPlanning`. `Scheduling` is folded into the `Control.ContactPlanning` top module as real functions (the console's draft, edit, submit, approve, execute and plan-state use cases), with two forwards for the confirmation view (`confirmation_detail/4`, `booking_item/4`), so the console calls only the top module and `Control.ContactPlanning` stays sealed. Nine MAP rows edited control to management.
- Authorization is unchanged: who may approve a plan is still `ContactPlanApprovals` and `Policy` (`:approve_contact_plans`, a person only, the submitter and the version's authors refused under 'independent'); grants are still decided by `AutomationGrants`, `GrantSeparation` and `GrantSuspension`. No function body in a moved workflow was edited except the `Scheduling` merge.

## DEC-C5-3: Management.ContactPlanning gets its value structs in Contracts and is not sealed (C5, DEC-C3-4)
- Choice: the plain structs other layers hold (`ContactPlan`, `ContactPlanVersion`, `ContactPlanApproval`, `FleetPlanningRun`, `ContactPlanningRun`, `ContactOpportunitySnapshot`, `AutomationGrant`, `FleetAutomationAction`, `ContactRequirement`, `ContactRequirementVersion`, `ContactRequirementTemplate`, `ConfirmationWindow`, `ContentHash`, `OpportunityCapability`) are `Contracts.*` (manifest `moves3.txt`).
- Not sealed: after the folds and the move, outside layers still reach the plan, requirement, policy, run and template stores and their helpers (about 60 references from `Control.ContactPlanning`'s planner and fleet planner, about 25 from Reads, 15 from the console). A top module for them would be the 40-forward shape ADR-025 section 4 is meant to avoid, and the control half genuinely drives those stores. Z1 decides between a top module of the stores' keyed reads and a Reads/Control split of the planner's queries.

## DEC-C5-4: The provider write use cases leave `Control.Providers`; it is sealed (C5, DEC-ORCH-14)
- Choice: `Control.Providers.MissionProviderWrites` becomes the feature `Control.MissionProviders` (with `Archive`, `Registration`) and `ProviderAccountGrantWrites` becomes `Control.ProviderGrants` (with `Operations`), as C7 did for `DataSourceWrites`. The console calls those tops; `Control.Providers` is the provider boundary only and is sealed together with both.
- Consequence: C2's `Cadence.Contacts.*` modules call `Control.Providers.ProviderContext`, `ProviderError` and friends; once they sit under `Control.Contacts` that is same-layer and allowed.

## DEC-C5-5: Features sealed, and what blocks the others (C5)
- Sealed: `Control.{Providers, MissionProviders, ProviderGrants, ActivationGenerations, ActivationRequests, Configuration, Missions, ModelPromotion, SpacecraftConfiguration, UplinkQualification, DerivedTelemetry, ManagedResources, Alarms, Ingress, ScidRoutes}`, `Management.{Activations, Settings, ManagedResources}`. Top modules carry only the calls other layers make (`ActivationGenerations.{latest_receipt, receipt_timeline, revision_at, revisions_at}`, `Management.Activations.{requests_page, fetch_in_mission, latest_decisions}`, `Missions.{runtime_gauges, runtime_status, runtime_status_reason}`, `Configuration.{rollback_preview, rollback_stage, prepare_spacecraft_ops}`, `SpacecraftConfiguration.active_configuration`, `Settings.{console_view, save_console_section}`, `ModelPromotion.{withdrawn_pins, withdrawn_basis, withdrawn_affected, revision_running?, default_baseline, withdraw_approval}`), each one line.
- Not sealed: `Control.ActivationExecution` (`Reads.Attention` names `ApplyAttention` as an attention source module) and `Control.UplinkReadiness` (names `Attention` the same way, plus five Reads callers of `Groups`). Both need the attention-source behaviour to live where Reads and the planes can both name it; that is Z1's. `Management.ContactPlanning` (DEC-C5-3), `Control.Commanding` (DEC-ORCH-14) and `Management.Comms` (M2) stay as they were.
## DEC-C2-1: Feature layout of contacts (C2)
- Context: `Cadence.Contacts.*` (101 modules) mixed authored setup, bookings and the runtime handoff, and the root `Cadence.Contacts` plus `Management.Contacts` and `Control.Contacts` were three overlapping facades.
- Choice: `Cadence.Management.Contacts` holds profiles, path templates, link assignments and their stores and rows (with `ProfileStore`, `PathTemplateStore`, `LinkAssignmentStore` internal); `Cadence.Control.Contacts` holds scheduled and realized contacts and their lifecycle and scheduler, provider reservations, changes, change approvals, booking, scheduling, provider clients, the reconciler, single bookings, passes and the settlement and journal work, with `Contracts.{Facts, OperationalEvents}`; `Cadence.Data.Contacts` holds only the combined downlink records, as `Contracts.*`. No `Cadence.Contacts.*` module remains.
- Re-homed: 11 attention queries to Reads (DEC-C2-3); `Facts` to `Control.Contacts.Contracts.Facts` (the topic atom `{:cadence, :contacts, :facts}` is unchanged); the C5 rows `Control.Contacts.{ProviderEvents, ProviderGrants, Store.*}` retagged to C2.
- Consequence: C4's `as: Inbox` alias for `Control.Contacts.ProviderEvents` vs `Control.ProviderEvents` is kept. Tests moved with their modules (nested test modules and tests with no module of the same name have explicit rules in `scripts/C2/moves.txt`).

## DEC-C2-2: The facades are gone; `Control.Contacts.Runtime` and `ApprovedPlans` are new (C2)
- `Management.Contacts` (16 delegates, two real functions) is deleted: callers call `ContactPlans`, `ContactRequirements`, `ContactPlanApprovals`, `AutomationGrants` and `Store.PlanDemandCounts` of `Management.ContactPlanning`. The two real functions (`fetch_approved_plan`, `approve_plan`) are `Management.ContactPlanning.ApprovedPlans.{fetch, approve}` (same code; the approved-plan handoff is planning's).
- The root `Cadence.Contacts` is split: its profile/template/assignment functions are the new real `Management.Contacts`; its contact lifecycle functions merge into `Control.Contacts`. The old `Control.Contacts` delegates (`contact_summary`, `list_provider_reservations_in_window`, `uplink_leg_dropped?`, `uplink_drops`, `approve/reject/acknowledge_provider_change`, `fetch_provider_reservation`, the revision reads) are deleted; callers call `ProviderReservations`, `UplinkLegs`, `ProviderChangeApprovals`, `ScheduledContactRevisions`.
- The old `Control.Contacts` runtime handoff (`runtime_spec`, start, stop, quiesce, the journal and listener questions) was named like the lifecycle functions it would now share a module with (`start_realized_contact/1`, `stop_realized_contact/2` mean different things), so it is `Control.Contacts.Runtime`. Control internals already aliased it `as: Runtime`.
- Consequence: the SP1 hook in `runtime_spec/2` (`DeliveryListeners.authorizations_for_contact/1`) is unchanged, now in `Runtime`.

## DEC-C2-3: Attention queries are Reads, except the two that control calls or that write (C2)
- Context: each `*Attention` module is "the X source of the mission attention read": a screen query. Reads already holds `MissionRuntimeAttention`, `PlanCoverageAttention` and others.
- Choice: to Reads (`Cadence.Reads.<Name>`): `ArchiveQuarantineAttention`, `ContactSettlementAttention`, `ContactStartAttention` (+ `Passes`, `Unrealized`), `IngressBackpressureAttention`, `JobOutcomeUnknownAttention` (+ `JobOutcomeWords`, its phrases), `PassReleaseAttention`, `ProviderChangeAttention`, `ScidMismatchAttention`. No plane module called any of them.
- Stay in control: `ListenerRefusalAttention` (the contact settler records `settlement_document/2`, and `Control.Contacts.Runtime` asks `second_connections_refused/3`) and `BookingResolutions.Attention` (it also acknowledges and resolves a conflict: writes and an authorization check).
- Consequence: Z1 may split the two into a read half and a write half.

## DEC-C2-4: `KnownAtom` is split by owner; management reads adapter and family keys through `ExtensionCatalog` (C2)
- Context: all seven baselined edges were management structs calling one `KnownAtom` that belonged to control. No function was used by both sides: directions, selection roles, target scopes, versioned states and the two registry-backed keys are setup vocabulary; contact intents, lifecycle states, clock modes, action kinds and reservation states are control's. The adapter and transport-family keys came from the data plane's registries.
- Choice: `Management.Contacts.KnownAtom` and `Control.Contacts.KnownAtom`. The two registry-backed keys come from `ExtensionCatalog.provider_adapter_keys/0` and `transport_family_keys/0` (composition, as management's other registry reads do, DEC-L2d-1); they call `Data.ProviderAdapters.adapter_keys/0` and `Data.Capabilities.Registry.transport_family_keys/0`, same lists as before. No library package was needed.
- Consequence: 7 baseline entries removed. A new adapter or family key registers in the data registry only.

## DEC-C2-5: Sealed: `Management.Contacts`, `Data.Contacts`, `Data.ProviderAdapters`; not sealed: `Control.Contacts` (C2)
- Management: the seven setup structs are `Management.Contacts.Contracts.*` (manifest `moves2.txt`); the stores stay internal. Control's contact configuration (`ContactRuntimeConfig`, route pins, uplink legs) read nine more things through the top module, as one-line forwards: `fetch_link_assignments/3`, `fetch_pinned_link_assignments/3`, `fetch_path_template_versions/3`, `fetch_path_template_ref/3`, `load_path_template_refs/3`, `fetch_loaded_path_template_ref/2`, `resolve_path_template/1`, `resolve_path_templates/1`, `path_template_refs/3`, `fetch_provider_profiles/3`.
- Data: the combined downlink records are `Data.Contacts.Contracts.*`; `Data.ProviderAdapters` gained `adapter_keys/0` and `own_listener?/3` (control's `ListenerOverlap` asked the TCP adapter). Other data features still reach its internals (`Data.Runtime.ProfileAcceptor` uses `InboundSocket`); the seal applies across layers only, so that is data-internal.
- Control: not sealed. About 70 outside references reach internals (Reads and the console use `ProviderReservations`, `RealizedContact`, `SingleBookings`, `UplinkPasses`, the rows). Sealing needs the screen reads in Reads (Z1).
## DEC-C2-6: The restarted-adapter authorization follow-up is not implemented (C2, SP1 note 5)
- Context: SP1 noted that a restarted listener adapter gets the (possibly lapsed) authorization of the spec, so it refuses peers for up to one control tick. `PathCoordinator` could hand it the latest pushed one.
- Why not: the adapter is a child of the path's `DynamicSupervisor` with a static child spec, so the supervisor restarts it with the spec's authorization and the coordinator takes no part. Giving it the latest push means either (a) the coordinator owns provider restarts (`restart: :temporary`, monitor, restart with its own latest authorization), which changes the supervision of every provider adapter, or (b) the coordinator re-pushes with `update_listener_authorization` after the restart, which measures the lease from receipt and would grant a fresh 60 s to a push that control issued minutes ago, defeating the wall-clock lapse rule of DEC-SP-3. Neither fits in a contacts split without changing fail-closed behavior or supervision.
- Consequence: unchanged from SP1 (refuses until control's next push, at most 30 s). A later data node can do (a): record the latest applied authorization per binding in the coordinator and start the adapter itself, with a restart test.

## DEC-ORCH-15: Listener restart re-authorization is a follow-up node (orchestrator, 2026-12-13)
- C2 deferred SP1's note 5 (DEC-C2-6). Both of its routes were wrong: making the coordinator supervise providers, or re-pushing a stale authorization with a fresh lease.
- Fix: a restarted listener adapter publishes a typed "listener started" observation, and `Control.DeliveryListeners.Reconciler` pushes on it at once. The 30 s refusal window becomes a round-trip. Scheduled as node BF-1 after C5.

## DEC-BF1-1: A listener adapter announces its start; the reconciler pushes on it (BF-1, DEC-ORCH-15)
- Context: a listener adapter restarted by its `DynamicSupervisor` holds only the authorization of its static spec, usually lapsed, and refused peers until control's next 30 s tick (DEC-SP-3, DEC-C2-6).
- Choice: `Data.ProviderAdapters.Contracts.ListenerStarted` (`mission_id`, `status` as `ListenerAuthorizationStatus`, so it names the contact, path, binding and the held `content_sha256`/`issued_at` or nil) is published on a per-mission platform event bus topic from the adapter's `handle_continue` after `init` (first start and every restart, managed listeners only). `Reconciler` subscribes for its mission, coalesces announcements that arrive together into one observation (`listener_authorizations`), resolves once per distinct binding and pushes only to the announced adapters, with causation `"started"`.
- Unchanged: the lease rule (starts at receipt of control's push, DEC-SP-3), sticky revocation, fail-closed verdicts, supervision (the coordinator still does not own providers), and no stale authorization is re-pushed with a fresh lease: the push is freshly resolved from management. Data publishes a data-owned type and depends on neither control nor management. A lost announcement is repaired by the tick.
- Consequence: the refusal window after a restart is one round trip (resolve plus push). Revoked fingerprints are re-learned from the fresh push, not from the lost adapter's memory.

## DEC-ORCH-16: Z1 becomes a design node; Z2 and T1 start before it (orchestrator, 2026-12-13)
- After C5 the wrong-way baseline is empty, but 776 unsealed cross-layer edges remain. Sealing every feature (DEC-ORCH-5.1) is larger than one node. Z1 is now a ◆ design that measures the unsealed edges per feature and plans Z1a (strict checker) plus seal nodes.
- Every layer and feature already has its final name, so Z2 (docs) and T1 (per-layer suites) run alongside Z1's design. Z2 gets a short touch-up after the seal nodes.

## DEC-ORCH-17.1: Reads gets no internal-function exemption (orchestrator, 2026-12-13)
- Z1 design approved. A `<Feature>.Queries.*` surface needs the orchestrator's approval case by case; a seal node that wants one stops and asks, and it is logged as an ADR-025 section 4 amendment.

## DEC-ORCH-17.2: Reads features are never sealed; `DashboardBoundary` is dropped (orchestrator, 2026-12-13)

## DEC-ORCH-17.3: Platform is sealed (orchestrator, 2026-12-13)
- Z1-S1 seals it with the one-module features as designed: stage 2 extracts `cadence_platform`, which needs a stable surface.

## DEC-ORCH-17.4: `Platform.Policy` is a one-module feature (orchestrator, 2026-12-13)

## DEC-ORCH-17.5: ContactPlanning direction is a working hypothesis (orchestrator, 2026-12-13)
- Run lifecycle to control, one `PlanningBasis`. S5 delivers `Z1-S5-design.md` and stops for review. Approval and grant authorization must not change.

## DEC-ORCH-17.6: Extension registries go through a Platform port (orchestrator, 2026-12-13)
- `Platform.ExtensionPorts` with config key `:extension_ports`, implemented by composition (Z1c). The laundering accepted in DEC-ORCH-9 ends.

## DEC-ORCH-17.7: Seal nodes wait for Z1a (orchestrator, 2026-12-13)
- They use the inverted `unsealed_features.txt`; each deletes its own lines. Z2b follows Z1z and T1 (touch-up list in `nodes/Z2.md`); MS2 depends on Z1z, Z2b and T1.
## DEC-T1-1: How a test file gets its layer (T1)
- Context: after the moves, 107 of 820 `apps/cadence` test files sat in legacy folders (`configuration`, `governance`, `spacecraft`, `catalog`, `mission_models`, `telemetry`, ...) or at the top of `test/cadence`.
- Choice: a test file stays in the layer folder it is in (its subject is that layer, even when it sets up others). A stray file goes to the layer that owns more than half of its non-Platform `Cadence.<Layer>.` references; with no such majority it goes to `test/cadence/integration/` (it genuinely drives several layers); with only Platform references it goes to platform. Hand rulings: `semantic_runtime_*`, `capability/definition_registry`, and the questdb mix task -> data; `root_composition`, `architecture_runtime_guard` -> integration (they read the whole composition or source tree); the provisioning mix task -> control; the extensions check -> platform. Result: platform 78, management 167, data 185, control 139, reads 232, integration 19 files; no test file outside a layer root.
- Test modules were renamed `Cadence.<Layer>.<old name>` (module names that already carried a layer keep it); five `__DIR__`-relative paths were deepened by one level. Not done with `move.exs`: these are file relocations whose old module names no one else references.
- Consequence: `mix test.<layer>` runs `test/cadence/<layer>/` and misses `integration/`, which runs under plain `mix test`.

## DEC-T1-2: Platform starts its two ETS owners; Management has no process (T1)
- Context: `Management.Supervisor` started `Platform.Accounts.AttemptLimit` and `Platform.Auth.MissionOrganizationCache`, both Platform modules, so "Platform alone" was not bootable (Policy and sign-in need them) and "Management with Platform" proved nothing.
- Choice: `RootComposition`'s platform children (both the default list and the configured one) start them. `Management.Supervisor` stays with no children, documented, so the layer keeps a restart domain and a boot check.
- Consequence: the first management process goes in `Management.Supervisor.init/1`.

## DEC-T1-3: Boot suites stay in `plane_test/<layer>/`, run with the app not started (T1)
- Context: a boot test must run with `:cadence` not started, so it cannot live in `test/cadence/<layer>/` (which runs with the app up).
- Choice: `plane_test/{platform,management,data,control,reads}` (reads replaces projections). `Cadence.BootIsolation` (test support) starts the declared set of layers (ADR-025 section 2) and asserts no other layer's supervisor is up. `mix test.<layer>` = `test/cadence/<layer>/` then `plane_test/<layer>/`; `mix test.planes` = the five `plane_test` runs (CI's "Plane tests" step is unchanged). `test.projections` is gone.
- `RuntimeCase` takes `layers: [...]`: without the app (plane mode) it starts just those layers and the sandbox; with the app up the option does nothing. SP1 note 4 is done: `data/provider_adapters/inbound_delivery_tls_test.exs` runs on Platform + Data only, and is in `plane_test_paths(:data)`.

## DEC-ORCH-18: Z1-S5 ContactPlanning design approved (orchestrator, 2026-12-13)
- 18.1: `Management.ContactPlanning` is three features: A `Management.ContactPlanning` (plans, approvals, handoff, results), B `Management.ContactRequirements`, C `Management.PlanningPolicies`. Supersedes the no-sub-feature line of DEC-C3-1. B and C are born sealed.
- 18.2: A's top module at 35 is accepted. No `PlanningResults` carve: `ContactPlans.create` keeps its joins inside one feature.
- 18.3: DEC-C5-2 is reversed for `PlanResubmission`, `PlanOperations` and `PlanSubmissions`: control is their only caller and writer, so they re-home to `Control.ContactPlanning`.
- 18.4: S5 is three nodes in order: S5a (split + Contracts), S5b (re-home + `PlanningBasis`), S5c (Reads moves + seal), all after Z1a and S2. No S7/S8 edges unless a shared file appears.
- 18.5: Names `ContactRequirements` and `PlanningPolicies` accepted.
- 18.6: A function moves to Reads only if nothing outside Reads calls it, same-layer callers counted.
- 18.7: The approval-time `FOR UPDATE` requirement lock moves into B verbatim, in the same transaction, with a test that two concurrent approvals serialize on it. The authorization and approval tests in design section 8 are a hard byte-identical gate for S5a-c.
## DEC-Z1a-1: A cross-feature SQL statement lives in Reads and planes reach it through a config port (Z1a)
- Context: `Control.Ephemeris` (pairs: routing rules, transports, providers, source endpoints, element sets, stored outcomes) and `Management.ProviderDeliveryCredentials.generations/5` (credential, provider, grant, account, generations) were each one statement over tables of 4 to 5 features. Splitting them is the Elixir-side merge DEC-ORCH-8 forbids (the ephemeris `pending/1` sweep has no mission scope, so the merge would load every bound pair before the `LIMIT`). The design's "Management.Comms top function" cannot hold the statement either, because the rule applies between Management features too.
- Choice: the statements moved unchanged to `Cadence.Reads.Ephemeris.Pairs` and `Cadence.Reads.ProviderDeliveryGenerations` (Reads may read any table). Control and Management reach them through documented DEC-SP-4 ports: `Control.Ephemeris.Contracts.Pairs` (`:ephemeris_pairs`) and `Management.ProviderDeliveryCredentials.Contracts.Generations` (`:provider_delivery_generations`). `Control.Ephemeris.{buckets,pending,bound_pairs}` and `ProviderDeliveryCredentials.generations/5` keep their signatures and dispatch through config.
- Consequence: one statement and one round trip as before. A statement that joins several features' tables never goes to a plane module again; it goes to Reads, and a plane that needs it uses a port.

## DEC-Z1a-2: Config-inversion behaviour may live in the reader's layer or in Platform; no "implements" check (Z1a)
- Context: DEC-SP-4 / design 4.4 listed three keys, but the check found 45 readings across 13 keys (management kinds reading Control adapters, Platform reading handler, vocabulary, secret-backend and delivery modules, a key read by Management and Control). A per-layer behaviour cannot serve a key two layers read.
- Choice: a documented behaviour is a module with `@callback`s whose moduledoc carries `Inversion (DEC-SP-4): config :cadence, :<key>`, in the reader's layer or in Platform (every layer may use it). The check does not require the configured module to declare `@behaviour` (dispatch is by function name; `:job_handlers` maps job types to `{module, function}`; `:data_source_credentials` names two roles). The two-layer rule of design 4.4(a) is dropped for the same reason: a key two layers read gets a Platform port.
- New ports: `Management.Configuration.GenerationBuilder` (DEC-C5-4), `Management.Comms.ConfigUsage`, `Management.Spacecraft.{SpacecraftTraffic, ScidSharing}`, `Management.MissionModels.WithdrawnDecisions`, `Platform.PointCatalog`, `Platform.Jobs.Handler`; marker lines added to `Platform.ConfigKind`, `Platform.OperationalEvents.Contracts.Vocabulary`, `Platform.Secrets.Backend`, `Platform.Accounts.InvitationDelivery`.
- Consequence: nodes that seal Management features should consider moving the new management ports under `Contracts` (they are non-top modules; nothing references them today, so they add no surface edge).

## DEC-Z1a-3: Reads write check stays clause-level (Z1a)
- Context: design 4.2 offered module-level hardening if it flagged only a handful of modules. Five Reads modules write at all (latest-value and limit-state projections, mission events projection, dashboard settings), and each writes its own tables while reading foreign schemas, which is allowed. A module-level rule would flag exactly those.
- Choice: keep the clause-level proxy; the SQL string check covers string writes.

## DEC-Z1a-4: `DashboardBoundary` dropped, not folded (Z1a)
- As design 4.1: the surface rule and the Reads-as-source direction table cover its intent.

## DEC-ORCH-19: Z1a rulings (orchestrator, 2026-12-13)
- Accepted: cross-feature SQL that a plane needs for an operational decision stays one statement in Reads. The plane reaches it through a port behaviour in its own layer, wired by config (DEC-Z1a-1). This is dependency inversion (the caller owns the interface), the sanctioned DEC-SP-4 pattern, not a plane depending on Reads.
- Accepted: a config port behaviour may live in the reader's layer or in Platform (DEC-Z1a-2).
- Ruling: a port that another layer implements is surface, so it lives under the owning feature's `Contracts`. The seal nodes move the Z1a ports there (`GenerationBuilder`, `ConfigUsage`, `SpacecraftTraffic`, `ScidSharing`, `WithdrawnDecisions`, ...).

## DEC-ORCH-20: S1 follow-ups (orchestrator, 2026-12-13)
- Accepted for now: `Platform.Accounts.Contracts.ActorRef.names/2` queries the database, and `SegmentArchive.Contracts.FlushTimer` calls `Process.send_after`. `Contracts` purity is a convention the checker does not enforce. Stage 2's S0 decides whether to enforce it (split ActorRef into a value plus an `Accounts` query).
- `Platform.Administration` (27 forwards) is really two features (admin mode, organization people). Splitting it is a follow-up, not on the stage 1 path.

## DEC-Z1-S2-1: Ground stations are their own feature; `StationRefs` is a Contracts module (Z1-S2)
- Context: Comms had about 40 outside-called functions (transports and routing rules, ground stations and their availability windows, uplink resolution). The Z1 design rules out a top module past about 30 forwards. `StationRefs` was to go to Reads, but control (8 uses), `ContactPlanning` (management) and the web call it too, and neither control nor management may call Reads.
- Options: (a) one 40-forward Comms top; (b) `StationRefs` to Reads with control and management rebuilding it; (c) split by concern.
- Choice: (c). `Management.GroundStations` takes `GroundStation(Row|Store)`, `StationAvailability`, `StationCode`, `StationGeometry`, `StationLocations`, the ground-station config kind. `GroundStations.Contracts.GroundStation` is the value type. The pure lookup (`build`, `resolve`, `of_snapshot`, `matching_refs`, the types) is `GroundStations.Contracts.StationRefs`; its one query, `index/2`, moved verbatim into the top module as `GroundStations.station_ref_index/2` (`list_ground_stations` then `StationRefs.build`). Comms keeps transports, routing rules and uplink resolution (27 functions).
- Consequence: Z1-S5 calls `GroundStations.station_ref_index/2` (not a Comms function) and `GroundStations.Contracts.StationRefs` for `resolve/2` and `of_snapshot/2`. Reads callers do the same. `StationAvailability` forwards are named `blocking_windows/4`, `planning_windows/4`, `windows_overlap?/3`, `station_status/4`, `station_windows/5`, `schedule_station_window/4`, `clear_station_window/4`.

## DEC-Z1-S2-2: `ListenClaims.overlaps?/2` was a delegate to `Flight.Comms.ListenEndpoint` (Z1-S2)
- Context: the one control caller used a `defdelegate` facade on a Management module.
- Choice: control calls `Cadence.Flight.Comms.ListenEndpoint.overlaps?/2` directly (AGENT_GUIDE rule 5); no top-module forward. The `ListenClaims` delegate stays for its own internal calls.

## DEC-ORCH-21: S2 rulings (orchestrator, 2026-12-13)
- Accepted: `Management.GroundStations` split out of Comms (DEC-Z1-S2-1). `StationRefs` is `GroundStations.Contracts.StationRefs`, with its query at `GroundStations.station_ref_index/2`. Z1-S5a uses these, not a Comms function or Reads (this supersedes the S5 design's assumption).
- Accepted as an exception to DEC-ORCH-18.6: five Reads-only routing counts stay as Comms forwards, because `readiness_counts` composes `SpacecraftStore.active_fleet_query`.
- Accepted: `Management.Spacecraft` stays struct plus top module.
## DEC-Z1-S3-1: Same-layer one-module features carry what a top module cannot (Z1-S3)
- Context: `Catalog` (25 public functions), `MissionModels` (28) and `Governance` (30) already have large top modules, and Z1a's design caps forwarding at about 30. Reads and control reach 14 functions of `FleetSnapshot` alone. The checker's surface rule is cross-layer; same-layer cross-feature calls into non-schema modules are unchecked, and a schema may be used only inside its feature.
- Options: (a) forward every function through the three top modules (about 70 forwards); (b) promote modules that own their rows, or have none, to one-module features (the S1 precedent); (c) `Queries.*` surfaces (needs approval, DEC-ORCH-17.1).
- Choice: (b) where a module touches no other feature's schema or table, otherwise a plain forward on the top module (Catalog +5, MissionModels +15). One-module features: `FleetSnapshot`, `ConfigurationReviews`, `ChangeSetSpacecraft`, `RequestSpacecraft`, `CatalogUpload`, `CatalogReimport`, `CatalogApids`, `TelemetryProjection`, `AuthoredHead` (with its row), `AuthoredLayer`, `ActivationPolicy`, `ActivationLocks`, `Accountability`. Contracts: `Catalog.Contracts.{Revision, Artifact, ImportRun, Facts}`, `MissionModels.Contracts.{WithdrawnDecisions (Z1a port, DEC-ORCH-19), SystemSelection}`. `ApprovalReads` (only Reads calls it) moved to `Reads.MissionModelApprovals.RevisionRows`.
- Consequence: `Management.Governance` and the activation-policy family are separate features now; `Governance` keeps binding sets and governed definitions (two storage forms left as they are, DEC-ORCH-4). Later nodes calling these use the new names. S4 (Applications) sees `Catalog.Contracts.Revision` and `Management.TelemetryProjection`.
## DEC-Z1-S6-1: Attention sources that also write are split; the write half is a control function, the source answers the item (Z1-S6)
- Context: design 3.4 splits `BookingResolutions.Attention` and `ListenerRefusalAttention`. The booking one's `acknowledge`/`resolve` update a control row and return the item, so both halves need the item map.
- Choice: the item map is a console shape and lives in Reads (`Reads.PassResolutionAttention`). Control gained `BookingResolutions.acknowledge_conflict/3` and `resolve_conflict/4`, which return the updated row (the only body change: `{:ok, row}` instead of `{:ok, item(row)}`), exposed as `Contacts.acknowledge_booking_conflict/3` and `resolve_booking_conflict/4`. The Reads module keeps `acknowledge/3` and `resolve/4`, so the console's source dispatch is unchanged. `ListenerRefusalAttention` became `Reads.ListenerRefusalAttention` (items, resolved_since, counts) and `Control.Contacts.ListenerRefusals` (`settlement_document/2`, `second_connections_refused/3`); the live windows are read through `Contacts.listener_refusals/1`.
- Consequence: S7 can copy the shape for `ExpiredGroupAttention`.

## DEC-Z1-S6-2: `ApplyAttention` also feeds the activation rows; its words stay in control (Z1-S6)
- Context: the design called it a pure read half, but `ActivationRequests.Rows` (control) uses `execution_view/2`, which shares the stuck rule, the U41 sentences and the description with the Now item.
- Choice: items/resolved_since/counts moved to `Reads.ActivationApplyAttention`. The shared words are `ActivationExecution.ExecutionView` (the renamed control module) and reach Reads through five forwards on the `ActivationExecution` top module.
- Consequence: none for other nodes.

## DEC-Z1-S6-3: Reads attention sources still write control rows through top functions (Z1-S6)
- Context: `ContactStartAttention`, `ContactSettlementAttention` and `ScidMismatchAttention` update contact lifecycle metadata when an operator acknowledges. They called `ContactStore.update_*_lifecycle` directly.
- Choice: `Contacts.update_realized_contact_lifecycle/3` and `update_scheduled_contact_lifecycle/3` forward them. The checker's Reads-write rule cannot see a function-level write; moving the acknowledge actions into control is a follow-up.

## DEC-Z1-S4-1: ConsoleContext is Contracts, not Reads; the spacecraft drafts cluster is five one-module features (Z1-S4)
- Context: the DAG sent `ConsoleContext` to Reads, but `ApplicationInstallations` and `ApplicationInputs` (management) build and take it, and management may not call Reads. `Applications.SpacecraftConfiguration.{Drafts, Assignments, CatalogAuthority, ApplicationInputs}` and `ConfigurationLock` had about 34 outside-called functions, past the 30-forward cap.
- Options: (a) `ConsoleContext` to Reads and management rebuilds it; (b) Contracts; for the cluster, (a) one 34-forward top module, (b) one-module features (DEC-Z1-S3-1), (c) `Queries.*` (needs approval).
- Choice: `Applications.Contracts.{ConsoleContext, ApplicationDefinition, ApplicationInstallation, TelemetryDecomConfig}`. One-module features `Management.{SpacecraftDrafts, SpacecraftAssignments (with AssignmentRow), CatalogAuthority, ApplicationInputs, ConfigurationLock, ConfigurationAccess}`. `Applications` (16 forwards) and `Configuration` (25 forwards) are new top modules; `Configuration.Contracts.GenerationBuilder` is the Z1a port (DEC-ORCH-19). `Extensions.Contracts.{ConfigurationDefinition, FieldDefinition, SectionDefinition}`, `SourceEndpoints.Contracts.SourceEndpoint`.
- Consequence: `Cadence.ExtensionCatalog` (composition) still calls `Applications.Registry`, `Applications.ApplicationDefinition` helpers and the `Extensions.*` registries directly; the checker does not count composition, and Z1c replaces those with the extension ports (DEC-ORCH-17.6).
## DEC-Z1-S7-1: Group rows split by who reads them; the top module forwards the shared ones (Z1-S7)
- Context: `GroupStore` reads are used by control's workflows (fetch, members, fetch_by_operation, pending_entry_ids) and by the group screens; four are Reads-only (`list`, `members_of`, `events`, `withdrawn_seen_for`). `Waiting`, `AuditRecords` and `MemberCheck` are read models only Reads calls.
- Choice: the four Reads-only reads moved verbatim to `Reads.CommandGroups.Rows` (statements unchanged, DEC-ORCH-8); the four shared ones are top forwards (`fetch_command_group`, `fetch_command_group_by_operation`, `command_group_members`, `pending_queue_entry_ids`); the three read models moved whole to `Reads.CommandGroups.*`; `CommandGroup`, `CommandQueueEntry`, `CommandReleaseAttempt` are `Control.Commanding.Contracts.*`. Authorization (`GroupDecision`, `GroupRelease`, `GroupAbort`) is untouched: the 13 workflow forwards are one line each.
- Consequence: the 26 forwards went on `Control.Commanding` first (about 41 functions); the coordinator then required the split of DEC-Z1-S7-3. `QueueLaneLock`'s `planes:keep-name` is untouched.

## DEC-Z1-S7-2: `ExpiredGroupAttention` writes, so it is split like S6's sources (Z1-S7)
- Context: the design called it a pure read half, but `acknowledge/3` updates the event row and publishes. Same finding as DEC-Z1-S6-1.
- Choice: items, counts, resolved_since and the item map are `Reads.ExpiredGroupAttention` (console dispatch unchanged). Control keeps `Groups.ExpiryAcknowledgement` (`events/2`, `acknowledge/3`, same authorization and publish); `acknowledge/3` returns `{:ok, %{event, actor, at}}` and Reads builds the resolved item from it (an item whose group vanished still answers `attention_item_not_found`, after the update, as before). Reads reads the events through `Commanding.expired_group_events/2`.

## DEC-Z1-S7-3: `Control.CommandGroups` is its own feature (Z1-S7, coordinator ruling)
- Context: the S7 top module reached about 41 functions, over the limit.
- Choice: `Control.CommandGroups` holds the group workflows (`GroupSubmission`, `GroupDecision`, `GroupNotes`, `GroupAbort`, `GroupRelease`, `Admission`, `Validation`) and `Contracts.CommandGroup`, with a top module of 16 one-line forwards (`submit`, `decide`, `review_token`, `add_note`, `abort`, `cancel_request`, `abort_capabilities`, `encode_release_reason`, `validate`, `bounds`, `fetch`, `fetch_by_operation`, `members`, `pending_entry_ids`, `expired_events`, `acknowledge_expired`). `Control.Commanding` keeps queue, release, verifiers, drafts, brief, encoding preview and request basis (22 functions).
- Not moved: `GroupStore`, `Halt`, `Timeline`, `ExpiryEvent`, `ExpiryAcknowledgement` and the two group row schemas stay in `Control.Commanding.Groups`. They read and write request, approval, queue and attempt rows, and a schema is internal to its feature (`schema_internal`); calls from `CommandGroups` into these non-schema modules are same-layer and unchecked.
- Consequence: `GroupDecision`, `GroupRelease`, `GroupAbort` and `QueueLaneLock` have identical bodies to the base (verified by diffing with module names normalised). Reads modules that also use `Reads.CommandGroups` alias the control one as `ControlCommandGroups`.

## DEC-Z1-S8-1: Telemetry has two top modules by use: `Data.Telemetry` acts, `Data.TelemetryQuery` reads (Z1-S8)
- Context: 64 surface edges reached 24 internal modules of `Data.Telemetry` and `Data.DerivedTelemetry`. About half were value types and pure helpers; the rest were store calls: point reads (current values, history, receipts, sample records, identity state), and acts (replacing current values a projection computed, flushing source watermarks, store policies, QuestDB schema and SQL entry points for control's provisioning and probe).
- Options: (a) forward everything through one `Data.Telemetry` top module (about 45 functions, past the 30 cap); (b) keyed reads on the existing sealed `Data.TelemetryQuery` (DEC-B2-1, the query surface over `HistoryStore`) and acts on a small `Data.Telemetry` top; (c) a `Queries.*` surface (needs approval, DEC-ORCH-17.1).
- Choice: (b). `Data.TelemetryQuery` gained 26 one-line forwards (28 public functions with its two; each is exactly one store call, so request cost is unchanged), `Data.Telemetry` is new with 14, `Data.DerivedTelemetry` gained 3. Where a store takes either a policy or an organization id as first argument, the forward is one function of that arity. `Reads.Telemetry.history_result/4` dispatches `apply/3` onto `TelemetryQuery` instead of `HistoryStore` (the only body edit; same function names).
- Contracts (`Data.Telemetry.Contracts.*`): `Sample`, `SelectionPolicy`, `PhysicalSampleQuery`, `ObservationIdentityState`, the three facts and `Facts` (subscribe/publish, the `Catalog.Contracts.Facts` precedent), and the pure helpers `EffectiveSelection`, `SourceFilters`, `LatestProjectionOrder`, `ObservationIdentityDependency` (they need no store and data's own writers use them, so Reads cannot own them). `DerivedTelemetry.Contracts.Sample`.
- Consequence: S9 (`Data.Runtime`, `Limits`, ...) calls `Data.Telemetry.Contracts.*` and the two top modules, not the stores. Reads modules that write current values (`TelemetryLatestValues`, `TelemetryLatestLimitStates`, `DerivedTelemetryLatestValues`) now do it through `Data.Telemetry.replace_current_value*/` and `Data.DerivedTelemetry.replace_latest_values/3`; moving those projections to data is a follow-up the checker cannot see (as DEC-Z1-S6-3).
## DEC-Z1c-1: Extension catalog reached through `Platform.ExtensionPorts`, resolved from `:extension_ports`
- Context: 21 layer references (data 9, reads 8 in 9 files, management 4, control 3) named the composition module `Cadence.ExtensionCatalog`.
- Choice: `Cadence.Platform.ExtensionPorts` is both the behaviour (seven callbacks the layers use) and a thin accessor that resolves `config :cadence, :extension_ports` (set to `Cadence.ExtensionCatalog` in `apps/cadence/config/config.exs`). Callers kept their call shapes; no argument passing, because every caller already pulled the value from the catalog at the point of use. Types owned by other layers (application, transport kind and adapter definitions) are `struct()` in the port.
- Consequence: no plane, Reads or Platform module references `ExtensionCatalog` (the composition list in `Layer` still names it, as composition). Z1z can enable `composition_reference`.

## DEC-ORCH-22: Z1r: Reads writes nothing (orchestrator, 2026-12-13)
- S6 (DEC-Z1-S6-3) and S8 found Reads modules writing plane state through plane top functions. Three telemetry projections replace data's current-value stores, and three attention sources write contact lifecycle rows. The checker's Reads-write rule only sees direct Repo writes. This breaks ADR-025 §1, so Z1r moves the writers to the owning plane before Z1z.

## DEC-Z1-S5c-1: Five no-row helpers of contact planning are one-module features; Reads-only functions moved by the strict rule (Z1-S5c)
- Context: after S5b `Management.ContactPlanning` had 37 top-module names (42 heads), mostly forwards. DEC-ORCH-18.6 allows a function to move to Reads only if nothing outside Reads calls it, same-layer callers counted, and most Reads reads are also called by control or by the feature itself.
- Options: (a) forward everything Reads needs (about 41 names); (b) carve `PlanningResults` (rejected in DEC-ORCH-18.2: `ContactPlans.create` joins its rows); (c) carve the helpers that own no rows into one-module features (DEC-Z1-S3-1 precedent).
- Choice: (c) for `Management.PlanUpdates`, `Management.ApprovedPlans` (with `Contracts.ApprovedContactPlan`), `Management.PlanSupersession`, `Management.SkippedPasses` and `Management.StationConflicts`. Their callers use the module itself, so they cost no forwards. The paged result lists were dead forwards: `Planner.list_*_page` existed only for `planning_result_pages_test`, which now calls `PlanningResults`.
- Moved to Reads, statements unchanged, because no non-Reads caller used them: `FleetPlanningPolicies.list_versions` (to `Reads.OrganizationAudit.PolicyEvents`), `ContactRequirements.fetch_versions` (to the new `Reads.RequirementList`). `ContactPlans.list_versions` and `ContactRequirements.list` are also readback helpers of tests (the first of `contact_plans_test`, the second of nine management, control and Reads tests, so tests count as callers and they stayed (top functions `list_plan_versions/3`, `list_current_requirements/2..3`); likewise `ContactRequirementTemplates.preview_occurrences` and `PlanSupersession.would_supersede` stayed (they sit on helpers other code uses), as top functions or in the carved module. `FleetPlanningPolicies.fetch_active` for Reads goes through `planning_basis/3`. - Consequence: top modules by distinct name (def heads): A 28 (33), B 28 (34), C 14 (16). A, B and C are off `unsealed_features.txt`.
## DEC-Z1r-1: Latest-value projections are data; attention actions are control's, the Reads source builds the item (Z1r)
- Moves (`scripts/Z1r/moves.txt`): `Reads.TelemetryLatestValues` to `Data.Telemetry.LatestValues`, `Reads.DerivedTelemetryLatestValues` to `Data.DerivedTelemetry.LatestValues`, `Reads.TelemetryLatestLimitStates` to `Data.Limits.LatestStates` (each with `Run` and `RebuildRunRow`), and the fact consumer `Reads.FactConsumers.Telemetry` to `Data.Telemetry.FactConsumer`. The consumer is a child of `Data.Runtime.Supervisor`; the composition key is `telemetry_fact_consumer_opts` (was `projections_telemetry_fact_consumer_opts`). Job handlers in `config/job_handlers.exs` name the data modules. Their tests live under `test/cadence/data/`.
- Contact attention: `Control.Contacts.AttentionActions` holds `acknowledge_missed_start`, `acknowledge_lost_settlement`, `retry_settlement`, `acknowledge_scid_mismatch` (authorization, state check, write, `:attention_changed` publish; each returns the updated contact, actor and time) plus `start_window_state/3`. `ScidMismatch` gained `raised?/1`, `lifecycle/2`, `acknowledgement_key/0`, `retire_after_s/0` so the open/retire rule has one home. `Contacts.update_*_contact_lifecycle` forwards are deleted.
- Shape: as DEC-Z1-S6-1/S7-2, the Reads source keeps `acknowledge/3` and `retry/3` (console dispatch unchanged) and only builds the resolved item from what control returned. Moving the dispatch into the console for all eight sources is a follow-up (Z1z or later), not done here.
- Checker (`ReadsWrites.written_calls/3`): a Reads module may not call a plane or Platform function whose name is a write verb (list in the module), except the reviewed `allowed_calls/0`. Excluded by design: `Contracts.*` targets (pure), `Platform.Repo` (the schema rule covers it), and the verbs `resolve`, `put`, `mark` (they name reads here). Same finding kind `reads_write`.
## DEC-Z1-S9-1: Runtime's boundary modules become the tops of their own features (Z1-S9)
- Context: 29 edges reached 20 internals of `Data.Runtime`, whose top module already has 36 functions (`Runtime`, with `start_realized_contact`, `handle_path_*` and the rest). Four of the sinks are not value types but boundary modules built to be called from outside (`Runtime.Missions`, `Runtime.Contacts`, `Runtime.UplinkSessions`, `Runtime.Ingress`: 6 to 22 functions each); forwarding them through `Data.Runtime` would put it near 70.
- Options: (a) forward everything through `Data.Runtime`; (b) a `Queries.*`-style surface; (c) move each boundary module to be the top module of a feature named for what it holds.
- Choice: (c), by the move tool, bodies untouched: `Data.MissionGenerations` (apply, confirm, applied spec, SCID routes push), `Data.Contacts` (start/stop/snapshot of realized contacts, journals, listener refusals; its `Contracts.*` already lived there), `Data.UplinkSessions` (list, review, CLCW, recovery), `Data.Ingress` (process and persist, backpressure). The runtime specs, the records the persistence emits, the facts and the `SessionQualification` behaviour are `Data.Runtime.Contracts.*` (`MissionRuntimeSpec`, `RealizedContactRuntimeSpec`, `ContactPathSpec`, the provider and transport binding specs, `GenerationApplied`, the managed and transport records and timer events, the four `*Persisted` facts, `Facts`, `SourceRuntimeBases`).
- Consequence: `Data.Runtime` is unchanged and at 36 name/arity (not made worse; control's use of it is through the carved tops). `BindingSetIndex` (used only by `MissionRuntimeSpec`) stays internal and is referenced by that contract.

## DEC-Z1-S9-2: Other forwards go on the tops that already speak for the subject (Z1-S9)
- Context: the remaining sinks are functions: transport records (prepared sends, release-attempt records), the mission records the event log reads back, limit reads and the latest-state replace, alarm episodes (reads, lifecycle, history, cursor), alarm-state reads, protocol archive lookups and the quarantine, replay's run fetch, the journal disk thresholds.
- Choice: `Data.Commanding` +3 (the prepared-send forwards and `transport_records_for_release_attempt`; `TransportRecords` stays internal, its row schemas are used by the runtime), new `Data.MissionRecords` (3), `Data.Limits` +5 (28), new `Data.Alarms` (18, no `Queries` surface), new `Data.Protocol` (13 including the quarantine retry and discard), new `Data.Semantics` (4), `Data.Replay.fetch_run/1`, new `Data.IngressJournal` (2). Each forward is one call with the same arguments, so statement counts are unchanged (DEC-ORCH-8). The alias `DataAlarms` / `DataProtocol` / `DataLimits` is used where the short name would collide (`Protocol` is Elixir's; control and Reads have their own `Alarms` and `Limits`).
- Consequence: `Reads.TelemetryLatestLimitStates` now writes through `Data.Limits.replace_latest_limit_states/3`, `Reads.ArchiveQuarantineAttention` through `Data.Protocol.{retry,discard}_quarantine_item`, `Reads.IngressBackpressureAttention` through `Data.Ingress.acknowledge_dropped_frames/3`: writes from Reads the checker cannot see (as DEC-Z1-S6-3); Z1r's sweep lists them.

## DEC-Z1-S9-3: The alarm list's page reads are Reads (Z1-S9)
- Context: `Data.Semantics.Observations.AlarmPage` is four read statements (rows, count, summary, key) over `semantic_latest_alarm_states`, called only by `Reads.AlarmList`.
- Choice: moved whole to `Cadence.Reads.AlarmList.StatePage` by the move tool (Reads may read any schema). `Observations.FleetAlarms.load/2` stays in data (its module also owns `refresh`, a writer) and is forwarded by `Data.Semantics.fleet_alarms/2`.

## DEC-ORCH-23: Z1w: the console calls planes for attention actions (orchestrator, 2026-12-13)
- Z1r kept thin action wrappers in Reads, allow-listed. Reads would still trigger writes, including a mission-model approval and an authorization check inside Reads. Z1w moves the dispatch to the console (owning plane for the action, Reads for the item), and the allow-list shrinks to the Platform audit and notification entries.

## DEC-Z1w-1: Attention and approval actions are the console's calls; Reads builds items only (Z1w)
- `CadenceWeb.Console.AttentionActions` dispatches acknowledge/resolve/retry by source: control's actions for contacts, bookings and command groups (they authorize themselves), `Data.Protocol` and `Data.Ingress` for the quarantine and lost telemetry, `Platform.Jobs` for outcome-unknown jobs; the web module authorizes `:operate_mission` for the data and Platform ones (the ingress authorization left Reads here). `MissionModelRevisionController.approve` calls `Management.MissionModels.approve_revision` itself (retroactive from `ModelPromotion.revision_running?`).
- Reads sources lost `acknowledge`/`resolve`/`retry`/`approve` and gained item builders (`resolved_item`, `open_item`, `decided_item`, `acknowledged_item`, `parse_id`, `PassResolutionAttention.item/1`, `MissionModelApprovals.approval_result/2`). JSON and published events are unchanged.
- `ReadsWrites.allowed_calls/0` holds four entries: `OperationalEvents.persist_event`, `Jobs.enqueue` (own rebuild), `Observability.record_metric`, `ScopedReadUpdates.publish`.
- Domain tests that drove the old Reads actions call the owning plane's action and the Reads item builder through a private helper in the test file. What moved to the web module is asserted in `cadence_web`: the dispatch fallbacks and blank-text checks in the existing attention, archive quarantine and job outcome API tests, the confirmation check in the job outcome API test, and a new `ingress_backpressure_api_test.exs`. The in-action `:operate_mission` check is behind the mission access plug on every console route, so a non-operator never reaches it over HTTP.

## DEC-ORCH-24: MS2 closes on the local gate; stage 2 starts (user, 2026-12-13)
- Stage 1 is complete at 9a9e552f2: full local gate green, per-layer suites pass, all architecture checks 0. The user chose to continue to stage 2 rather than land stage 1 first. Full suites, CI and e2e run once at MS3. BUG-ORCH-1 (flakes, including the `RevisionHistoryTest` buffer ceiling) is triaged then.
- S0 also settles DEC-ORCH-20 (enforce `Contracts` purity or not) and whether same-layer cross-feature calls into internals get sealed between apps.

## DEC-ORCH-25: S0 design approved (orchestrator, 2026-12-13)
- 25.1: CT, CP and TS are inserted before DB (CT ∥ CP, then TS). CP also owns the 3 wrong-way config reads (`Platform.Retention` and `ScaleSampler` take values composition passes down) and the 9 inversion keys' "set only in composition config".
- 25.2: Per-app config namespaces (`config :cadence_<layer>`), scripted inside the extraction nodes: AP platform keys, AD data, AM management, AC control, AR reads, AZ root keys.
- 25.3: Two renames (`ops_dashboards` to `dashboards`, `comms_ground_stations` to `ground_stations`) and two orphan drops. S0 confirmed no trigger, view or function names the orphans (only the pg_dump `baseline.sql`; the FK from the dashboard orphan points outward). DB renames the indexes and constraints named in changesets.
- 25.4: Grants are a follow-up: one Repo, no second Repo in stage 2. Recorded in the landing notes (the plane-split merge message).
- 25.5: Management gets no `mod:`; `Management.Supervisor` is deleted; its boot test asserts it starts nothing.
- 25.6: The `ActorRef` split is in CT (value in `Accounts.Contracts`, queries on `Platform.Accounts`).
- 25.7: At landing, migrations added on develop after e2f5de614 are folded into their layer baseline and versions re-checked against open PRs (the landing notes).
- 25.8: DB's scope includes qualified trigger-function bodies and a test that each trigger fires after the move.

## DEC-CT-1: Contracts purity is enforced; the fixes (CT)
- Context: DEC-ORCH-20 left Contracts purity a convention; S0 8.3 enforces it. The rule found 25 edges (23 offending modules once `KnownAtom`'s 11 users are counted by edge).
- Choice: new finding `:contracts_purity` (summary count `contracts purity edges`). A pure value a Contracts module needs moves under `Contracts` (`KnownAtom` x2, `PartitionKey`, `BindingSetIndex`, `ResourceContract`, `ResourceClaimDefinition`, `SettingsSectionDefinition`, `PlacementEditor`, `References`, `ProviderError`, `OperationalEvents.Registry`, `OrganizationMembership`, `ObservationIdentityDecisionEvent`). An impure part moves out: `ContactStartFailure.record/3` and `announce_started/1` to `Control.Contacts.StartFailures`; `ActorRef.names/2` and `resolve/2` to `Platform.Accounts.actor_names/2` and `resolve_actor/2` (module `Accounts.ActorNames`; `ActorRef.ids/1` is public for it); `Registry`'s config read to `Platform.OperationalEvents.vocabularies/0` and `snapshot/0` (`Event.new/2` defaults through that top module); `FlushTimer` to `Platform.SegmentArchive.schedule_flush/2`, `cancel_flush/1`, `current_flush?/2` (the top module already existed).
- Consequence: the rule has no reach into other impurity (`Application.get_env`, `System.system_time` in a few Contracts modules); see the CT node's follow-ups. TS and later nodes may put no module under `Contracts` that references a feature internal.

## DEC-ORCH-26: CT follow-ups (orchestrator, 2026-12-13)
- Accepted: `Accounts.actor_names/2` and `resolve_actor/2` naming, and `PlacementEditor` under `Dashboards.Contracts`.
- Follow-up for AZ: the reference-based purity rule cannot see `Application.get_env` in `InvitationDelivery`, `ConfirmationWindow`, `OpportunityCapability` or `CommandPolicy`, nor `System` clock calls in some `Contracts`. Once the per-app config namespaces exist, AZ either moves those reads to the owning top module or extends the rule to flag `Application.*` and `System.*` calls in `Contracts`.
## DEC-CP-1: Layer compositions take plain values from the layers below; the root only wires (CP)
- Context: `RootComposition.new!/1` built 40 fields for all layers and the five layer supervisors pattern-matched it.
- Options: (a) each layer's composition takes the lower layer's composition struct; (b) each takes the plain values it needs as options and the root passes them.
- Choice: (b). `Platform.Composition` (event bus, platform children), `Data.Composition` (policies, namespace, cluster, journal, profiler), `Control.Composition` (namespaces, schedulers; `:event_bus`, `:runtime_process_namespace`, `:uplink_session_policy` come in), `Reads.Composition` (dashboards; `:event_bus` and the three telemetry policies come in; without them it builds Data's own). Field and option names are unchanged. `Cadence.RootComposition` is `%{platform, data, control, reads}` with `new!/1` and `from_application/1` taking the old flat options and handing each layer its slice; it also owns `job_handlers/0` and `job_runner/0`. Supervisors take `composition: <layer value>`; started with none they capture the layer's production value, and keep the same per-option compatibility translation they had (tests and `dev/otp_cluster` use it).
- Consequence: no layer module names `RootComposition`. A layer composition names no higher layer except through the values passed in.

## DEC-CP-2: The Data root supervisor stays `Data.Runtime.Supervisor`; Data's loose Application children stay (CP)
- Context: S0 3.1 mentions a new `Data.Supervisor`. Process namespaces, boot tests and the cluster spike name `Cadence.Data.Runtime.Supervisor` as Data's root, and `WatermarkCoalescer`, `SemanticSnapshotNotifier` and `ConnectionStateSupervisor` are Application siblings with their own restart order.
- Choice: CP gives the existing root its own composition and does not rename it or move those three children (same processes, order and restart strategies). AD (Data extraction) decides the app's `mod:` supervisor and whether they join it.

## DEC-CP-3: Retention: Data decides its own windows and passes the one number Platform follows (CP)
- Context: `Platform.Retention` read `:telemetry_observation_retention` and `:ingress_journal` (Data's keys) for the archive windows, the journal window and the replay horizon; `ObservationIdentityStates.Retention` and others called back into it.
- Choice: new `Cadence.Data.Retention` holds `observation_days`, `ingress_archive_days`, `protocol_archive_days`, `quarantine_entry_days`, `protocol_anomaly_days`, `watermark_event_days`, `journal_retention_ms`, `journal_days`, `replay_horizon_days` (the Data rules call it). `Platform.Retention` keeps `settings/0`, `background_job_days`, `quarantine_resolution_days`, `operational_event_days/3`, `cutoff/2` and `children/3`; `children(rules, settings, passed)` hands `passed` to each sweeper (`Sweeper` option `:passed`, merged over `settings/0` for every sweep), and `Application` passes `Data.Retention.platform_settings/0` (`observation_days`). The Platform operational-event classes follow `settings[:observation_days]` (platform default 30 when none is passed). The replay horizon is computed in Data by its own rule, not passed, because only Data's rule uses it.
- Consequence: Platform reads none of Data's keys. The retention test split in two (`platform/retention_test.exs`, `data/retention_test.exs`).

## DEC-CP-4: Job handlers: one key per layer, merged by the root; `Runner` has no default (CP)
- Choice: `config :cadence, :management_job_handlers | :data_job_handlers | :control_job_handlers | :reads_job_handlers` (maps; the 14 handlers split by owning layer), `RootComposition.job_handlers/0` merges them in dependency order, `config/job_handlers.exs` is deleted. `Platform.Jobs.Runner.default/0` and `run_job/1` (compile-env read of the old key) are deleted, and `Jobs.Supervisor` requires `:runner`; in-process callers use `RootComposition.job_runner/0`. The data-source job policy capture stays in `Cadence.Application`. Stage 2 renames the four keys to `config :cadence_<layer>, :job_handlers`.

## DEC-CP-5: `ScaleSampler` takes the journal settings from its runner (CP)
- Choice: the sampler's `:journal` option (`enabled?`, `durability`); `mix cadence.scale.run` reads them from the sampled node over RPC (the node it records, which is not the task's VM).

## DEC-CP-6: The nine inversion keys are one block in the composition config (CP)
- Choice: `apps/cadence/config/config.exs` (the root app's config in stage 2) names the higher-layer modules for `uplink_session_policy`, `ephemeris_pairs`, `provider_delivery_generations`, `approval_tightening`, `spacecraft_traffic`, `scid_sharing`, `config_users`, `withdrawn_decisions`, `derived_point_catalog` and `extension_ports` in one commented block; no other config file names them (no lower-layer test config exists yet). `Data.Runtime.Contracts.SessionQualification` gained the `Inversion (DEC-SP-4)` line, because `Data.Composition` (no longer exempt as `RootComposition`) reads that key. `data_source_adapters` (Reads modules) stays in the big keyword list: it is read by Management, one list, not an inversion the checker flags.

## DEC-TS-1: A test or support module lives in the folder of its home app; the folder layout (TS)
- Context: T1 put each test in the folder of its subject (DEC-T1-1), so a test that sets up higher layers could not compile in its subject's app (S0 7.4).
- Choice: the home is the lowest app that can compile the file (platform < management, data < control < reads < root; a file needing Management and Data is Control's), computed from the compiled graph by `scripts/architecture/check_test_homes.exs`. Layout: `test/cadence/<home>/<rest>` when the home is the subject's layer; `test/cadence/<home>/<subject layer>/<rest>` when it is higher or lower; `test/cadence/<home>/integration/<rest>` for the old `integration/` folder; `test/cadence/root/` for the root; `test/support/<home>/<file>`; `plane_test/<layer>/` unchanged. Test module names are unchanged (the name says the subject, the folder says the app), so `move.exs` had nothing to rename: the move was `git mv` from `scripts/TS/moves.tsv` (made by `plan_moves.py`), an exception to AGENT_GUIDE rule 2.
- Consequence: after AP..AR each extraction is `git mv` of `test/cadence/<home>`, `test/support/<home>` and `plane_test/<layer>`. Paths built from `__DIR__` were rewritten for the new depth. `mix test.<layer>` runs `test/cadence/<home>`; new `mix test.root` runs `test/cadence/root`.

## DEC-TS-2: The cases are split by layer; `BootIsolation` and `runtime_layers:` are deleted (TS)
- Choice: `Cadence.DataCase` (platform) has no plane mode and no `ensure_cadence_started!`; `ensure_started!/0` starts the project under test (`Mix.Project.config()[:app]`) and waits for the repo. `RuntimeCase`, `ConfigCase`, `ProcessDataCase` and `RuntimeTestSupport` are Data's (stop Data's missions, reset the current-value store); `Cadence.RunningMissionsTestSupport` adds Control's missions and contact settlers; a Control, Reads or root test passes `support: Cadence.RunningMissionsTestSupport` to the case (122 files). `plane_test/<layer>/boot_isolation_test.exs` became `plane_test/<layer>/boot_test.exs`: the same check, each starting its layers' supervisors by hand, with no helper module. `CADENCE_TEST_PLANE` remains only as the "do not start the app" switch of `test_helper.exs` for the no-start `plane_test` files; AP..AR drop it with the first layer app. The TLS test lost `layers:` and runs as an ordinary Data test.
- Consequence: the per-layer boot check is `plane_test/<layer>/boot_test.exs`; each extraction turns it into `Application.started_applications/0` of the app (S0 2.2). The Management boot test is pinned (DEC-TS-4).

## DEC-TS-3: A lower layer's test names a higher module as a string (TS)
- Context: the check counts every reference, atoms included, because an atom naming a module is a compile-time reference to it and a hidden runtime need. About 25 `assert Process.whereis(Cadence.Control.Supervisor) == nil` lines in `plane_test` named higher layers.
- Choice: `Cadence.TestSupport.NotRunning.assert_not_running/1` takes the names as strings (`Module.concat/1`); the assertions are the same. `LayerJobRunner.for_layer/1` (a layer's own `*_job_handlers` key) replaces `RootComposition.job_runner()` in 10 layer tests and `GroupReleaseFixtures`; `ExtensionPorts.registered_algorithms/0` and `adapter_policy/0` replace the `ExtensionCatalog` calls in 22 tests; `compile_empty_model` and `command_id!` moved from `MissionModelFixtures` to the pure `TestSupport.MissionModelBuilders` (no `defdelegate`).
- Consequence: only tests of the catalog itself, the jobs merge, root lifecycle and composition, the extension tasks and the smokes need the root.

## DEC-TS-4: A file may pin its home; Mix task tests follow the S0 task table (TS)
- Choice: `# planes:home <layer>` in a file's first lines pins it above the lowest home (used once: `plane_test/management/boot_test.exs`, because Management owns no process and the test names no Management module). The checker lists pins. Mix tasks' tests follow the home of S0 2.3's table (the tasks still sit in the root's lib until extraction moves them).

## DEC-DB-1: Per-layer migration directories, run by one task over one Repo (DB)
- Context: S0 6.3 put the multi-path runner in the root app at extraction; DB squashes inside the single `:cadence` app, and `mix ecto.migrate` reads only `priv/repo/migrations`.
- Choice: each layer's baseline lives in `apps/cadence/priv/repo/<layer>/{baseline.sql,migrations/<version>_<layer>_baseline.exs}` (`...01` platform, `...02` management, `...03` data, `...04` control, `...05` reads; modules `Cadence.Repo.Migrations.<Layer>Baseline`). `Cadence.Platform.Repo.migration_paths/0` lists the five directories lowest layer first and `Cadence.Platform.Repo.migrate/0` runs them (`CadenceWeb.Release.migrate/0` calls it); `mix cadence.db.migrate` wraps `ecto.migrate` with `--migrations-path` per directory. Callers moved: `db.setup.test` alias, `dev/stack`, `ci.yml` (console-e2e, rest-seed-smoke), `dev/ingress-benchmark`, the how-to docs. The CI version check now spans every `apps/*/priv/repo/<layer>/migrations` plus questdb, and requires every non-baseline migration to sort after `20261213000005`.
- Consequence: AP..AR move `priv/repo/<layer>` into their app unchanged; `migration_paths/0` then collects across apps (S0 6.3). The S0 check "each migration touches only its own schema" is not built yet: with one app it has nothing to compare.

## DEC-DB-2: The seven schema-less tables get schema modules (DB)
- Context: S0 4 left it to DB whether a table that only raw SQL reaches gets a schema module or an owner declaration.
- Choice: schema modules, so ownership, `@schema_prefix` and the checker see them like every other table: `Management.Governance.{BindingSetArtifactRow, BindingSetMemberRow}`, `Control.ActivationGenerations.ReceiptRow`, `Data.Runtime.PartitionStreamKeyRow`, `Data.Semantics.LivePolicyRow`, `Management.SpacecraftAssignments.{ArtifactRow, HeadRow}`, each with every column of its table. `SpacecraftAssignments` and `PartitionStreamKeys.fetch/1` read and write through them; the other raw sites keep their statements and gain the schema (`prefix:` / `schema.table`), because `insert_all` of a `DateTime` into a schema field typed `:naive_datetime` would change what those statements write.
- Consequence: the checker covers all 218 live tables (211 before).

## DEC-DB-3: Baselines are pg_dump output with the IN form of enum checks, generated and verified by script (DB)
- Context: S0 6.1. A pg_dump of `col IN ('a', 'b')` on a varchar column prints `(col)::text = ANY ((ARRAY['a'::character varying, ...])::text[])`, which PostgreSQL re-parses into a different tree, so a reloaded schema would not dump identically (#718 hand-edited the same thing).
- Choice: `scripts/db/generate_baselines.sh` migrates a scratch database with the pre-squash tree (`OLD_REF`, `d6728975f`), applies `scripts/db/schema_map.tsv` (`map_to_sql.sh`), dumps each schema (`pg_dump -s --no-owner --no-privileges -n`), rewrites the dump (`SET LOCAL`, no session `search_path`, no version banner, the IN form) and writes the layer files. `scripts/DB/verify_baselines.sh` rebuilds the old schema, the mapped schema and a database from the committed baselines and requires (A) `pg_dump -s` of mapped and baseline-built databases to be byte-identical, (B) a catalog listing of old and new (columns with type, nullability, default, collation; constraints; indexes; triggers; functions; sequences) to be equal modulo schema qualifiers, the two renames and the two drops, (C) every table in the schema the map names, `public` holding only `schema_migrations`, nine functions in `management` and four in `platform`.
- Consequence: a migration added on develop after the squash is folded into its layer by applying it to the scratch database between the two steps of `generate_baselines.sh` (or adding it under `OLD_REF`) and regenerating. The dump comes from the local PostgreSQL 14 and loads on 14 and 17 alike (nothing 17-only is used).

## DEC-DB-4: Only three trigger-function bodies named a table or function; all three are qualified (DB)
- Context: S0 1.4 and DEC-ORCH-25.8 spoke of nine bodies; the thirteen functions' source has three that name a relation: `cadence_sync_organization_id_from_mission` (`missions`), `cadence_authored_version_applied` (`mission_config_change_sets`) and `cadence_decision_record_append_only` (calls `cadence_decision_record_purge_allowed`).
- Choice: those three read `platform.missions`, `management.mission_config_change_sets` and `platform.cadence_decision_record_purge_allowed(...)`; the other ten have no relation in their body. `scripts/db/function_bodies.sql` holds the replacements; the test `reads/platform/persistence/schema_triggers_test.exs` (pinned to `reads`, it needs every schema) freezes the trigger count per function and layer (137 in all) and fires each family on a temp probe table that carries the real function (org-id sync, append-only, immutable, insert-only, fill-only, terminal, authored version).
- Consequence: a body that names a table unqualified fails the sync, authored-version and append-only probes.

## DEC-DB-5: The raw-SQL check is schema-aware and a schema prefix is a counted finding (DB)
- Choice: `SqlTables` owners carry `{module, prefix}`. A table in SQL needs its owner's schema: unqualified (any layer, Reads reading included), a qualifier that is not the owner's, and a qualified table nobody owns (`control.mystery`) are `:sql_table` findings. A string source takes its schema from `prefix:` in its `from`/`join` (also the keyword joins of a `from`) or `insert_all`; `{"table", Schema}` takes its schema's. New `:schema_prefix` finding (summary `schema prefix mismatches`, gate-parsed, must be 0): a schema module whose `__schema__(:prefix)` is not its layer.
- Consequence: `qualify_sql.py` (committed) did the one-time rewrite of 99 files; the interpolated table names it cannot see (`"#{table}"`, `@table`) were found by the layer suites and fixed by hand (list in the node report).

## DEC-DB-6: Two renames, two drops (DB)
- Choice: `ops_dashboards` is `management.dashboards` and `comms_ground_stations` is `management.ground_stations`, with their constraints, indexes and sequences renamed by prefix (`dashboards_pkey`, `dashboards_scope_idx`, `ground_stations_scope_idx`, `ground_stations_location_range`, ...; the three changesets that name them follow). `ops_fleet_policy_recoveries` and `dashboard_runtime_invalidation_decision_events` are not in the baselines. Re-confirmed before the drop: no module, query, test, trigger, view or function in `apps`, `packages`, `dev`, `scripts`, `config`, `frontend` names either (only `docs/` prose about the two renamed tables, updated).

## DEC-AP-1: The platform app owns `cadence.db.migrate` and `cadence.architecture.check`; the repo finds each layer's migrations by app (AP)
- Context: S0 2.3 put `cadence.db.migrate` in the root, but the platform app's own `mix test` needs the `db.setup.test` alias, and a Mix task is found on the code path of the project that depends on its app. S0 2.3's rule is "the lowest app that has what the task calls".
- Choice: both tasks live in `apps/cadence_platform/lib/mix/tasks` (the checker only calls `Cadence.Platform.Architecture.*`; the migrate task only the Repo). `Repo.migration_paths/0` maps each layer to its app (`:cadence_platform` for platform; the layers not yet extracted still `:cadence`) and keeps the directories that exist in the running build, so the platform app migrates only its own schema and a higher app migrates every layer it holds. Each extraction node edits one line of that map.
- Consequence: `-p cadence` still runs the checker (found through the dependency); AD..AR change one entry of `@layer_apps` in `Cadence.Platform.Repo`.

## DEC-AP-2: `Cadence.Platform.Application` starts the supervisor only; the drain, retention and the admin reconcile stay in the root (AP)
- Context: S0 2.2 lists Platform's retention rules, `Drain.reset` and the environment-admin reconcile among the platform app's start steps.
- Choice: the app starts repo tracing and `Cadence.Platform.Supervisor` from `Platform.Composition.from_application/0`. The retention rules stay in `Cadence.Application` because Platform's rules are started in one `Retention.children/3` call with Data's windows (`Data.Retention.platform_settings/0`, DEC-CP-3), which Platform cannot read. The reconcile stays because it publishes events through the bus that the layers above subscribe to: run right after Platform started it would publish before their consumers exist. The `Drain` process and its callback span layers.
- Consequence: AD splits the retention call when Data has its own app; AZ moves the reconcile only with the layers' start order in view.

## DEC-AP-3: One test database per stack; runtime.exs reads the shared partition file (AP)
- Choice: the Platform app's tests run on `cadence_test_platform[_<partition>]`, every project that still runs the other layers on `cadence_test_full[_<partition>]` (S0 7.1; each extraction adds its stack). `config/test_partition.exs` holds the rule once; each project's `runtime.exs` applies it with `Config.Reader.read!/2`, because `import_config` is not allowed in `runtime.exs` (S0 2.4's open question, answered). The stack comes from `Mix.Project.config()[:app]`.
- Consequence: `dropdb cadence_test<N>` once per slot; the old names are never used again.

## DEC-AP-4: Platform tests may use library packages, as test-only dependencies (AP)
- Context: ADR-025 section 2 gives Platform no dependency but `cadence_boundary`; its test support builds fixtures with `Cadence.Semantics`, `Cadence.Catalog` and `Cadence.Flight` values.
- Choice: `cadence_catalog` (with the `override: true` and `env:` the other apps repeat), `cadence_flight_types` and `cadence_semantics` are `only: :test` in `cadence_platform`. Production code compiles in `MIX_ENV=dev` without them (checked), so the layer's runtime dependency set stays `cadence_boundary`.

## DEC-AP-5: Tests and support that need the composition move up; a layer's test support reads only its own layer's keys (AP)
- Context: TS homed files by compile references, which cannot see runtime needs (the vocabularies list, other layers' tables and source files, other layers' config keys). Run on the Platform app's own database and config they fail.
- Choice: six files move to the root (`test/cadence/root/platform/`, pinned `# planes:home root`): `operational_event_vocabularies_test` (needs the composition's vocabulary list), `operational_events/contracts/{event,registry}_test` (real event kinds), `architecture/sql_tables_test` (schema modules of other layers), `persistence/identity_text_collation_test` (every schema), `data/.../observation_envelope_observable_tripwire_test` and `integration/architecture_runtime_guard_test` (read Data and Control source and config). Three Platform support functions that read another layer's key leave Platform: `with_approval_required/1` becomes `Cadence.ActivationGovernanceFixtures` (Management, pinned; 20 test files import it), `telemetry_current_value_store_module/0` moves into Data's `RuntimeTestSupport`, `LayerJobRunner` moves to the root support (pinned `root`; each layer app gets its own when it is extracted).
- Consequence: no `(:cadence,` is left under `apps/cadence_platform`.

## DEC-AP-6: The config-inversion check knows the application namespaces; workspace tags the platform layer (AP)
- Choice: `ConfigInversion` reads `config :<app>` and `Application.*(<app>, key)` for the root and every layer app, keyed `{app, key}`; the moduledoc marker line is `Inversion (DEC-SP-4): config :<app>, :<key>` (the four platform ports now say `:cadence_platform`). `CompiledGraph.@projects` and `DependencyBoundary.source_reader` cover `apps/cadence_platform`. `.workspace.exs` has a `platform` layer tag (depends on foundation only); `domain` (the layers still in `cadence`) and `application` may depend on it.
- Consequence: each extraction adds its app to `CompiledGraph.@projects`, its tag to `.workspace.exs`, and its markers flip with its keys.

## DEC-AP-7: The platform boot check is an ordinary test (AP)
- Choice: `Cadence.Platform.BootTest` lives in `test/cadence/platform/boot_test.exs` and checks the live app (`Application.started_applications/0` holds `:cadence_platform` and none above it; the layers' supervisors are not running). `mix test` in the app starts only what `mod:` starts, so the old no-start plane suite is not needed; `mix test.planes` runs it by path (`run_app_tests/2`).

## DEC-AD-1: `Cadence.Data.Application` starts `Cadence.Data.Supervisor`, which owns the three loose children, the runtime root and Data's retention (AD)
- Context: DEC-CP-2 left to AD whether the app's `mod:` supervisor owns `WatermarkCoalescer`, `SemanticSnapshotNotifier` and `TCPSocket.ConnectionStateSupervisor`, and AP's follow-up said Data's retention rules leave the root's one `Retention.children/3` call.
- Choice: a new `Cadence.Data.Supervisor` (one_for_one) starts, in this order: the three children, `Data.Runtime.Supervisor` (still Data's runtime root, same composition, same name and restart behaviour), Data's seven retention rules (`Retention.children/3`, with `Data.Retention.platform_settings/0` passed as before) and the QuestDB observation retention job. `Cadence.Data.Application` builds `Data.Composition.from_application/0` and starts it. `Cadence.Application` keeps Platform's two rules (`Jobs.Retention`, `OperationalEvents.Retention`) in its own `Retention.children/3` call, with the same `passed` settings.
- Consequence: relative order inside Data is unchanged. Two changes from the single `Cadence.Supervisor`: the Reads caches (`DurableReceiptCache`, `RevisionPlans`, `PointParameters`) now start after the whole Data tree (they only read), and Data's retention sweepers start with Data instead of after Control and the job supervisor (they are periodic and need only the repo). The root composition still builds `composition.data` for Control and Reads; it is the same value, derived from the same config. The drain callback and shutdown order are unchanged (the root stops Control, then closes Data's admission; OTP stops Data after the root). `SessionTestSupport.install_default_policy!` replaces the runtime root under `Cadence.Data.Supervisor`.

## DEC-AD-2: Data's config namespace, job handlers and the import chain (AD)
- Choice: the 16 keys in `scripts/AD/config_keys.tsv` are `config :cadence_data` (scripted by `rewrite_config.py`; tuple lists, dynamic-key helpers, `:rpc` args and prose by hand). `:data_job_handlers` is `config :cadence_data, :job_handlers`; `RootComposition.job_handlers/0` and `LayerJobRunner` read it there. `uplink_session_policy` stays in the root's composition block, now under `:cadence_data` (Data reads it, Control owns the module); its `Inversion (DEC-SP-4)` line names `:cadence_data`. `config :os_mon` moves with the app and `:os_mon` leaves the root's `extra_applications`. A config file may be imported once per load, so each layer's `config.exs` imports the layer below (Data's imports Platform's) and the root imports only the highest layer it has.
- Consequence: AM, AC and AR import the layer below; the root imports the highest. `semantic_algorithm_implementations` stays `:cadence` (only the root's `ExtensionCatalog` reads it).

## DEC-AD-3: Data's tests run on `cadence_test_data_<p>`, with test ports and Data's own vocabularies (AD)
- Choice: `config/test_partition.exs` gives the `data` stack to `:cadence_data` (Platform and Data schemas). Data's `config/test.exs` names `Cadence.Platform.TestPorts` (new Platform test support, S0 design 2.3: empty registries and the four logical data sources) for `extension_ports` and lists Data's six operational-event vocabularies; the root's config names the real catalog and the full list after it (DEC-CP-6).
- Consequence: AM, AC and AR add their stack and, if they read a port, name the same double.

## DEC-AD-4: Data's no-start tests stay in `plane_test/data` of the app; the boot check is an ordinary test (AD)
- Choice: `test/cadence/data/boot_test.exs` (started apps, the Data tree's order, nothing above running) runs in `mix test`. The ten tests that need the application down (`plane_test/data` and five runtime files) run with `--no-start` and `CADENCE_TEST_PLANE=data` in `apps/cadence_data` (`mix test.data` runs the app suite, then them; `mix test.planes` runs the boot test and them). `plane_test/data/mission_generation_test.exs` no longer sets Control's `contact_scheduler` key (the app has no Control to start; `NotRunning` still asserts it).
- Consequence: the CI jobs `questdb-integration` and `ingest-journal-off` stay in `apps/cadence`: the `:questdb` and `:ingest_journal_matrix` tests are Control, Reads and root tests. `mix cadence.questdb.migrate|smoke` run there through the dependency. `scripts/ci/run_scale_tests.py` still selects a tag in `apps/cadence` only; Data's two scale tests are selected by file path (AZ decides the tag selection for every app).

## DEC-ORCH-27: AD start-order changes accepted; scale tags for AZ (orchestrator, 2026-12-13)
- Accepted (DEC-AD-1): the Reads caches start after the whole Data tree, and Data's retention sweepers start with Data. Both depend only on Platform. MS3's full run watches them.
- AZ: `scripts/ci/run_scale_tests.py` selects tags in `apps/cadence` only, so it must span every app (Data's `:scale` tests).

## DEC-AM-1: `cadence_management` has no `mod:`; its boot check asserts it starts nothing (AM)
- Context: DEC-ORCH-25.5 deleted `Management.Supervisor`; the throttle and the cache Management uses are Platform's.
- Choice: `apps/cadence_management` is a library application: `application/0` has no `mod:`, only `extra_applications`. `Cadence.Management.BootTest` (`mix test` in the app, an ordinary test) asserts `:cadence_platform` and `:cadence_management` are started, no app beside or above is, `Application.spec(:cadence_management, :mod)` is empty, no `Cadence.Management.*` process is registered, and no other layer's supervisor runs. The three tests that need the application down stay in `plane_test/management` (`mix test.management` and `mix test.planes` run them with `--no-start`).
- Consequence: a layer above starts nothing for Management; its boot test only needs the app loaded (the `Application.spec(:cadence, :applications)` start loops exclude it, as they exclude Data).

## DEC-AM-2: A layer's keys live in `config/layer.exs`; the import chain for sibling layers (AM)
- Context: DEC-AD-2 said each layer's `config.exs` imports the layer below and the root imports the highest. Management and Data are siblings above Platform; a root importing both `cadence_data/config/config.exs` and `cadence_management/config/config.exs` loads Platform's config twice, which Config refuses ("loading configuration recursively"). Chaining Data through Management (or the reverse) would give one app the other's test doubles and keys, against ADR-025 (Management must not see Data).
- Choice: each non-Platform layer has `config/layer.exs` (its own keys, plus its `dev.exs`/`test.exs`, importing no lower layer) and a `config/config.exs` that is exactly `import_config` of Platform's config and its own `layer.exs`. A project that runs several layers imports Platform's `config.exs` once and then each layer's `layer.exs`: the root does `platform/config.exs`, `data/layer.exs`, `management/layer.exs`. AC and AR add their own `layer.exs`; the root imports every layer's. Data's `config.exs` was split this way (rename to `layer.exs`, the Platform import moved to a new `config.exs`; no key changed).
- Consequence: lists a layer sets for a port key (`operational_event_vocabularies`, `extension_ports`) are replaced, not merged, so a layer's `test.exs` sets its own and the root's `config.exs` sets the full list after all the layer imports. Test config of a layer running alone: `Cadence.Management.TestPorts` (below).

## DEC-AM-3: Management's config namespace and its test ports (AM)
- Choice: the 20 keys in `scripts/AM/config_keys.tsv` are `config :cadence_management` (scripted by `rewrite_config.py`; the multi-key list in the root config, `management_job_handlers` -> `config :cadence_management, :job_handlers`, and the layer defaults by hand). `approval_tightening`, `activation_governance`, `catalog_*`, `composition_pins`, Management's own `configuration_kinds` and the dev/test values (`opportunity_capability_secret`, the binding-set storage verifier) are set in Management's own config. The inversion keys whose value names a higher layer's module (`configuration_generation`, `config_users`, `scid_sharing`, `spacecraft_traffic`, `withdrawn_decisions`: Control; `provider_delivery_generations`: Reads) and the full `configuration_kinds` list (Control owns two kinds) stay in the root's composition block, now under `:cadence_management`. Their `Inversion (DEC-SP-4)` marker lines name `:cadence_management`. `data_sources` stays `:cadence` (only Reads and the root read it).
- Test ports: Management's `config/test.exs` names the new `Cadence.Management.TestPorts` (Management test support): Platform's double with the first-party provider adapter key (`:tcp_socket`) and transport family keys (`:heartbeat_monitor`, `:uplink_gateway`) a Management profile or transport names. The real registries are Data's, which Management does not see; the keys are the ones those registries hold (read from the registry when the double was written).
- Consequence: AC and AR read `provider_confirmation_window_ms` and the Management keys from `:cadence_management`. The test database is `cadence_test_management_<p>` (Platform and Management schemas).

## DEC-AM-4: Two Management tests that read every layer's tables and sources are root tests; the dashboard fixtures live in Management (AM)
- Context: `DecisionRecordRetentionTest` (trigger of every decision table, the lib scan of every app, the FK check) and `DevSeedGuardTest` (every decision schema in `Cadence.Management` and Control) need Control's tables and modules. TS homed them by compile references only.
- Choice: both moved to `apps/cadence/test/cadence/root/management/{governance,integration}/` (pinned `# planes:home root`, DEC-AP-5), with the modules of both apps and the new lib path. `apps/cadence/test/fixtures/dashboards` (the dashboard document fixtures, used by Management's contract tests, Reads and Web) moved to `apps/cadence_workspace/test/fixtures/dashboards`, the lowest user; the Reads and Web paths follow.

## DEC-AC-1: `Cadence.Control.Application` starts `Cadence.Control.ApplicationSupervisor`: Control's root and its two sweepers (AC)
- Context: Control's root (`Cadence.Control.Supervisor`) was a child of the root's `Cadence.Supervisor`, built from the root composition; `PassPrediction.Maintenance` and `EphemerisUploads.Retrier` were children of the root too, started by `Cadence.Application` from `config :cadence`; `OutboundGuard.validate_config!/0` ran first in the root's `start/2`.
- Choice: the app's `mod:` is `Cadence.Control.Application`. It validates the provider outbound allowlist (the node stops there if it is malformed), builds `Control.Composition.from_application/0` (the event bus and Data's runtime namespace are the same defaults the root composition passes; the session policy is read from `:cadence_data`) and starts a one_for_one `Cadence.Control.ApplicationSupervisor` with `Cadence.Control.Supervisor` first, then the maintenance sweeper and the upload retrier (each only when its `enabled?` key allows). The root's drain callback terminates `Cadence.Control.Supervisor` under `Cadence.Control.ApplicationSupervisor` (it was `Cadence.Supervisor`), then closes Data's admission, as before; the sweepers keep running through the drain, as they did.
- Consequence (start order): Control now starts before the root's three Reads caches (`DurableReceiptCache`, `RevisionPlans`, `PointParameters`), which only read and which no Control code uses; the sweepers start before the job supervisor and the root's retention rules (both enqueue by schedule, 30 s and 1 h after start, and write durable rows). Order inside Control, and Control after Data, are unchanged. `plane_supervision_test` terminates and restarts Control under the new parent.

## DEC-AC-2: Control's config namespace, layer chain, test ports and job handlers (AC)
- Choice: the 18 keys in `scripts/AC/config_keys.tsv` are `config :cadence_control` (scripted by `rewrite_config.py`; the helpers that put and delete a key by variable, and the job handlers, by hand). `control_job_handlers` is `config :cadence_control, :job_handlers`. `ephemeris_pairs` names a Reads module, so it stays in the root's composition block, now under `:cadence_control`. The root's `Cadence.Application` reads the two job policies it captures (`managed_questdb_provisioning`, `tsdb_backend_lifecycle`) from `:cadence_control`. Control's `config/layer.exs` has its own keys; its `config/config.exs` is Platform's config, Data's `layer.exs`, Management's `layer.exs` and its own (DEC-AM-2); the root now imports Platform's, then Data's, Management's and Control's `layer.exs`.
- Test config: `config/test.exs` of the app names `Cadence.Data.TestPorts` (new Data test support: Platform's double with Data's real provider adapter and transport family keys), Control's own modules for the five inversion keys whose module Control owns and the session policy, the full change-set kind list and the vocabulary list of Data, Management and Control. The root's config names the real catalog and the full list after them.
- Consequence: AR reads the Control keys (and `ephemeris_pairs`) from `:cadence_control` and `reads_job_handlers` from `:cadence` until it moves it. The test database is `cadence_test_control_<p>` (Platform, Management, Data and Control schemas).

## DEC-AC-3: Five control tests that need a Reads or root module through config are root tests; two test support modules move down (AC)
- Context: TS homed tests by compile references; five Control-named test files reach Reads or the root only through a configured port, which compile references do not show.
- Choice: `inbound_delivery_tls_test` (`provider_delivery_generations` is Reads' module), `reconciler_test` (the root `ExtensionCatalog`'s algorithms), `ephemeris_reconcile_test` and `ephemeris_uploads_test` (`ephemeris_pairs` is Reads' module) and `reads/dashboards/extension_definition_test` (the catalog's source adapters) move to `apps/cadence/test/cadence/root/control/`, pinned `# planes:home root`. `Cadence.TestSupport.LayerJobRunner` (reads config only) moves to Platform's test support, the lowest home `check_homes` computes; it was pinned root only because it named the layers' keys.
- Consequence: the root's `test.root` runs 137 tests (was 95). A later Control test that needs a port's real value goes there too.

## DEC-AC-4: The QuestDB and journal-off CI jobs run the Control app too (AC)
- Choice: `questdb-integration` and `ingest-journal-off` loop over `apps/cadence_control` and `apps/cadence`, each with its own grep gate for the tag; the Control app's `test_helper.exs` excludes `:questdb` and `:scale` as the root's does. Control owns four `:questdb` modules and six `:ingest_journal_matrix` ones; Reads and the root keep the rest. The two QuestDB Mix tasks run in `apps/cadence` through the dependency (DEC-AD-4).
- Consequence: `scripts/ci/run_scale_tests.py` still selects a tag in `apps/cadence` only; Control's `:scale` tests run by file path. AZ decides the tag selection for every app (DEC-ORCH-27).

## DEC-ORCH-28: AC start-order change accepted (orchestrator, 2026-12-13)
- Accepted (DEC-AC-1): Control starts before the root's three read-only Reads caches. The pass-prediction sweeper and the ephemeris-upload retrier (delayed 30 s and 1 h, durable writes) start in `Cadence.Control.ApplicationSupervisor` before the job supervisor. MS3's full run watches them together with DEC-ORCH-27.
- AR fixes AM's leftover: `check_homes` reports `Cadence.Management.TestPorts` as too high in `apps/cadence_management`.

## DEC-AR-1: `Cadence.Reads.Application` starts `Cadence.Reads.ApplicationSupervisor`: the three caches and the two Reads supervisors (AR)
- Context: the root's `Cadence.Application` started `DurableReceiptCache`, `RevisionPlans`, `PointParameters`, `Reads.Supervisor` and `Reads.Dashboards.Supervisor`, in that order, from `composition.reads`, ahead of the job supervisor and retention rules.
- Choice: the app's `mod:` is `Cadence.Reads.Application`. It builds `Reads.Composition.from_application/0` (the event bus and Data's telemetry policies are the same defaults the root composition passes; DEC-AC-1 did the same for Control) and starts a one_for_one `Cadence.Reads.ApplicationSupervisor` with the three caches, then the two supervisors, in the order the root used. The root's `Cadence.Application` no longer starts any Reads child.
- Consequence (start order): Reads starts after Control and before the root's own processes. Relative to what it started with, nothing changed order inside Reads; the job supervisor, the retention sweepers, Drain and the environment-admin reconcile now start strictly after the whole Reads tree (before, the Reads children were the first children of the root; the same). `plane_supervision_test` and the Reads boot test assert the new parents and the start order.

## DEC-AR-2: Reads' config namespace, layer chain, test ports and job handlers (AR)
- Choice: the 13 keys in `scripts/AR/config_keys.tsv` are `config :cadence_reads` (scripted by `rewrite_config.py`; the job handlers (`reads_job_handlers` -> `config :cadence_reads, :job_handlers`) and the data-source block by hand). `data_sources` is read by Reads (`persisted?`) and by the root's `Cadence.Application` (`bootstrap_defaults?`): Reads owns it. `data_source_adapters` names Reads' four source modules and Control's probe; the root's `ExtensionCatalog` reads it by `compile_env`, now from `:cadence_reads`, and it lives in Reads' `layer.exs`. `ephemeris_pairs` (`:cadence_control`), `provider_delivery_generations` (`:cadence_management`) and `derived_point_catalog` (`:cadence_platform`) name Reads modules and stay in the root's composition block. Reads' `config/config.exs` is Platform's config, Data's, Management's and Control's `layer.exs` and its own; the root imports all four layers' `layer.exs` after Platform's.
- Test config: Reads' `layer.exs` imports its own `test.exs`, which names the three Reads-valued keys, the test values of the Reads keys and `Cadence.Reads.TestPorts` (Reads test support, pinned to `reads`): `Cadence.Data.TestPorts` with the real source-adapter policy and the definitions of the configured sources, so Reads' dashboards and data-source tests resolve the four logical sources without the root catalog. The test database is `cadence_test_reads_<p>` (every layer's schema).
- Consequence: AZ owns what is still `:cadence` (the root's own keys: `semantic_algorithm_implementations`, `generators`). `LayerJobRunner.for_layer(:reads)` and `RootComposition` read `:cadence_reads`.

## DEC-AR-3: `Cadence.Management.TestPorts` is pinned to Management (AR)
- Context: `check_homes` reported it too high in `apps/cadence_management`: it needs only Platform. It is Management's double (it names the first-party adapter and family keys a Management profile uses), and Platform's `TestPorts` already exists beside it.
- Choice: `# planes:home management` on the file, as on the Management boot test and `activation_governance_fixtures` (DEC-AP-5). `Cadence.Reads.TestPorts` is pinned the same way (it needs Data's double only).
- Consequence: `check_homes` reports 0 in every app, `apps/cadence` included.

## DEC-ORCH-29: AR accepted; AZ must fix scale-test selection (orchestrator, 2026-12-13)
- Accepted (DEC-AR-1): Reads starts after Control and before the root's own processes. MS3 watches it with DEC-ORCH-27/28. Accepted (DEC-AR-3): `# planes:home` pins on the two test ports.
- AZ, required: `scripts/ci/run_scale_tests.py` (and `scale-tests.yml`/`scale-scorecard.yml` if they assume one app) must select `:scale` tests across every app. After AR, `apps/cadence` owns none, so `--only scale` would run nothing.

## DEC-AZ-1: Scale tests are selected per app, from the tag in the test files (AZ)
- Context: `scripts/ci/run_scale_tests.py` ran `mix test --only scale` in `apps/cadence` only; after AR that app owns no `:scale` test (DEC-ORCH-27, -29). Every app's `test_helper.exs` excludes `:scale`.
- Choice: for a tag filter the script scans `apps/*/test/**/*_test.exs` for `@tag`/`@moduletag`/`@describetag` of that tag and runs `mix test --only <tag>` in each app that has one (today `cadence_control`, `cadence_data`, `cadence_reads`; 10 files), one app after another per repeat, each on its own test database (`mix test` creates and migrates it, so the workflow's separate `db.setup.test` step is gone). A tag that no app carries fails `--validate`. A file path still runs that file in its owning app. Timings are merged per repeat; the report names `projects`, not `project`. `scale-scorecard.yml` runs `mix cadence.scale.run` against a live node and selects no test, so it needed no change.
- Consequence: `--only scale` finds Control's, Data's and Reads' tests. A new app with a scale test is found without editing the script.

## DEC-AZ-2: The checker's direction and composition-reference rules are deleted; unclassified stays (AZ)
- Context: Mix refuses both at compile time since AR: a layer app's `mix.exs` has no dependency on a higher layer or on the root, so the reference does not compile (`--warnings-as-errors`), and `mix workspace.check` refuses the dependency. The compiled graph the checker reads contains only references that compiled.
- Choice: delete `:direction` and `:composition_reference` (code, tests, summary counts). `Layer.allowed?/2` stays (config inversion asks whether a reader may depend on a configured module). `:unclassified_module` stays: surface, schema and SQL rules classify by prefix, so a module with none escapes them. The summary line keeps its shape: `Architecture dependency boundaries: N surface edges, ..., N config inversion edges.`, all counts must be 0. An app-prefix agreement rule (a module in `apps/cadence_<layer>` is named `Cadence.<Layer>`) was not added: nothing can put a module in the wrong app by accident, and the surface rule still sees it by name.
- Kept: surface, schema internal, Reads writes, raw SQL tables, schema prefix, config inversion, Contracts purity, unclassified, library purity, source size.

## DEC-AZ-3: Contracts purity flags environment reads; the four known reads moved to their top modules (AZ; DEC-ORCH-26)
- Context: the reference rule cannot see `Application.get_env` in `Contracts`; four modules did it.
- Choice: `Cadence.Platform.Architecture.ContractsEnvironment` scans a Contracts module's syntax tree for `Application.get_env/fetch_env/fetch_env!/get_all_env/compile_env/compile_env!/put_env/delete_env` and `System.get_env/fetch_env/fetch_env!/put_env/delete_env`; each is a `:contracts_purity` finding. Clock and id calls (`DateTime.utc_now`, `System.system_time`, `System.unique_integer`) stay allowed: 40 Contracts constructors default a timestamp, and a clock is a value, not configuration. The four reads moved, each to the feature's top module, with callers pointed at it:
  - `InvitationDelivery.deliver/3` -> `Cadence.Platform.Accounts.deliver_invitation/3` (the behaviour and its `Inversion (DEC-SP-4)` line stay in Contracts);
  - `ConfirmationWindow` (module deleted) -> `Management.ContactPlanning.confirmation_window_ms/0` and `confirmation_overdue?/2`; Control's `PlanConfirmation.window_ms/0` (a second reader of the same key) is gone, it calls the top module;
  - `OpportunityCapability.sign/verify` take the secret (`sign(payload, secret, opts)`); `ContactPlanning.sign_opportunity/2` and `verify_opportunity/2` read `:opportunity_capability_secret` and call them;
  - `CommandPolicy.evaluate/3` requires `:fleet_reach_threshold` and `policies/1` takes it; `Management.Commanding.fleet_reach_threshold/0` reads the key.
- Consequence: `mix cadence.architecture.check` reports 0 contracts purity edges with the rule on. A new config read in a Contracts module fails the gate.

## DEC-AZ-4: Root keys, the root's tag, the schema file (AZ)
- Choice: `config :cadence, :semantic_algorithm_implementations` stays under `:cadence` as the root's one genuine key (only `ExtensionCatalog` reads it, and the root owns the allowlist); `config.exs` carries a comment where it would be set, and the tests set it. `config :cadence, generators:` is deleted (no reader). `apps/cadence` is tagged `{:layer, :composition}` (was `:domain`; `.workspace.exs` `composition_boundaries`, the edge apps may depend on it). `priv/dashboard_document.schema.json` is not unreferenced (`docs/how-to/manage-dashboards-as-code.md` links it as the authoring contract), so it moved to `apps/cadence_management/priv/` with the link; `apps/cadence/priv` is gone. `dev/ingress-benchmark` set the Repo config under `:cadence` (stale since AP); it now uses `:cadence_platform`.
- Docs: prose naming `config :cadence, :<key>` was rewritten with the key tables under `scripts/A?/config_keys.tsv` (apogee api and domain docs, the dashboards design, the simulator doc, the archive-backend how-to).

## DEC-PA-1: `Platform.Administration` is split into `PlatformAdmins`, `PlatformAudit`, `OrganizationPeople` and `Missions` (follow-up to DEC-ORCH-20)
- Context: `Platform.Administration` was 27 forwards over two features (admin mode, organization people), the platform audit and the console mission create.
- Choice: `Platform.PlatformAdmins` (9: `authorize`, `record_admin_mode`, `create_organization`, `invite_member`, `withdraw_invitation`, `issue_service_identity`, `rotate_service_identity`, `revoke_service_identity`, `organization_slug_suggestion`; the `admin_` prefix is dropped, the module name carries it; internals `ConsoleAdmin`, `Access`, `OrganizationCreation`, `OrganizationInvitations`). `OrganizationInvitations.create` is admin-mode only (it admits through `Access`), so it moved to `PlatformAdmins` instead of `OrganizationPeople`. `Platform.PlatformAudit` is a one-module feature (the top module is the store, with `PlatformAudit.PlatformEventRow`): `record_event`, `list_events`, `event_creators`, `actions`. `Platform.OrganizationPeople` (12 forwards; internals `Directory` (was `OrganizationPeople`, renamed so the top module could take the name) and `ServiceIdentityAdministration`). `Platform.Missions` gained `check_mission_slug` and `create_mission` (`Missions.ConsoleMissions`).
- `PlatformNames` was called only by Reads, so it is `Cadence.Reads.Administration.platform_display_names/2`: it admits through `PlatformAdmins.authorize/1` and runs the former `Accounts.PlatformDirectory.display_names` statement unchanged (that module is deleted).
- `Administration` has no `defdelegate`; the `PlatformNamesGuardTest` is `Reads.AdministrationTest`'s caller guard.

## Open follow-ups

One line each; the id names where the context is.

- DEC-ORCH-25.4: Grants. No read-only Reads database role yet; it needs a `Cadence.Reads.Repo` (second pool, credential, sandbox handling), best with a read replica or a separate read database. Until then the Reads-writes checker rule is the only enforcement.
- DEC-ORCH-20: `Platform.Administration` (27 forwards) is two features (admin mode, organization people); done in DEC-PA-1.
- DEC-ORCH-20: `Platform.Accounts.Contracts.ActorRef.names/2` queries the database and `SegmentArchive.Contracts.FlushTimer` calls `Process.send_after`; `Contracts` purity beyond references is a convention, the environment-read rule (`Application.*`/`System.*`) is DEC-AZ-3.
- DEC-Z1r-1 (from DEC-Z1-S6-3, DEC-Z1-S7-2): moving the dispatch of `acknowledge/3` and `retry/3` for all eight Reads attention sources into the console is open; the checker cannot see function-level writes.
- DEC-AZ-4 (AZ report): `docs/apogee` prose still has old `apps/cadence/lib/...` paths that no node rewrote.
- DEC-AZ-2 (AZ report): same-layer cross-feature internals are not a checker rule (S0 8.4).
- DEC-AZ-1 / DEC-ORCH-29: the multi-app `:scale` selection (`scripts/ci/run_scale_tests.py`) was only validated and listed locally; run `gh workflow run scale-tests.yml --ref <branch> -f 'filter=--only scale'` once on the hosted workflow. The scale tests themselves never ran after the split.
- DEC-ORCH-25.7 / landing: migrations added on develop after e2f5de614 must be folded into their layer's baseline (regenerate with `scripts/db/generate_baselines.sh`, check with `scripts/db/verify_baselines.sh`), and migration versions re-checked against every open PR.
- DEC-ORCH-25 (DB report): `dev/stack reset` with Docker/QuestDB and the REST seeds were not run end to end (Docker was down during DB). Every existing dev and test database holds the old single-schema layout and needs `dev/stack reset` (or `dropdb cadence_test<N>`); old `cadence_test<N>` databases can be dropped.
- DEC-ORCH-10, DEC-ORCH-24: full suites, CI and browser e2e ran once at MS3 and not per node; the first full CI run on the landed tree is the real test.
- BUG-ORCH-1 (fixed 2026-12-13, merges d5e3821f3 and 4c62715aa): `InboundDeliveryTLSTest` was a real bug, `function_exported?/3` on a not-yet-loaded adapter module; every dynamic probe now goes through `Cadence.Boundary.Modules.exports?/3`. `MonitoringPlanCacheTest`, `ListenerRefusalsTest`, `Reads.SourceTelemetry.PlanTest` (expression statistics before ANALYZE), `ContactSettlementTest` and `RelayLivenessTest` were test races, each fixed by waiting on the real event or giving the step a bound with measured evidence. Still open: the two unnamed `apps/cadence` failures and the "temporary database query failure" log line did not reproduce; the 5 s bound in `ContactSettlementTest` "a TSDB outage across one contact's LOS" tripped once under 14 CPU-burner processes.
- BUG-D2-1 (fixed 2026-12-13, merge d5e3821f3): `TCPSocketIngestMatrixTest` with the journal off could read several frames in one `recv`, sharing one receipt time; the test now sends a frame and waits for its row before the next.
- DEC-C2-6 / DEC-BF1-1: a restarted listener adapter announces its start and the reconciler pushes at once (done); nothing open.
