# Decisions made during the cleanup

## DEC-ORCH-1: A lib module used only by tests is dead
- Context: D2 kept five modules (Projections.ActivationStatus, Projections.DataSourceBindings, Replay.Diff, Reads.Replay, Reads.DerivedTelemetry, plus DispatchDecisionRow) because tests other than their own used them; AGENT_GUIDE rule 2 said that made them live.
- Choice: production use decides. Test-only users are rewritten against the live API, a true test helper moves to test/support, and assertions on the dead thing alone are deleted. AGENT_GUIDE rule 2 updated.
- Consequence: new node D2b finishes D2's kept list and drops the two application_dispatch_* tables.

## DEC-D1-1: Schema-less dashboard document maps read as the current schema; version 0 is rejected
- Context: the v0_to_v1 / legacy-widgets migration was the only user of source version 0. Nothing writes v0 (Document always carries schema_version 1), but raw maps without the key could still be decoded.
- Choice: a missing `schema_version` is treated as the current version (no migration); an explicit version below or above current returns `{:error, {:unsupported_dashboard_document_schema_version, v}}`.
- Consequence: `DocumentMigration` now has no migration steps, so the migration-snapshot branch in `DocumentStore` (snapshot_kind :migration) is unreachable; see D1 follow-ups.

## DEC-K1-1: Keep the Simulator Provider Contract v1 spec; move it to docs/architecture
- Context: `docs/superpowers/` was deleted wholesale, but `specs/2026-07-13-simulator-provider-contract-v1.md` (status: implemented through Stage 5) is the only description of the simulator's external HTTP contract (`/admin/v1`, `/provider/v1`), linked from `docs/ground-network-simulator.md`.
- Choice: moved to `docs/architecture/simulator-provider-contract-v1.md` with the dead parent/plan links removed; README links it. The July contact-scheduling design spec was not kept (README link dropped; `docs/ground-network-simulator.md` and ADR-012 own the topic).
- Consequence for K2: the contract doc may still carry stale stage wording worth a freshness pass.
## DEC-C1-1: Keep Comparison.legacy_baseline/3
- Context: the brief said delete it if it only serves the legacy_activation kind. It does not: it is the default baseline (the active revision) when `Comparison.run/6` gets no `baseline_revision_id:` option. Production passes the option (`reads/mission_model_approvals.ex`), but about 10 tests and `test/support/mission_model_fixtures.ex` rely on the default.
- Choice: kept it. It is not tied to the revision kind. Removing the default means changing those tests; that is a separate cleanup (test-only default).

## DEC-C2-1: Remove the unreachable 409 automation_grant_legacy error and `issued_before_two_person_approval` JSON key entirely
- Context: with `legacy_issue` gone nothing can return `automation_grant_legacy`.
- Choice: removed it from `Problem`, the grant controller's error list, the console's error vocabulary and refusal wording, and the grants API doc. `docs/apogee/ux/decisions.md` (historical log) still describes it and is left as is.

## DEC-D2b-1: Replay.Diff becomes test support `Cadence.ReplayDiff`; its query moves with it
- Context: `Replay.Diff` was used only by `replay_test.exs`, and `Store.telemetry_comparison_samples/1` (`@doc false`) only by the diff.
- Choice: moved the diff to `apps/cadence/test/support/replay_diff.ex` and moved the comparison query into it as a private function, so no lib function is test-only.
- Consequence: none for other nodes.
## DEC-C1b-1: Comparison.run requires baseline_revision_id; tests pass the active revision
- Context: DEC-C1-1 kept `legacy_baseline/3` as the default baseline. Production always passes the option.
- Choice: `Comparison.run/6` takes `opts` without a default and reads `baseline_revision_id:` with `Keyword.fetch!`; `legacy_baseline/3` and `baseline_revision/4` (including the "first other approved revision" fallback) are deleted. Tests and fixtures pass `MissionModelFixtures.active_baseline/3` (the active revision, nil when none or when it is the candidate). All 116 targeted tests passed, so none relied on the approved-revision fallback.
- Consequence: none downstream.

## DEC-B2-1: group-level endpoints replace the per-request brief and encoding reads
- Context: the console fetched `GET /command-requests/:id/brief` once per member (up to 40 targets x positions) and `.../encoding` once per stack position.
- Choice: `GET /command-groups/:id/briefs` (paged by target: `limit` default 40, max 100, `cursor`, `positions`) and `GET /command-groups/:id/encodings` (one entry per stack position, from the first target's requests). The per-request endpoints, route entries and controller actions are removed: nothing else used them (console, docs, tests, e2e grepped).
- Consequence: `CommandBrief.brief/3` and `CommandEncodingPreview.preview/3` are gone; `CommandBrief.describe/3` stays. Docs (`commanding.md`, `docs/authz/*`) updated.

## DEC-B2-2: the new fetchers stay beside their readers, not in `groups/api.ts`
- Context: the brief asks for one function per endpoint in the commands `api.ts`; `groups/api.ts` is exactly 400 lines (the file cap) and the readers for these two endpoints already live in `request/brief.ts` and `groups/encoding.ts`, as `groups/series.ts` holds `fetchVerifierSeries`.
- Choice: `fetchGroupBriefs` in `request/brief.ts`, `fetchGroupEncodings` in `groups/encoding.ts`.

## DEC-B2-3: the aggregate does what the per-member read did, with the same rules, and reads bases once per revision and command
- Context: the per-member brief resolved the command basis per request. `RequestValidation.resolve_keyed/3` (used by the group show read) reads it once per distinct (revision, command).
- Choice: use `resolve_keyed`; current values come from one `CurrentValueStore.latest_values_for_mission(point_ids:, spacecraft_ids:)` read reduced to the newest sample per spacecraft and point (`LatestProjectionOrder`, the store's own order); prior requests from one window query (`RequestStore.newest_by_pair/5`); `reached_target` from one release-attempt read, one realized-contact read and one endpoint-owner read (`ReleaseTargetGuard.contact_owned/3` is the same rule as `contact/4`, which now delegates to it).
