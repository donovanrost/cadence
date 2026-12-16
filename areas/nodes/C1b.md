# C1b Pass contributions: Reads and web
Status: DONE
## What changed
- `Cadence.Contribution.PassContribution` (`packages/cadence_contributions`): `decorate/3` (`:list | :detail`, batch, keyed by pass `id`) and optional `attention_fields/1`.
- `Reads.PassContributions` (registry, `config :cadence_reads, :pass_contributions`; area map `contacts`, `read`).
- `Reads.PassUplink.Contribution` (list: `uplink_readiness`; detail: `queued_command_groups`, `queued_commands`; attention: `uplink`) and `Reads.PassUplink.QueuedCommands` (the queued block moved out of `PassContactFields`); `Reads.PassBooking` implements the behaviour (`names/3` at `:detail`).
- `PassContactFields.detail/3` (no `now`) keeps contact fields only; `AttentionObject.object/2` merges `attention_fields`; `PassController` calls the registry (`:list` in `decorate`, `:detail` in `show`).
- `Reads.Contacts.UplinkPasses`/`GroupPasses` -> `Reads.UplinkPasses`/`GroupPasses` (manifest `areas/scripts/C1b/moves.txt`, own commit; area map `commanding`); `HandStartedPasses` has a private `spacecraft_by_endpoint`.
- Registered in root config block and `apps/cadence_reads/config/test.exs`; pinned in `root_config_environments_test` and `root_composition_test`.
- Shortstat: see `git diff --shortstat areas/integration...HEAD`.
## Area findings
Before: 8 cross-area edges, 1 role edge, 1 cycle, 0 unmapped. After: 4 / 1 / 1 / 0. The four C1 Reads edges are gone; the 4 left are the AttentionIssue edges (E2). The cycle shrank to contacts, fleet, ground_network.
## Behaviour
Same keys on the wire. Pinned by existing web tests (uplink readiness, queued_commands, queued_command_groups, attention `uplink` block, hand-started `plan: nil`); added `PassBooking.decorate/3` test (plan day, requirement name, `:list` empty) and registry tests (empty, merge order, attention fields). `PassContactFields.detail` lost its unused `now`.
## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN. `gate all` not run (no console shape change).
## Targeted tests
reads: pass*, attention*, spacecraft_*, contacts/, uplink_readiness, requirement_labels, pass_contributions: 149 passed; web pass/contact/booking/uplink/attention/action_queue API tests: 175 passed; root config and composition: 13 passed.
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
DEC-C1b-1.
## Follow-ups / notes for downstream nodes
No test pins `plan`/`requirement` on a real planned pass detail through the web API; only the reads-level `decorate` test does.
