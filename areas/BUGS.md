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

## BUG-X0-1: a settled or lost booking never reaches its plan in dev or prod (no `booking_outcome_listeners` outside the test config)
- Node / area: X0 (found while reading S2's registrations) / contacts, contact planning
- Symptom: `Cadence.Control.Contacts.BookingOutcomes` dispatches `booking_settled/1` and `booking_lost/1` to the modules in
  `config :cadence_control, :booking_outcome_listeners`. The only line that sets the key is
  `apps/cadence_control/config/test.exs:40` (`[Cadence.Control.ContactPlanning.BookingOutcomeListener]`). `apps/cadence/config/config.exs`,
  `dev.exs`, `prod.exs`, `runtime.exs` and Control's `layer.exs` do not set it (S2's report says the root config does; a grep over
  `apps/*/config` and `config/` finds one match). In a running node the listener list is `[]`, so the plan items of a confirmed or lost
  booking are not updated. `root_composition_test` reads the value only in the test environment, which is why it passes.
- Suspected cause: the registration was added to the test config and the root-config line of DEC-S2-1 was lost or never written.
- Files: `apps/cadence_control/lib/cadence/control/contacts/booking_outcomes.ex`, `apps/cadence/config/config.exs`,
  `apps/cadence_control/config/test.exs`, `apps/cadence/test/cadence/root/integration/root_composition_test.exs`
- Fix: node X1 (root block line plus a root test that evaluates the root config in a prod-like environment).
- Status: open
