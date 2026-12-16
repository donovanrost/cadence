# S1c Activation participants: telemetry
Status: DONE

## What changed
- Moved (manifest `areas/scripts/S1c/moves.txt`): `Control.Configuration.LimitDefinitionKind` ->
  `Control.Monitoring.ConfigKinds.LimitDefinition`, `MonitoringPolicyKind` -> `Control.Monitoring.ConfigKinds.MonitoringPolicy`.
  DEC-S1-1 holds: `MonitoringGeneration`, `AuthoredVersions`, `at_head`, `AuthoredHead`, `AuthoredLayer` stay.
- `Control.Monitoring.ActivationParticipant`: `on_apply(:configurations_compiled)` runs
  `ApplicationInputs.resync_packet_inputs` (ctx: `mission`, `rows`, `inputs_by_catalog`), and
  `after_activation(:converged)` runs `Applications.decom_activation_applied`.
- `Generation.derive_configurations` calls `ActivationParticipants.on_apply(:configurations_compiled, ...)` at the same point
  (after compile, before the assignment rows are appended; same transaction); the delta is passed down to it.
- `Configuration.converge/2` and `ActivationExecution` call `ActivationParticipants.after_activation` with stage
  `:converged` (applied also carries `binding_set`, `applied` = `{:fleet, entries}` or metadata, `fetch_active`). The inline decom
  calls are gone; in `converge` the decom runs in the same slot as before (before nothing else at `:converged`, since no other
  participant reacts to that stage). `ActivationExecution` impacts are `[]`, origin `:activation`.
- `DerivedTelemetryKind` stays in `Management.Configuration.FleetParticipant`: it is `Management.Governance.DerivedTelemetryKind`, and
  a Control participant may not name a module inside another layer's feature (surface rule). Moving it needs a Management-side
  telemetry participant; order would still hold, but it is outside this node.
- New test `control/monitoring/activation_participant_test`; `participants_order_test` and `save_trail_test` only change module names.
- `git diff --shortstat areas/integration...HEAD`: see the final message.

## Area findings
Control.Configuration -> Data.Alarms / Data.Limits edges: 3 files (S1b report) -> 0 (the checker no longer lists any
`Control.Configuration (fleet) -> telemetry` edge). Totals now: 123 cross-area edges, 3 role edges, 1 cycle, 0 unmapped (the
integration base moved with S3b; S1b's 160/7/1/0 is not comparable).

## Behaviour
Same hold order (`participants_order_test` passes with names only changed), same transaction placement for the resync, same
decom call and failure mapping (`:degraded` in the change set, error in the execution). The `with` in `derive_configurations`
now matches `{:ok, _outputs}` from the registry; the other participants ignore the new stage (`on_apply` catch-all).

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: first run RED only on credo (one alias order, fixed after); everything else
exit 0 (architecture check 0 new). Credo on the touched file clean after the fix; compile --warnings-as-errors clean. I did not
re-run the full gate for the alias reorder.

## Targeted tests
cadence_control: 206 (decom, monitoring, limits, activation, save trail, order) + 546 (configuration, management, data,
model_promotion, activation_generations, integration, monitoring_apply) + 3 new, all passed.

## Out-of-scope edits
None.

## Bugs logged
None.

## Decisions logged
None.

## Follow-ups / notes
- `DerivedTelemetryKind` re-home: needs a Management-side telemetry participant (Governance is in the models/fleet area).
- `Control.Configuration.Generation` still depends on `ApplicationInputs` for `bases/2`.
