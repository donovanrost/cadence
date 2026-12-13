# Plane split: bugs found

Format in AGENT_GUIDE.md.

## BUG-D2-1: tcp_socket_ingest_matrix_test failed once with the journal off (suspected flake)
- Node D2 / `apps/cadence/test/cadence/data/runtime/tcp_socket_ingest_matrix_test.exs`, run as `CADENCE_TEST_INGRESS_JOURNAL=off mix test --only ingest_journal_matrix <file>`.
- Symptom: the first run after the move reported `Result: 0/1 passed, Failed: 1 test` (output was cut to the tail, the failure text was not kept); three immediate reruns, and a rerun right after, passed 1/1. No code changed between the runs.
- Suspected cause: timing or port reuse on the first run after a compile; not reproduced.
- Status: open
