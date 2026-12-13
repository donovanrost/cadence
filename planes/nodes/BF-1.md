# BF-1 Listener restart re-authorization
Status: DONE
## What changed
- New data-owned observation `Data.ProviderAdapters.Contracts.ListenerStarted` (`mission_id`, `status :: ListenerAuthorizationStatus`) with per-mission `subscribe/publish` on the platform event bus.
- `TCPSocket` (managed listeners, own and shared) publishes it from `handle_continue` after `init`, on first start and every supervisor restart.
- `Control.DeliveryListeners.Reconciler` subscribes for its mission, coalesces announcements into one observation, resolves once per binding and pushes only to the announced adapters (causation `"started"`).
- No change to the lease rule, sticky revocation, fail-closed verdicts or supervision. No stale authorization is re-pushed: the push is freshly resolved.
- `git diff --shortstat planes/integration...HEAD`: see final message.
## Wrong-way edges fixed
0 (none tagged BF-1). Data still depends on neither control nor management.
## Re-homed rows
None.
## Gate
`planes/gate backend`: GREEN (architecture check 0 new).
## Targeted tests
- Data: `provider_adapters/inbound_delivery_tls_test.exs` (adds: announces on start and on kill/restart; lapsed spec announces `held: nil`).
- Control: `reconciler_test.exs` (adds: pushes only the started adapter at once; other mission ignored).
- Integration: `integration/inbound_delivery_tls_test.exs` (adds: lapsed-spec listener accepted via announcement with a 1 h tick, accepted again after kill, revoked fingerprint refused after a further kill). Verified it fails (10/11) with the announcement disabled.
- Passing: control/delivery_listeners, data/provider_adapters, realized_contact_runtime_spec, profile_acceptor and tcp_socket runtime tests (98 total), simulator delivery-TLS tests (2).
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
DEC-BF1-1.
## Follow-ups / notes for downstream nodes
- A reconciler that is not yet running when an adapter starts misses the announcement; the 30 s tick (and its own startup reconcile via `MissionRuntime`) covers it, as before.
- Coalescing is not asserted by a test (sync event-bus delivery makes the interleaving racy).
