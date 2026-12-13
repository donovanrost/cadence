# RN Runtime -> Data
Status: DONE
## What changed
- `planes/scripts/RN/moves.txt` (two rules): `Cadence.Runtime.ProcessNamespace -> Cadence.Data.ProcessNamespace`, `Cadence.Runtime.* -> Cadence.Data.Runtime.*`. 186 modules, 169 files moved, 351 files rewritten, no alias collisions. Seven runtime tests left at unconventional paths were moved by hand into `test/cadence/data/runtime/`.
- Hand fixes (separate commit): `ContactStartFailure` matched failing children by name suffix (`Runtime.TransportRuntime`, `Runtime.Ingress*`); two tests that read files relative to `__DIR__` (`ingress_journal_time_tags_test`, `tcp_socket_provider_test`) gained one `..`; `BaselineTest` (tab-escaped names in a heredoc the tool cannot see) and `LayerTest` fixtures now use `Cadence.Commanding.*` as the fake legacy name.
- Shortstat: see `git diff --shortstat planes/integration...HEAD`.
## Wrong-way edges fixed
- None owned by RN; the checker reports 0 new edges after the move (the data-to-composition edges the DAG predicted were already gone with P1's re-homing). Baseline unchanged: 393 entries.
## Re-homed rows
- None. 0 modules whose namespace disagrees with MAP.
## Gate
- `planes/gate backend` GREEN (format, compile -W, credo, architecture 0 new, test files compile).
## Targeted tests
- `mix test.planes` (management, control, data, projections plane tests) passed; every changed test file in apps/cadence (135 unit files, batches), the 2 cadence_web and 4 cadence_simulator files passed after the fixes. `dev/otp_cluster/runtime_cluster_test.exs` (rewritten names only) is covered by the dev-scripts compile step, not run.
## Out-of-scope edits
- `Contacts.ContactStartFailure` (name strings), `LayerTest`, `BaselineTest` fixtures.
## Bugs logged
- None.
## Decisions logged
- DEC-RN-1 (feature naming), DEC-RN-2 (hand-fixed name strings).
## Follow-ups / notes for downstream nodes
- `Data.Runtime` is one large feature (partitions, ingress, transport, commanding records); D1/D2 may split it.
- Historical measurement docs (`docs/scale/*peak-50*.md`) still say `Cadence.Runtime.*` in mailbox keys: left as history.
- `test/cadence/data/runtime/monitoring_plan_cache_test.exs` has an unused `alias ...CachedPlan` warning (from L2b, not RN).
- Persisted process or struct names derived from module names change with this move; `dev/stack reset` as with earlier nodes.
