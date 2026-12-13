# Z1w Console actions call planes
Status: DONE
## What changed
- New `CadenceWeb.Console.AttentionActions`; `AttentionController` and `MissionModelRevisionController` call it / the owning plane, then the Reads item builder.
- Reads sources (`PassResolution`, `ExpiredGroup`, `ArchiveQuarantine`, `JobOutcomeUnknown`, `IngressBackpressure`, `ContactStart` (+Unrealized), `ContactSettlement`, `ScidMismatch`, `MissionModelApprovals`) lost their action functions and the `resolve`/`retry` not-found stubs; they gained builders. Their actor/Policy/publish code is gone from Reads.
- `ReadsWrites.allowed_calls/0` is down to the four Platform audit and notification entries.
- Domain tests call the plane action and the Reads builder through private helpers; no test stand-in. New `ingress_backpressure_api_test.exs` in cadence_web; removed from domain tests (asserted in cadence_web instead): `reason_required` and `confirmation_required` (controller rejects blank text and a missing confirmation, API tests cover both) and the contact_settlement resolve not-found (attention API test).
## Findings fixed
Eight Reads action wrappers and `MissionModelApprovals.approve` no longer write; the ingress authorization left Reads.
## Gate / Targeted tests
cadence_web console tests 773 passed; test.reads, test.data pass; test.control flakes logged in BUG-ORCH-1; backend gate green. The frontend gate can't run in this worktree (no node_modules) and nothing in frontend changed.
## Out-of-scope edits
None. ## Bugs logged
None. ## Decisions logged
DEC-Z1w-1.
## Follow-ups
- Z2b describes the rule.
