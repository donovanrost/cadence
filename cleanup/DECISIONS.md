# Decisions made during the cleanup

## DEC-ORCH-1: A lib module used only by tests is dead
- Context: D2 kept five modules (Projections.ActivationStatus, Projections.DataSourceBindings, Replay.Diff, Reads.Replay, Reads.DerivedTelemetry, plus DispatchDecisionRow) because tests other than their own used them; AGENT_GUIDE rule 2 said that made them live.
- Choice: production use decides. Test-only users are rewritten against the live API, a true test helper moves to test/support, and assertions on the dead thing alone are deleted. AGENT_GUIDE rule 2 updated.
- Consequence: new node D2b finishes D2's kept list and drops the two application_dispatch_* tables.
