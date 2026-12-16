# Area split bugs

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
