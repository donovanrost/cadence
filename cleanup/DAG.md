# Cleanup: work DAG

Each node is run by one Sonnet agent following [AGENT_GUIDE.md](AGENT_GUIDE.md) toward
[PLAN.md](PLAN.md). The orchestrator (an Opus session) schedules nodes, sets up worktrees, merges
branches, reviews design gates and triages milestones.

## Orchestration protocol

- **Branches.**
  - Integration branch: `cleanup/integration`, from `origin/develop` 667f21b98, checked out in
    the orchestrator's worktree. It has no upstream.
  - Node branch: `cleanup/<ID>`, in its own worktree at `~/.herdr/worktrees/cadence/cleanup-<id>`,
    cut from `cleanup/integration` once every dependency is merged
    (`cleanup/scripts/new-node.sh <ID>`).
- **Ready rule.** A node is ready when all its dependencies are merged.
  - Run **at most 3 nodes at once**. Laptop 1 already hosts six team agents and swaps under load
    (docs/TEAM.md).
  - Run at most one ■ barrier at a time, alone.
- **Merge.** The orchestrator merges finished nodes with `--no-ff`, in completion order, as
  `Merge node <ID>: <summary>` (`cleanup/scripts/merge-node.sh <ID>`).
  - Trivial conflicts (sorted lists, the ledgers) are resolved by hand.
  - Otherwise the node is replayed from its `cleanup/scripts/<ID>/`, or re-run on the new base.
  - The orchestrator runs the gate on `cleanup/integration` after each merge that touched code.
- **◆ Review gate (F1, F6a, B3b).** Design nodes whose dependents fan out. The orchestrator reviews
  the design, and may send the agent back, before any dependent starts.
- **■ Barrier (F2a–c, E4).** Wide mechanical rewrites. Drain in-flight nodes that touch the same
  half of the stack, run the barrier, then resume.
- **Milestones (M1, M2).**
  - The orchestrator runs the full local gate, then pushes `cleanup/integration` (a branch only,
    never develop) and dispatches CI on it: `gh workflow run ci.yml --ref cleanup/integration`.
    It asks the user before the first push.
  - Failures are triaged into BUGS.md, and a **BF-n** bug-fix node is scheduled when worthwhile.
- **Status.** PARTIAL and BLOCKED reports go back to the orchestrator, which re-scopes a follow-up
  node or unblocks the node and re-runs it.
- **Done.** After M2 and the last BF node, X1 removes `cleanup/`. `cleanup/integration` then waits
  for the user's landing decision: probably per-area PRs to develop, each with its Head's review.

Size: **S** less than half a session · **M** about one session · **L** a long session.

## Graph

```mermaid
flowchart TD
  S1[S1 gate + baseline]
  subgraph T1[Tier 1 · deletions]
    D1[D1 dashboards dead code]; D2[D2 dead reads/projections/replay]; D2b[D2b finish D2]; D3[D3 dead ground code]
    D4[D4 dead platform/accounts/web code]; C1[C1 legacy_activation]; C1b[C1b explicit baseline]; C2[C2 legacy_issue]
    FE1[FE1 console dead code]; D5[D5 second-pass sweep]; K1[K1 delete stale docs]; K2[K2 update docs]; K3[K3 CI doc]; W1[W1 wording + dead config]
    M1([M1 milestone])
  end
  subgraph T2[Tier 2 · defects]
    B1[B1 chart actions]; B1b[B1b chart live leftovers]; B2[B2 request briefs aggregate]; B3a[B3a archive retry parity]; B4[B4 one action per cell]
  end
  subgraph T3[Tier 3 · consolidation]
    F1{{F1 kit formatters ◆}}; F3[F3 attention endpoints]; F4a[F4a severity + value words]; F4b[F4b identity labels]
    F2a[[F2a format codemod ■]]; F2b[[F2b format codemod ■]]; F2c[[F2c format codemod ■]]
    F5a[F5a ApLoadMore]; F5b[F5b CSV, debounce, menu, tables]; F5c[F5c debounce leftovers]
    F6a{{F6a endpoint placement ◆}}; F6b[F6b endpoints batch]; F6c[F6c endpoints batch]; F6d[F6d api cycles]
    E1[E1 root Cadence facade]; E2[E2 Dashboards facade]; E3[E3 ProcessNamespace]
    B3b{{B3b shared segment store ◆}}; E4[[E4 param helpers ■]]
    M2([M2 milestone]); X1[X1 remove scaffolding]
  end
  S1-->D1 & D2 & D3 & D4 & C1 & C2 & FE1 & K1 & B2 & B3a & B4 & F1 & F4a & F4b & E3
  K1-->K2
  D1-->W1; D2-->D2b; D1-->D2b; D2b-->W1; D3-->W1; D4-->W1; C1-->W1; FE1-->W1
  W1-->D5; D3-->D5; C1b-->D5; D5-->M1; K2-->K3; K3-->M1; C2-->M1; C1-->C1b; C1b-->M1
  FE1-->B1; FE1-->F3
  F1-->F2a & F2b & F2c
  F3-->F2a & F2b & F2c; F4a-->F2a & F2b & F2c; F4b-->F2a & F2b & F2c; B1-->B1b; B1b-->F2a & F2b & F2c; B4-->F2a & F2b & F2c; M1-->F2a & F2b & F2c
  F2a-->F5a & F5b & F6a; F2b-->F5a & F5b & F6a; F2c-->F5a & F5b & F6a
  F6a-->F6b & F6c
  M1-->E1; D1-->E2; B3a-->B3b
  E1-->D6; D6-->T1; T1-->E4; E2-->E4; E3-->E4; B2-->E4; B3b-->E4; M1-->E4
  E4-->M2; F5a-->M2; F5b-->F5c; F6c-->F5c; F5c-->M2; F6b-->M2; F6c-->M2
  M2-->X1
```

## Waves (indicative; the ready rule governs; 3 at a time)

