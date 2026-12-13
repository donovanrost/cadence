# BF-2: RevisionHistoryTest buffer ceiling

Status: DONE. Verdict: flaky measurement, not a regression.

## Evidence
- The statement is unchanged from base e2f5de614: `revision_at/4` / `revisions_at/3` (now `Control.ActivationGenerations.Receipts`) and `FleetSnapshot.revision_assignments_query/3` differ only by module names. No migrations changed any index; the test body differs only by aliases.
- Isolated runs print 310-415 buffers at 100 craft (keyed Index Scan on `activation_fleet_entries_pkey`, 3-4 buffers per craft) and about 4,050 at 1,000 craft (ceiling 8,000).
- The failure reproduced in the 3rd consecutive `mix test.control` run (1761 buffers; ceiling 800). The dumped plan shows Seq Scan on `activation_fleet_members` (estimated 1 row) and Seq Scan on `activation_fleet_entries` inside the lateral probe, 17 pages x 100 loops. The tables are empty or just autovacuumed (no statistics), and dead pages from other async tests' rolled-back rows remain, so the plan depends on suite history.

## Fix
`ANALYZE` of the four tables the read touches, after the fixture is built and inside the test's transaction. The planner then estimates 100 members and probes entries by key (322 buffers, same as isolated). The ceiling and the init-plan assertion are unchanged.

## Verification
20/20 isolated runs pass; 3 consecutive `mix test.control` runs pass (1110 passed each); `planes/gate backend` green.

## Follow-ups
The other flakes in BUG-ORCH-1 (ListenerRefusalsTest, InboundDeliveryTLSTest, MonitoringPlanCacheTest) are unrelated.
