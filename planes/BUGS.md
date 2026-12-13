# Plane split: bugs found

Format in AGENT_GUIDE.md.

## BUG-D2-1: tcp_socket_ingest_matrix_test failed once with the journal off (suspected flake)
- Node D2 / `apps/cadence/test/cadence/data/runtime/tcp_socket_ingest_matrix_test.exs`, run as `CADENCE_TEST_INGRESS_JOURNAL=off mix test --only ingest_journal_matrix <file>`.
- Symptom: the first run after the move reported `Result: 0/1 passed, Failed: 1 test` (output was cut to the tail, the failure text was not kept); three immediate reruns, and a rerun right after, passed 1/1. No code changed between the runs.
- Suspected cause: timing or port reuse on the first run after a compile; not reproduced.
- Status: open. Seen again on the Z1-S6 merge: one `mix test.control` failure (795/796) that passed on `--failed` rerun.
- Z1w (2026-12-13), each passed when run alone or on the next run: `Cadence.Control.MissionModels.RevisionHistoryTest` "both reads use one bounded statement under a generic plan at 100 and 1,000 craft" ("revisions_at touched 1554 shared buffers for 100 craft (ceiling 800)"); `Cadence.Control.Contacts.ListenerRefusalsTest` "a pass that ends with its window open reads ended, and keeps its counts"; `Cadence.Data.ProviderAdapters.InboundDeliveryTLSTest` "an adapter that is not running answers the push with an error" (one failure, 48/49). The last `mix test.control` run was clean (839 passed).

## BUG-ORCH-1: Two apps/cadence tests failed once in a full run, passed on rerun
- Node: integration (SP1 merge, 2026-12-13) | Area: unknown
- An accidental full apps/cadence run (4774 tests) had 2 failures; `mix test --failed` passed both. The names weren't captured. A protocol archive flush logged a "temporary database query failure" during the run. Suspected flakes; the final full-suite run will show them again if they are real.
- Status: open. Seen again on the Z1-S6 merge: one `mix test.control` failure (795/796) that passed on `--failed` rerun.
- Z1w (2026-12-13), each passed when run alone or on the next run: `Cadence.Control.MissionModels.RevisionHistoryTest` "both reads use one bounded statement under a generic plan at 100 and 1,000 craft" ("revisions_at touched 1554 shared buffers for 100 craft (ceiling 800)"); `Cadence.Control.Contacts.ListenerRefusalsTest` "a pass that ends with its window open reads ended, and keeps its counts"; `Cadence.Data.ProviderAdapters.InboundDeliveryTLSTest` "an adapter that is not running answers the push with an error" (one failure, 48/49). The last `mix test.control` run was clean (839 passed).
- TS (2026-12-13), each passed alone and on rerun: `RevisionHistoryTest` "both reads use one bounded statement..." again ("revisions_at touched 1530 shared buffers for 100 craft (ceiling 800)", in `mix test.control` 1109/1110); `Cadence.Data.Runtime.MonitoringPlanCacheTest` "a plan is decoded once and a second partition shares it..." (`assert_receive {:held, ...}` after 100 ms, in `mix test.data` 772/773).
- BF-2 (2026-12-13), `RevisionHistoryTest` "both reads use one bounded statement..." root-caused: measurement noise, not a regression. The SQL (`Receipts.revisions_at/3`, `FleetSnapshot.revision_assignments_query/3`) is identical to base e2f5de614. Reproduced in the 3rd consecutive `mix test.control` run (1761 buffers). The failing plan (EXPLAIN dumped) had Seq Scans on `activation_fleet_members` and `activation_fleet_entries` (the latter 17 pages x 100 loops): the planner estimated 1 row for the members scan because those tables are empty or freshly autovacuumed (no statistics), so a sequential inner scan looked cheapest, and then read the dead pages other tests' rolled-back rows left. Isolated and passing runs get the keyed Index Scan (310-415 buffers at 100 craft, 3-4 per craft, a depth that creeps with index bloat). Fix: the test runs `ANALYZE` on the four tables after building its fixture (stats are visible in the transaction), so the plan is estimated from the 100/1,000 rows; the ceiling is unchanged. After the fix the members estimate is 100 rows and the entries probe is an Index Scan. Status: fixed for this test; the other two tests listed above are still open.

## BUG-T1-1: Confirmed (organization, mission) pairs survived the test that created them
- Node: T1 | Area: `Platform.Auth.MissionOrganizationCache` (ETS, named, owned by a supervisor that lives for the whole run)
- Symptom (latent, no failing test found): `Policy` confirms a pair after a database check and never forgets it; a sandboxed test rolls its rows back, so a later test that reuses a mission id under another organization would read as confirmed and skip the denial.
- Fix: `MissionOrganizationCache.reset/0`, called when `DataCase` and `ConnCase` start a sandbox owner.
- Status: fixed
