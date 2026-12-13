# Plane split: bugs found

Format in AGENT_GUIDE.md.

## BUG-D2-1: tcp_socket_ingest_matrix_test failed once with the journal off (suspected flake)
- Node D2 / `apps/cadence/test/cadence/data/runtime/tcp_socket_ingest_matrix_test.exs`, run as `CADENCE_TEST_INGRESS_JOURNAL=off mix test --only ingest_journal_matrix <file>`.
- Symptom: the first run after the move reported `Result: 0/1 passed, Failed: 1 test` (output was cut to the tail, the failure text was not kept); three immediate reruns, and a rerun right after, passed 1/1. No code changed between the runs.
- Suspected cause: timing or port reuse on the first run after a compile; not reproduced.
- Status: open. Seen again on the Z1-S6 merge: one `mix test.control` failure (795/796) that passed on `--failed` rerun.

## BUG-ORCH-1: Two apps/cadence tests failed once in a full run, passed on rerun
- Node: integration (SP1 merge, 2026-12-13) | Area: unknown
- An accidental full apps/cadence run (4774 tests) had 2 failures; `mix test --failed` passed both. The names weren't captured. A protocol archive flush logged a "temporary database query failure" during the run. Suspected flakes; the final full-suite run will show them again if they are real.
- Status: open. Seen again on the Z1-S6 merge: one `mix test.control` failure (795/796) that passed on `--failed` rerun.

## BUG-T1-1: Confirmed (organization, mission) pairs survived the test that created them
- Node: T1 | Area: `Platform.Auth.MissionOrganizationCache` (ETS, named, owned by a supervisor that lives for the whole run)
- Symptom (latent, no failing test found): `Policy` confirms a pair after a database check and never forgets it; a sandboxed test rolls its rows back, so a later test that reuses a mission id under another organization would read as confirmed and skip the denial.
- Fix: `MissionOrganizationCache.reset/0`, called when `DataCase` and `ConnCase` start a sandbox owner.
- Status: fixed