| wave | runnable together |
|---|---|
| 0 | S1 |
| 1 | D1 · D2 · D3 · D4 · C1 · C2 · FE1 · K1 (backend-heavy first) |
| 2 | K2 · W1 · B1 · B2 · B3a · B4 · F1◆ · F4a · F4b · F3 · E3 · E2 |
| 3 | M1, then F2a ■ · F2b ■ · F2c ■ (console drained), E1, B3b◆ |
| 4 | F5a · F5b · F6a◆ → F6b · F6c ; E4 ■ (backend drained) |
| 5 | M2 (+ BF-n), X1 |

---

# Phase 0

## S1: Gate script and baseline · M · deps: none · area: platform
**Goal:** one command every node runs, and a record of what was already red at the base.
1. Write `cleanup/gate` (bash, executable) taking `backend | frontend | all`, from the worktree
   root. It must print each step's name and exit code, and exit non-zero if any step failed.
   - It must not stop at the first failure.
   - It must never cap output.
   - It also prints `git rev-parse HEAD`.

   Mirror `.github/workflows/ci.yml` (read it; the "quality" job is the model).
   - **backend:**
     - `mix format.all --check-formatted`;
     - compile every project with
       `MIX_ENV=test mix workspace.run -t compile --order postorder --early-stop --env-var MIX_ENV=test -- --force --warnings-as-errors`.
       A plain root `mix compile` only builds the workspace app; don't use it.
     - `mix credo --strict`;
     - `mix workspace.check`;
     - the `cadence.extensions.check` and `cadence.architecture.check --summary` workspace runs,
       as CI does; the architecture check must say 0 new;
     - the dev-scripts check
       (`MIX_ENV=test mix run --no-start --no-compile ../../scripts/ci/check_dev_scripts.exs`
       from `apps/cadence_simulator`);
     - compile every app's test files without running them. Work out how: e.g.
       `mix test --exclude test` per app against the worktree partition, after `mix db.setup.test`.
       Note the DB need in the script.
   - **frontend:** the list in `frontend/AGENTS.md`:
     - `vp lint`, `vp fmt --check`;
     - `node tools/typecheck-workspace.mjs`;
     - `test:structure`, `lint:structure`, `test:tools`;
     - every project's test script, for the projects whose files differ from `cleanup/integration`
       (`git diff --name-only cleanup/integration...HEAD`; console and/or apogee-ui).
   - Run everything through `mise exec --`.
2. Run `cleanup/gate all` at the base and record it in `cleanup/BASELINE.md`: each step, exit
   code, wall time, and the exact failures if any.
3. Write `cleanup/scripts/new-node.sh <ID> [--frontend]`, the orchestrator's worktree setup:
   - `git worktree add -b cleanup/<ID> ~/.herdr/worktrees/cadence/cleanup-<id> cleanup/integration`;
   - `mise trust`;
   - clone `deps/` and `_build/` from the integration worktree with `cp -Rc` (APFS clone), or fall
     back to `mix deps.get` in every mix project including `packages/*`;
   - `dev/stack env`;
   - with `--frontend`, `pnpm install --frozen-lockfile` under `frontend/` and a check that
     `frontend/node_modules` is a real directory, not a symlink;
   - print the path.

   Also write `cleanup/scripts/merge-node.sh <ID>`: from the integration worktree, take the summary
   from the node report's title, run `git merge --no-ff cleanup/<ID> -m "Merge node <ID>: <summary>"`,
   then stop. Test both scripts on a throwaway node id and clean up after yourself (worktree,
   branch, dev slot).
4. Create empty `cleanup/BUGS.md` and `cleanup/DECISIONS.md` with a one-line header each.

---

# Tier 1: deletions

The survey's call-site claims are leads, not facts. Apply AGENT_GUIDE rule 2 to every item.

## D1: Dashboards dead code · M · deps: S1 · area: telemetry
Paths under `apps/cadence/lib/cadence/`.
- Delete with their tests, if verified dead:
  - `dashboards/source_incident.ex` (526 lines);
  - `dashboards/frame_lifecycle.ex`, `dashboards/frame_evidence.ex` (these three reference only each other);
  - `dashboards/render_item.ex`;
  - `DataSourceRegistry.facts/2` and `dashboards/data_source_registry/facts.ex`. Production uses
    `SourceRegistry.facts`.
- `dashboards/document_migration.ex`: delete the `v0_to_v1` / `migrate_legacy_widgets` path (about
  lines 89-234), if no code writes v0 documents and the stored-document version check makes v0
  impossible. Keep the module if later versions still migrate through it.
