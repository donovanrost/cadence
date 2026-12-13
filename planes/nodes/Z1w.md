# Z1w Console actions call planes
Status: DONE
## What changed
- New `CadenceWeb.Console.AttentionActions`; `AttentionController` and `MissionModelRevisionController` call it / the owning plane, then the Reads item builder.
- Reads sources (`PassResolution`, `ExpiredGroup`, `ArchiveQuarantine`, `JobOutcomeUnknown`, `IngressBackpressure`, `ContactStart` (+Unrealized), `ContactSettlement`, `ScidMismatch`, `MissionModelApprovals`) lost their action functions and the `resolve`/`retry` not-found stubs; they gained builders. Their actor/Policy/publish code is gone from Reads.
- `ReadsWrites.allowed_calls/0` is down to the four Platform audit and notification entries.
- Test support `Cadence.AttentionActions` stands in for the web module in seven domain tests.
## Findings fixed
Eight Reads action wrappers and `MissionModelApprovals.approve` no longer write; the ingress authorization left Reads.
## Gate / Targeted tests
See the final message (gate all, test.reads, test.control, test.data, cadence_web console tests 771 passed).
## Out-of-scope edits
None. ## Bugs logged
None. ## Decisions logged
DEC-Z1w-1.
## Follow-ups
- `Cadence.AttentionActions` (test support) duplicates the web dispatch for seven sources; moving those assertions into cadence_web would remove it.
- Z2b describes the rule.