- Fix the stale moduledoc of `dashboards/data_source_registry.ex` ("v0 seam before persisted
  source bindings exist"). It now reads `Reads.DataSources`; say what it does.
- Delete the test-only adapters these leave unused (`test/support/dashboard_*_adapter.ex`) if
  nothing else uses them.

## D2: Dead reads, projections, replay, dispatch rows, limits leftovers · M · deps: S1 · area: telemetry, platform
Paths under `apps/cadence/lib/cadence/`. Delete with their tests, if verified dead:
- `projections/{activation_status,contact_status,command_status,managed_resource_status,data_source_bindings}.ex`
  (plane read facades from 2026-07-22, never wired in);
- `replay/diff.ex`, `reads/replay.ex`;
- `runtime/dispatch_records/dispatch_decision_row.ex` and `dispatch_work_item_row.ex`. If the
  `application_dispatch_*` tables then have no schema and no reader, record them as a follow-up;
  don't drop tables here;
- `reads/derived_telemetry.ex`, `reads/spacecraft/presentation.ex`;
- `reads/alarms.ex` and `limits/store/alarm_page.ex`, superseded by
  `semantic_observations/alarm_page.ex`; `limits/store/spacecraft_states.ex`.

Don't touch the live ground-limits lane (PLAN.md, out of scope).

## D2b: Finish D2 (test-only modules, dispatch tables) · M · deps: D2, D1 · area: telemetry, platform
Added by the orchestrator after D2 PARTIAL (DEC-ORCH-1). Read `cleanup/nodes/D2.md`.
- Delete these, which only tests use, and rewrite their users per AGENT_GUIDE rule 2:
  - `Projections.ActivationStatus` (`activation_vertical_slice_test.exs`);
  - `Projections.DataSourceBindings` (dashboards `data_sources_binding_history_test`,
    `data_sources_cache_policy_test`);
  - `Replay.Diff` and `Reads.Replay` (`replay_test.exs`): keep the diff as test support if the
    assertions need it;
  - `Reads.DerivedTelemetry` (three derived-telemetry and limits tests).
- `runtime/dispatch_records/dispatch_decision_row.ex`: nothing in lib writes it, and three
  `persist_telemetry_ingress*_test` files only count its rows. Delete the schema and those
  assertions.
- Drop the tables `application_dispatch_work_items` and `application_dispatch_decisions` with one
  new migration (AGENT_GUIDE rule 7), after checking that no SQL, view or QuestDB job names them.
- ADR 015 names `ContactStatus` and `CommandStatus`: update it.
- Run every test file you edit.

## D3: Dead ground and contacts code · S · deps: S1 · area: ground
- Delete with their tests, if verified dead:
  - `ground_networks/provider_contact_change.ex`;
  - `ground_networks/provider_webhook_authenticator.ex`;
  - `contacts/pass_clusters.ex`.
- `ground_networks/provider_context.ex`: delete `with_legacy_credential/3` (about lines 133-152;
  only a test calls it). Delete the `"legacy-provider-profile:"` `credential_ref` fallback (about
  line 161) if no current writer produces such refs; otherwise keep it and say why.
- `contacts/schedule_operations.ex:3`: drop the "shared by LiveVue and federation" wording.

## D4: Dead platform, accounts, applications and web code · M · deps: S1 · area: platform, commanding
- Delete with their tests, if verified dead:
  - `applications/json_boundary.ex` (application-host JSON boundary);
  - `management/settings_override_migration.ex` (a one-off `per_field_v1` migration; dev data is
    disposable);
  - `management/data_sources/credentials/external_secret_backend.ex`;
  - `management/data_sources/credentials/material_policy.ex` (a wrapper over
    `secrets/material_policy.ex`; retarget any caller);
  - `application_dispatch/registry.ex` (a 15-line compat wrapper over `Capabilities.Registry`;
    retarget callers);
  - `apps/cadence_web/lib/cadence_web/list_params.ex`;
  - `apps/cadence_simulator/lib/cadence_simulator/{drain_sink,sink_sweep}.ex` (check `dev/`
    scripts and the simulator CLI first).
- `accounts/authentication.ex`: delete `remove_legacy_bootstrap_admin/0` and its call on boot
  (about lines 25-26, 295, 346-362).
- `architecture/web_boundary.ex`: its `@legacy_prefixes` name directories that no longer exist, so
  it can never fire. Delete it and its use in `dependency_boundary.ex`, unless it also guards a
  live path. Verify against `mix cadence.architecture.check`.
- `CadenceWeb.static_paths ~w(favicon.ico robots.txt)` and the `Plug.Static at "/"` in
  `endpoint.ex`: `apps/cadence_web/priv` doesn't exist. Delete the plug and `static_paths` if
  nothing else serves through them.
- Security-sensitive (accounts): note in the report what changes at boot.

## C1: The legacy_activation revision kind · M · deps: S1 · area: mission-model (backend + console)
- Nothing writes revision kind `legacy_activation`, and migrations were re-baselined. Delete the
  kind and every branch for it:
  - `revision_row.ex:7`, `status.ex:244`, `rollback.ex:18,136` (`rollback_crosses_legacy`);
  - `config_controller.ex:214`, `config_json.ex:51,95`;
  - console `features/changes/rollback.ts:52`, `RevisionsTable.vue:30`.
- Delete `MissionModels.Comparison.legacy_baseline/3` (`comparison.ex` about 84-87, 156-160) and
  the "legacy activation path" it serves, if it only exists for that kind.
- Paths are approximate; find them by grepping `legacy_activation`, `legacy_baseline`,
  `crosses_legacy`.
- Update the console decoder's closed vocabulary. Run the touched console tests and the API
  contract tests for config revisions.

## C1b: Comparison baseline is explicit · S · deps: C1 · area: mission-model
Added after C1 (DEC-C1-1, DEC-ORCH-1).
- `MissionModels.Comparison.legacy_baseline/3` is the default baseline when `run/6` gets no
  `baseline_revision_id:`. Production always passes it (`reads/mission_model_approvals.ex`); only
  about 10 tests and `test/support/mission_model_fixtures.ex` rely on the default.
- Make the option required, delete `legacy_baseline/3`, and pass the baseline explicitly in the
  tests and fixtures.
- Also drop the remaining "legacy activation" comments C1 left in code.

## C2: AutomationGrant.legacy_issue · M · deps: S1 · area: commanding (security-sensitive)
- `legacy_issue` is never set true; it defaults to false. Delete the field and its branches:
  - `automation_grant.ex:243`;
  - `automation_grant_review.ex` (about 109-180, 414);
  - `planning_grants.ex` (118, 246-249);
  - `grant_suspension.ex:96`;
  - the console `features/planning/grant-refusals.ts`.
- Drop the column with a new migration (AGENT_GUIDE rule 7), and remove it from the API JSON and
  the console decoder.
- Run the grant, approval and suspension tests in full for the touched modules.
- In the report, describe exactly which authorization decisions could change (the expected answer
  is none).

## FE1: Console dead code · M · deps: S1 · area: console
Under `frontend/apps/console/src/`:
- Delete the eight `*_LIVE = true` rollout constants and keep only their live branch:
  - `activations/api.ts:24,26`, `investigate/tail.ts:14`, `providers/grants.ts:29`;
  - `contacts/singleBookings.ts:23`, `catalog/artifact.ts:27`;
  - `spacecraft/configuration/api.ts:19`, `apps/api.ts:44`.

  Grep `_LIVE` to find all 29 references.
- Delete `dashboards/chart/chart-uplot.ts` (`synchronizeCursor`, imported nowhere).
- `fleet/index.ts:34` re-exports `fixtures.ts` from a production entry. Move the fixtures under
  test support so they aren't exported.
- Delete the three legacy redirect routes (`ops.dashboard.edit`, `org.people.invite`,
  `org.people.services`) if nothing links to them.
- `contacts/contactEnd.ts:57,76`: delete the "legacy bare reason" and "legacy cancel without an
  action record" handling, if the current API (check the controller and JSON view) can't send
  those shapes.
- Barrel exports nobody imports outside the feature: remove the ones you verify (the survey
  estimated about 80; `protocol/index.ts` has almost no users). Don't delete the underlying
  modules if the feature uses them internally.
- Don't touch `dashboards/chart/chart-runtime.ts`; that's B1.

## K1: Delete stale docs · M · deps: S1 · area: platform (docs)
Delete, then fix every inbound link: grep the repo for each deleted path, README included.
- Root files: `PLAN.md` (Epsilon3-era); `ux_cleanup_goals.md`; `.codex/goal.md` and `.codex/status/`
  if they are stale agent state.
- `docs/superpowers/` (34 files of brainstorm specs and plans for LiveView pages) and the
  `.superpowers/` line in `.gitignore`.
  - `README.md` links `specs/2026-07-12-contact-scheduling...`. If that content is still the
    best description of contact scheduling, move it to `docs/architecture/`. Otherwise drop the
    link.
- In `docs/apogee/plans/`, the finished plans: `legacy-deletion.md`, `c1-ops-deletion.md`,
  `parity-ops-c.md`, `parity-ops-d.md`, `app-surfaces.md`, and `dashboards-live.md` /
  `dashboards-slice6.md` if finished. Also `docs/apogee/qa/audit-38-release-targets.md`.
- `docs/architecture/ops-initial-state-audit.md`, `docs/ci/browser-in-ci-ok.md`.
- In the docs root:
  - `dashboard-feature-maturity-handoff.md` (11.9k lines), `dashboard-feature-maturity-checklist.md`;
  - `architecture-and-test-performance-review.md`;
  - `dashboard-and-ops-ia-delivery-plan.md`, `dashboard-information-architecture-and-page-structure.md`;
  - `dashboard-grafana-*`, the 11 `chaos-*-2026-10-2x.md` result logs,
    `runtime-improvement-opportunities-2026-10-22.md`.
- `README.md`: delete the "Legacy Code" section.

If a deleted doc is the only record of a still-true decision, keep that fact: move it into the
current doc that owns the topic, or into `docs/apogee/DECISIONS.md` if it's a decision.

## K2: Update current docs · M · deps: K1 · area: platform (docs)
- `docs/decisions/_index.md`: mark ADR-023 (frontend federation transport) and ADR-024 (host
  composition) superseded by DECISIONS #116, in the files and in the index. Trim ADR-016's
  frontend parts. ADR-017 uses "federation" in the identity sense; leave it.
- `docs/authz/web-layer.md` (about 245, 297) and `policy-and-access-modules.md` (127-129): drop the
  LiveView socket and on_mount rows.
- `docs/ci/plan.md`: drop the federation rows.
- `docs/how-to/add-a-provider-adapter.md` (63, 93, 142): rewrite the LiveView steps for the console.
- `docs/dev-environment.md:40`: drop "LiveView sockets".
- `docs/test-suite-audit.md` and `docs/dashboards-visualization-engine-design.md`: update the
  LiveView parts for the console (44 and 31 hits), or delete the doc if nothing current remains.
- Added after FE1 and K1 (see their reports):
  - `docs/apogee/ux/screens/People.md`, `ux/information-architecture.md` and
    `ux/reviews/2026-11-12-s7-boards.md` still name the routes FE1 deleted
    (`ops.dashboard.edit`, `org.people.invite`, `org.people.services`);
  - `docs/architecture/simulator-provider-contract-v1.md`, moved by K1, may carry stale stage
    wording;
  - the docs still mention `RenderItem`, which D1 deleted.

## D5: Second-pass dead-code sweep · M · deps: D3, C1b, W1 · area: all (backend + console)
Added by the orchestrator. Every deletion can leave its callees dead. Collect them before M1.
1. Leads already reported by nodes:
   - `ProviderContext.from_provider_profile/1`, a "temporary bridge" that is now test-only (D3).
   - `ProviderClients.Registry.fetch_webhook_authenticator/1`, which has no caller and always
     errors (D3).
   - `Secrets.ExternalBackend`, possibly test-only now (D4). The `SecretBackend` behaviour has
     one implementer left; keep a behaviour only if a test double or config swap needs it.
   - `pass_contact_fields.ex` `ended/2`'s "legacy only" clause: a canceled contact without an
     action record. If no current path cancels without one, delete the clause and the console's
     `contactEnd.ts` `at === null` wording together (FE1).
   - From W1: `Dashboards.RenderWidget`, `RuntimeComposition.from_application/1` and
     `Catalog.Artifact.build_from_upload/4` look test-only.
   - From W1, a naming leftover: `Management.Settings` tags its own sections
     `owner: %{kind: "host"}`, matched by the settings golden test, and the applications modules
     keep internal "host" names such as `ensure_host_scope`. Rename them to what they are now,
     with a script.
2. Rerun the static scan.
   - `cleanup/scripts/dead_modules_xref.exs` runs Erlang xref over the compiled test-env beams.
     Run it with `XREF_OUT=<dir> mise exec -- elixir cleanup/scripts/dead_modules_xref.exs`
     from the worktree root, after a test-env compile.
   - It lists modules no other module calls. Filter out entry points: controllers, JSON views,
     channels, sockets, Mix tasks, the Application, protocol impls, supervised children named in
     config, and test support.
   - Then apply AGENT_GUIDE rule 2 to each remaining candidate.
3. Delete what is dead under DEC-ORCH-1. List every remaining candidate you kept, with the
   reference that keeps it alive.
- Console: repeat the FE1 unused-barrel check for files that the deletions since FE1 left with no
  importer.

## K3: Rewrite docs/ci/plan.md from the real CI · S · deps: K2 · area: platform (docs)
Added after K2. `docs/ci/plan.md` is a historical plan: it names a nonexistent `frontend.yml` in
several places. `ci.yml`'s header points readers to it.
- Rewrite it to describe what `.github/workflows/*.yml` actually run today: the jobs, path
  filters, the draft rule, `ci-ok`, partitions, caches and the scale workflows. Verify every
  statement against the workflow files.
- Delete what was only a plan.

## W1: LiveView-era wording in code, dead dev/CI config, host leftovers · M · deps: D1, D2, D2b, D3, D4, C1, FE1 · area: platform, console
- Moduledoc and comment wording that names LiveView, LiveVue, federation, "page adapter" or
  "ops-console":
  - `catalog/artifact.ex:85`;
  - `dashboard_directory_controller.ex:270`, `channels/console/dashboard_channel.ex:11`;
  - dashboards: `render_widget.ex:3`, `runtime_fact_consumer.ex:7`,
    `publish_readiness_payload.ex:5`, `investigation_preset.ex:6`, `source_freshness.ex:7`,
    `dashboard_contract.ex:6`, `document.ex:6`, `runtime_composition.ex:5,135`;
  - `control/limit_definition_kind.ex:13`, `ops_workspace_url.ex`;
  - console `providers/grants.ts:18`;
  - `frontend/.../playwright.config.ts:33` ("LiveView sign-in page").

  Grep for more: `LiveView|LiveVue|live_vue|federat|host app`. Say what the code does now.
- `applications/host_context.ex`, `:unsupported_application_host_context`, and the "authenticated
  application host" wording in `application_installations.ex:461` and
  `reads/applications/telemetry_decom_status.ex:25`: rename the live code to what it is now
  (the console's application context). This is a rename, so script it.
- Added after D4: `Applications.JSONBoundary` ("JSON boundary for generic application-host
  data") is live (`contacts/schedule_operations.ex`, `contacts/search_output_bound.ex`). Fix its
  moduledoc, and rename it if "application" no longer describes its users.
- `apps/cadence_web/test/cadence_web/settings_sections_golden_test.exs:7` and
  `test/support/golden/settings_sections.json`: remove the deleted host half and the `"host"` flags.
- Dead dev and CI config:
  - `dev/sre_observability_demo.exs` (about 943-961) prints deleted `/missions/:id/ops/*` URLs;
  - `scripts/synthetic_telemetry.py:24` uses fake `/ops/*` routes;
  - `.gitignore` lines for `priv/static/assets` and `/assets/node_modules/`;
  - the `.gitleaks.toml` `reader-host-csrf` allowlist entry;
  - `frontend/pnpm-workspace.yaml` `allowBuilds: vue-demi`;
  - the `ci.yml` scale filter naming `config/dev.exs`;
  - `frontend/ast-grep/migration-baselines.json` if it's fully empty and nothing reads it.

  Verify each one is unused before removing it.

## M1: Milestone 1 · deps: D5, K3, C2, C1b · orchestrator · DONE (local gate only, DEC-ORCH-4)
Full local gate on `cleanup/integration`, then CI dispatch (protocol above). Triage into BUGS.md,
then BF-1 if needed.

---

# Tier 2: defects

## B1: Chart actions do nothing · M · deps: FE1 · area: console
- `features/dashboards/chart/chart-runtime.ts` is a versioned host port
  (`"cadence.dashboard.chart-runtime.v1"`, `version: 1`). Only its test provides
  `CHART_RUNTIME_PORT`, so in the console every chart action silently does nothing:
  `open_data_link`, `open_evidence`, `set_chart_time_range`, and the `append` topic.
- Remove the port and the `pushEvent` threading through:
  - `chart-surface.ts`, `chart-controller.ts`, `chart-events.ts`, `chart-limits.ts`,
    `chart-plot.ts`, `chart-selection.ts`;
  - `TelemetryChart.vue`.
- Wire each action to the console's own mechanisms:
  - links and evidence navigate with the router to the screens that show them; find the existing
    routes;
  - a time-range selection updates the dashboard's time-range model;
  - `append` comes from the live socket (`@/live`) if the chart is meant to stream.
- If an action has no console destination yet, remove its affordance; don't leave a dead button.
- Write the decisions in DECISIONS.md, and add tests that prove each action does something.

## B1b: Chart live leftovers · S · deps: B1 · area: console
Added after B1 (see `cleanup/nodes/B1.md`).
- With `append` gone, these have no production caller (test-only, so dead per DEC-ORCH-1):
  `ChartLive.recordLiveActivity`, `ChartModel.appendSeriesPayload`, `seriesPayloadPointCount`,
  `seriesPayloadLatestTimestampMs`. Delete them and their tests, after checking for any other
  importer.
- Defect: an empty live chart's live edge shows "SYNC" forever. Find what should end the sync
  state. The live snapshot arriving through `@/live` and `updateSnapshot` is the likely signal.
  When the connection isn't `live`, show stale per UI rule 4. Add a test.
- `ChartLive.liveStreamState` reads `#ops-dashboard-show-page`, a DOM id from the deleted LiveView
  host. Replace it with the console's own state (`useConnection()` and the dashboard's live
  subscription), or delete the branch if nothing needs it.
- Don't convert time formatting; that's F2b.

## B2: Per-target request loops in command requests · M · deps: S1 · area: commanding (backend + console)
- `features/commands/request/ValueChanges.vue:38-43` fetches the brief for each member request,
  so the number of requests grows with the targets. That breaks rule 7 (500 spacecraft is the
  floor).
- `RequestBrief.vue:44` makes one request per command position.
- Add a server aggregate: one request returns what the screen needs for all members, paginated if
  unbounded. Add the endpoint and decoder per the UI rules, and switch both components to it.
- Check `telemetry/useSeries.ts:60` (one request per selected series). Leave it if the series
  count is bounded by user selection, and say so.
- Add controller tests, and a query-count check for the new endpoint if a pattern exists
  (grep `assert_query_count` or similar).

## B3a: Record-archive retry parity · S · deps: S1 · area: telemetry, platform
- `ingress_archive/` and `protocol/record_archive/` each have a `store_segment_object`.
  - The ingress one handles an idempotent retry: `{:ok, ^payload}`, then a directory re-sync.
  - The record-archive one doesn't.
- Confirm the difference matters: what happens when a record-archive segment write is retried
  after a partial failure? Write a failing test first, then fix the record-archive side.
- Don't extract the shared store here; that's B3b.

## B4: One action per cell · S · deps: S1 · area: console
- Rule 9 says secondary actions go in one `ApMenuButton` per row.
- `spacecraft/RoutingRulesPanel.vue:82-86` has Edit and Remove… buttons in one cell.
- `dashboards/playlists/PlaylistsScreen.vue:114` has Present next to a menu. Decide whether Present
  is the row's primary action or a menu entry, and record the decision.
- `sources/{SourceBindings,MissionBindingsTable}.vue` work around the rule with separate Switch and
  History columns. Fold them into the row menu. Don't merge the two tables; that's F5b.
- Keep the a11y rules: label each menu, and don't lose focus to `<body>` after Remove.

---

# Tier 3: consolidation

## F1: Kit formatters and a guard ◆ · M · deps: S1 · area: console
- Read `frontend/packages/apogee-ui/src/lib/format.ts` and list what exists (`formatHourMinute`,
  `formatCount`, …). Then design the missing formatters the console hand-rolls, consistently named
  and documented:
  - `HH:MMZ` from an ISO string;
  - "MM-DD HH:MMZ unless today, then HH:MMZ" (written separately in `alarms/list.ts` ×2,
    `contacts/singleBookings.ts:238`, `now/attentionWords.ts:short`, `contacts/contactEnd.ts`,
    `scheduling/unconfirmed.ts:shortWhen`, `commands/groups`);
  - a day label (instead of `toLocaleDateString` in `scheduling/{day-strip.ts:50,names.ts:78,SubmitSheet.vue:82}`);
  - bytes (`formatBytes` and `formatMiB` both live in `catalog/`);
  - an mm:ss countdown (`auth/retry-after.ts`, `contacts/singleBookings.ts:172`,
    `dashboards/playlists/PresentLine.vue`);
  - whatever variant `telemetry/PlotPanel.vue:43` and `dashboards/settings/present.ts:7,135` slice
    from the kit's output today.
- Every formatter keeps UTC with `Z` and the `T−`/`T+` conventions (design-language §8). Unit-test
  each one.
- Add an ast-grep rule under `frontend/ast-grep/` that flags ISO string slicing for time display
  (`.slice(11, 16)`, `.slice(5, 10)`, `.slice(0, 10)` on strings named like times) and direct
  `toLocale*String` calls in `apps/console/src`. The rule may start with an allow-list baseline
  of today's hits, shrink-only, that F2a-c drive to zero.
- **Review gate:** your report lists the final API. The orchestrator approves it before F2a-c
  start.

## F3: One implementation of the attention endpoints · S · deps: FE1 · area: console
- Attention acknowledge and resolve, two endpoints, are implemented 5 times:
  - `contacts/attention.ts:51,61`;
  - `now/stuckRow.ts:112`, `now/archive.ts:132`, `now/jobs.ts:110`, `now/useQueueCommand.ts:51`.
- Keep one function per endpoint in `now/api.ts`, exported through `now/index.ts`, and make every
  caller use it.
- Don't move the attention model out of `now`; feature boundaries are out of scope.

## F4a: Severity and JSON-value words, once · M · deps: S1 · area: console
- Severity word maps keyed by the severity union:
  - to `"crit"`: `now/actionQueue.ts:37`, `telemetry/api.ts:54`, `palette/mobile.ts:23`;
  - to `"Critical"`: `investigate/points/api.ts:106`, `timeline/eventDetail.ts:26`,
    `palette/sources.ts:23`;
  - as CSS: `fleet/FleetMatrix.vue`, `timeline/DensityStrip.vue`.

  Make one source of truth per form: short word, long word, tone. Put it where the vocabulary's
  decoder lives, or in `apogee-ui` if the kit already owns severity tones. Write the decision down.
- The "JSON-text value as words" helper exists 6 times:
  - `now/actionQueue.ts:308 flightValue`, `now/providerChange.ts:valueWords`;
  - `commands/groups/{needsYou.ts:shown,resolved.ts:shownValue}`;
  - `changes/itemLines.ts:shown`, `commands/args.ts`.

  Make it one, keeping every edge case any copy handles.

## F4b: Identity labels, once · M · deps: S1 · area: console
- Spacecraft identity is assembled by hand in many places:
  - "Unknown spacecraft" appears in 38 files;
  - `SCID ${…}` templates in 25;
  - plane/slot labels (`P02 · slot 03`) with `padStart` in 15 (fleet, investigate, commands,
    mobile).
- Make one identity formatter (name + SCID, and the plane/slot label) following rule 5: name and
  SCID on every target row, never a dash for an identity. Then convert every site with a script.
- Coordinate with F2: you touch label code, F2 touches time code. Keep each edit to the label
  expression.

## F2a / F2b / F2c: Time-format codemod ■ · M each · deps: F1, F3, F4a, F4b, B1b, B4, M1 · area: console
- Replace hand-rolled time and number formatting with the F1 formatters, and drive the F1 rule's
  baseline to zero for your batch:
  - the 14 local `hhmm` helpers;
  - `.slice(11,16)` and other ISO slicing in about 63 files;
  - `toLocaleString("en-US")` where `formatCount` exists (`changes/{api,itemLines}.ts`,
    `catalog/approval/*`);
  - `dashboards/model/time-range.ts:formatUtc`, `investigate/sample/words.ts`,
    `dashboards/chart/chart-plot.ts`, `changes/kindSchema.ts:formatSeconds`, `review/format.ts`.
- Batches by feature folder, so the three can run in parallel without overlap:
  - **F2a:** now, contacts, scheduling, replan, resolutions, planning, review.
  - **F2b:** alarms, commands, investigate, telemetry, timeline, dashboards, fleet, mobile.
  - **F2c:** everything else.
- **F2b also, added after F4a:** delete the `shownValue` alias in
  `commands/groups/resolved.ts`. Switch its importers (`contacts/recordWords`,
  `commands/request/{ownValues,historyWords}`) to `jsonText` from `@/api`.
- **F2b also, added after F4b:** `commands/request/ValueChanges.vue` and `RequestBrief.vue`
  still hand-write "Unknown spacecraft" (B2 rewrote them while F4b ran). Use `craftName`/`craftLabel`
  from `@/ui`.
- **F2b also, added after E2:** `features/dashboards/editor/contracts.ts` still lists the
  `"migration"` version kind, which the backend no longer sends. Remove it from the vocabulary and
  any word map keyed by it.
- **F2c also, added after F4b:** add an ast-grep rule against the "Unknown spacecraft" literal
  and hand-built `SCID ${…}` labels in `apps/console/src` (outside tests), beside F1's rule.
- Script the mechanical part. Check each replaced site renders the same string; the unit tests of
  the touched files must pass unchanged unless the old output broke the rules (e.g. a missing `Z`).

## F5a: ApLoadMore · M · deps: F2a, F2b, F2c · area: console
- Add `ApLoadMore` to `apogee-ui`, bound to `usePagedQuery`'s state: loading, failure with retry,
  end of list. Follow the kit's conventions and a11y; it gets its own tests.
- Replace the load-more footers:
  - `alarms/AlarmsMore.vue`, `spacecraft/orbit/OrbitPagedFooter.vue`,
    `planning/RequirementsPager.vue`;
  - about 12 inline ones (grep "Load more" / "Show more").
- Convert the two screens that manage cursors by hand to `usePagedQuery`: `admin/AuditScreen.vue`
  and `dashboards/settings/ActivityTab.vue`.

## F5b: CSV export, debounce, menu, binding tables · M · deps: F2a, F2b, F2c · area: console
- CSV:
  - `audit/useAuditExport.ts` and `review/useReviewExport.ts` are near-identical: one export
    composable;
  - four cell escapers (`audit/export.ts`, `review/export.ts`, `dashboards/model/inspect-data.ts`,
    `investigate/telemetry/model.ts`) become one escaper.
- Debounce: one composable replacing the timer copied into
  `palette/use{Alarm,Source,Point}Search.ts`, `spacecraft/useSpacecraftDirectory.ts`,
  `commands/compose/usePreflight.ts`, `dashboards/editor/board-grid.ts`.
- Promote `dashboards/viewer/MoreMenu.vue`, an items-driven `ApMenuButton` wrapper, to `apogee-ui`
  if two or more features can use it, and convert those.
- `sources/MissionBindingsTable.vue` and `sources/SourceBindings.vue` duplicate one table: make it
  one component.

## F5c: Remaining debounce timers · S · deps: F5b, F6c · area: console
Added after F5b. Replace the hand-written debounce timers F5b left with `useDebounce` /
`createDebouncer` from `src/debounce.ts`: `catalog/useRolloutDryRun`,
`dashboards/directory/DirectoryToolbar`, `dashboards/editor/EditSection`, `shell/counts`. Grep for
any other `setTimeout`-based debounce, and convert only the true debounces. Keep timings.

## F6a: Endpoint placement ◆ · M · deps: F2a, F2b, F2c · area: console
- Rule 3 says one function per endpoint in `features/<area>/api.ts`. Today about 60 non-`api.ts`
  files call `request()` directly, many apparently moved there to get under the 400-line gate.
- Decide the shape for a feature whose endpoints outgrow one file. For example an `api/` folder
  with `api/index.ts` and one file per resource, if ARCHITECTURE.md and the structure tests allow
  it. Write it into `frontend/apps/console/ARCHITECTURE.md`.
- Add a structure check (ast-grep or the structure test) that `request(` is called only from the
  allowed files, with a shrink-only baseline of today's offenders.
- Pilot it on `now/*`, and on the duplicate `/organizations/:id/people` decoder
  (`alarms/episodes.ts:242` vs `people/api.ts:56`; keep the one in `people`).
- **Review gate:** the orchestrator approves the shape before F6b and F6c.

## F6b / F6c: Endpoint placement batches · M each · deps: F6a · area: console
- Move the remaining offenders into the F6a shape and drive the baseline to zero:
  - **F6b:** contacts, planning, scheduling, replan, resolutions.
  - **F6c:** everything else.
- Script the moves.

## F6d: Break the api-barrel import cycles · S · deps: F6c · area: console
Added after F6c (its merge report). `contacts/api/index.ts`, `scheduling/api/index.ts` and
`planning/api/index.ts` each pass through a sibling api file into a non-api module that imports the
feature barrel back. That is the same shape that broke decoding at load in `commands/groups`
("read is not a function"); F6c fixed that one by importing the specific api file.
- Find every cycle through an `api/` folder (madge, or a small script over the import graph).
  Break each by importing the specific module instead of the barrel, or by moving a shared
  reader into the api file that owns it. Don't add lazy imports.
- Add a check so a new cycle through an api entry fails `test:structure` or `lint:structure`, if
  the existing tooling can express it cheaply. Otherwise record how to run the cycle check.
- Also record in ARCHITECTURE.md's "Data" section: code inside an `api/` folder never imports
  its own feature's barrel.

## E1: Remove the root Cadence facade · L · deps: M1 · area: platform
- `apps/cadence/lib/cadence.ex` (549 lines, 27 functions) has no production callers apart from
  the `Cadence.processing_result()` type used by `Runtime`, and `path_runtime_snapshot` in dev
  scripts. Tests make about 147 calls into it.
- `architecture/plane_boundary.ex` registers it as an isolated `:compatibility` module.
- Do this:
  - move the type into the module that owns processing results;
  - point the dev scripts at the real functions;
  - retarget the test calls: to the owning context's API, or to a test-support helper when the
    test needs a composed setup;
  - delete the facade and its `plane_boundary` entry.
- Script the test retargeting. Keep the `Cadence` module only if something still needs the bare
  namespace (e.g. the application's moduledoc); if so, make it docs only.

## E2: Remove the Dashboards facade · S-M · deps: D1 · area: telemetry
- `apps/cadence/lib/cadence/dashboards.ex` (275 lines, 33 `defdelegate`s) says of itself
  "Compatibility facade… New callers should use…".
- Retarget its roughly 14 call sites to the focused services it names, then delete it.
- Run `mix cadence.architecture.check`. If a caller in another plane may only go through a
  facade, record that and keep the minimal surface.
- Added after D1 (see `cleanup/nodes/D1.md`): `DocumentMigration` now only checks the version, so
  the migration-snapshot path in `DocumentStore` is unreachable. That covers the
  `DocumentMigration.Result` handling, `snapshot_kind: :migration` and `migration_change_summary`.
  Delete it, and fold `DocumentMigration` into the document decoder if that leaves it trivial.

## E3: One ProcessNamespace · S · deps: S1 · area: platform
- `control/`, `runtime/` and `commanding/` each have a near-copy of `ProcessNamespace` (about
  190 lines); only the field lists differ.
- Make one implementation parameterised by the field list (a `use` macro or a shared module with
  a small per-plane module). Keep each plane's public names if the architecture check requires
  plane-local modules.

## B3b: Shared archive segment store ◆ · L · deps: B3a · area: platform, telemetry
- `ingress_archive/` (about 1.7k lines: filesystem, postgres, writer, retention) and
  `protocol/record_archive/` (about 3k) implement the same segment-archive pattern. They share
  23 function names with drifted bodies (`store_segment_object`, `load_segment_object`,
  `new_segment_id`, `build_stats`, `zero_metrics`, …).
- Both trees have a `filesystem/` and a `file_system/` subdirectory.
- Design one shared segment store (a behaviour plus the shared implementation), with the two
  archives as thin users. Pick one subdirectory name.
- **Review gate:** write the design into your report before the bulk move, commit it, and stop
  with Status PARTIAL ("design ready"). The orchestrator approves it, then resumes you or starts
  B3b2.
- Run every test under both archives' test folders.

## D6: Third dead-code pass (E1 leftovers) · S-M · deps: E1 · area: platform
Added after E1 (see `cleanup/nodes/E1.md` follow-ups).
- With the root facade gone, `IngressTestSupport`'s binding-set decode and dispatch path is used
  only by `process_telemetry_ingress_test.exs` and a few persistence tests. Check whether
  `ApplicationDispatch.Dispatcher` (and what only it uses) still has a production caller. If not,
  it's dead per DEC-ORCH-1: delete it, its tests, and the helper path.
- `Runtime.processing_result()` describes the old shape; real runtime results carry
  `semantic_result`. Make the type match what `Runtime` returns, and fix specs that use it.
- `profiler_test.exs` exercises the test helper's profiled composition, not production ingress.
  Point it at the production path or delete it, whichever keeps a real check.
- Rerun `cleanup/scripts/dead_modules_xref.exs` for anything new that E1, E2 and B3b left dead,
  and apply AGENT_GUIDE rule 2.

## T1: Test hygiene after D6 · S · deps: D6 · area: platform
Added after D6 (see `cleanup/nodes/D6.md`).
- Since `MissionReadModelFixtures` activates a binding set, the HTTP 422 `no_active_binding_set`
  path of the dev ingest routes has no controller test. Add one against a mission with no
  activation.
- Activating in tests whose mission has no mission row logs a `mission_events_org_mission_fk`
  constraint error from `DomainFactConsumer`, and the consumer restarts. Make the fixtures
  create the mission row, or make the activation path not emit for a missing mission, whichever
  is correct for production (read how production creates missions first). The tests must log no
  constraint errors.
- `ProcessDataCase` leaves the mission runtime running at test end. Stop it in `on_exit`, as
  `RuntimeCase` does.

## E4: Shared param helpers ■ · M · deps: T1, D6, E1, E2, E3, B2, B3b, M1 · area: platform
- `defp optional_string` appears about 27 times and `defp blank_to_nil` about 20, across contexts
  and controllers.
- Group the copies by actual behaviour; they may differ (trim or not, empty-list handling, …).
- Make one public helper module for each distinct behaviour, in the lowest layer the architecture
  check allows, and replace the copies with a script.
- Any copy whose behaviour differs from the shared one either keeps its own name or gets a
  documented variant. Never change behaviour silently.
- Added after D5: make `defp` the public functions that only their own module calls (list in
  `cleanup/nodes/D5.md`, "used only inside their own module"), after re-checking each.

## M2: Milestone 2 · deps: E4, F5a, F5c, F6b, F6d · orchestrator · DONE (local gate only, DEC-ORCH-7)
Full local gate, then CI dispatch on `cleanup/integration`. BF-n until green.

## X1: Remove the scaffolding · S · deps: M2 · area: platform
- Delete `cleanup/` except what the landing needs. Ask the orchestrator first: the node reports
  may move into the landing PR bodies.
- Check that no file outside `cleanup/` references it.
