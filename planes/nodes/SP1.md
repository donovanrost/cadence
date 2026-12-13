# SP1 Listener authorization
Status: DONE
## What changed
- Data (`Data.ProviderAdapters`): `Contracts.{ListenerBinding, ListenerLeaf, ListenerAuthorization, UpdateListenerAuthorization, ListenerAuthorizationApplied, ListenerAuthorizationStatus}`; `InboundSocket.Authorization` is pure over a pushed, leased authorization (`start/6` takes the initial one, `install/2`, `status/2`, sticky revocation, `issued_at` ordering, lease from receipt); `update_listener_authorization/6,/7`, `listener_authorizations/1,/2` and `listener_binding/5` on the top module; optional `Adapter` callback; `TCPSocket` loses its refresh timer, PubSub subscriptions and event clauses and gains the update and status calls; `RealizedContactRuntimeSpec.listener_authorizations` (outside `content_sha256`), carried by `ContactCoordinator` and `PathCoordinator` into the adapter opts.
- Control: new sealed feature `Control.DeliveryListeners` (top: `authorizations_for_contact/1`, `resolve/2`, `child_spec/1`), pure `Eligibility.evaluate/4` and `reads_generations?/2`, per-mission `Reconciler` (tick 30 s, credential fact, `:configuration_changed`/`:providers_changed`), a child of `Control.MissionRuntime`; `Control.Contacts.runtime_spec` puts the authorizations in the spec (not for replay).
- Management: new top `Management.Comms` (`transport/3`, `check_binding/5`) and `Comms.Contracts.ListenerTransport`; `Management.ProviderDeliveryCredentials.generations/5` (the six-table statement, unchanged, one query) with `Contracts.CredentialGeneration` (`valid_until/1`, `live?/2`) and `Contracts.Facts` (published after issue, rotate and revoke); `Management.Comms.ProviderDeliveryListenerRead` deleted, its two callers (`TransportStore`, `ProfileStore.ListenAllowlist`) call `Management.Comms.check_binding/5`.
- Tests re-cut: `data/runtime/inbound_delivery_tls_test.exs` becomes `data/provider_adapters/inbound_delivery_tls_test.exs` (adapter from literals and an authorization, no management rows), `data/provider_adapters/inbound_socket/authorization_test.exs` (pure), `control/delivery_listeners/{eligibility,reconciler}_test.exs`, `integration/inbound_delivery_tls_test.exs` (management revoke -> fact -> reconciler -> socket close; mTLS activation closes plaintext; claims, SCID routing, `check_binding` matrix; contact spec carries the authorization), `data/runtime/realized_contact_runtime_spec_test.exs`. Fixture `Cadence.DataFixtures.ListenerAuthorizations`.
- `git diff --shortstat planes/integration...HEAD`: 37 files changed, 2929 insertions(+), 291 deletions(-) (about 650 of the insertions are the integration test, a rename of the old 691-line file).
## Wrong-way edges fixed
1 removed from the baseline: `Data.ProviderAdapters.InboundSocket.Authorization -> Management.Comms.ProviderDeliveryListenerRead` (D2). Data now receives the authorization from control; it names no management module.
## Re-homed rows
None re-homed. `ProviderDeliveryListenerRead` row deleted; 14 new rows in MAP.tsv (node SP1).
## Gate
`planes/gate backend`: GREEN at the final commit (18/18 steps: format, compile -W every project, credo --strict, workspace/extension/architecture checks with 0 new edges and 0 MAP disagreements, dev scripts, test files compile). The first run failed credo on one alias order in the integration test; fixed. Frontend untouched, `gate frontend` not run.
## Targeted tests
apps/cadence: all new and re-cut files plus provider-adapter, inbound socket, TCP socket, profile acceptor, contact start/runtime-spec, management comms and uplink-session tests (286 pass); apps/cadence_simulator `provider_delivery_tls_integration_test` (1 pass); apps/cadence_web `mission_providers_api_test` (13 pass).
## Out-of-scope edits
`Control.Contacts.runtime_spec/2` (C2 reads it next), `Control.MissionRuntime` (a child), `Data.Runtime.{ContactCoordinator, PathCoordinator}` (one opt each), `Contacts.ProfileStore.ListenAllowlist` and `Management.Comms.TransportStore` (call `Management.Comms.check_binding/5`).
## Bugs logged
None.
## Decisions logged
DEC-SP-1 .. DEC-SP-6 (DEC-SP-4 and DEC-SP-5 record the design's rulings; no code change in SP1).
## Follow-ups / notes for downstream nodes
- Security behaviour is the same or stricter: a revoked fingerprint is never re-granted (even by a late push), wrong-binding and mode-mismatch verdicts refuse as before, the lease is 60 s from receipt with a 30 s renewal. Differences: an adapter restart with a lapsed authorization waits up to one tick for control (it re-read the database at once before); a previous generation with no overlap end is refused (it crashed before).
- Control outage over 60 s drops live listener peers (DEC-ORCH-13.2), documented in `ListenerAuthorization`.
- `PathCoordinator` could re-supply a restarted adapter with the latest authorization it was pushed instead of the spec's.
- C2: `Control.Contacts` calls only the top `Control.DeliveryListeners`; `Data.ProviderAdapters` is not sealed (C2 seals it; its contacts callers still use `TCPSocket.Configuration`).
- Z1: the generations SQL reads provider, grant and account tables by string inside the credential owner (all management); a string-table check should list it. `Data.ProviderAdapters.listener_authorizations/2` names `TCPSocket` (the only listener adapter) because the registry key carries no adapter module.
- Tests: Facts reach the reconciler in the sandbox (the revoke test relies on it); the `:configuration_changed` read update is published by hand in the integration test because a sandboxed write never commits. The data test file is not in `plane_test_paths(:data)` (boot isolation); adding it needs a check that `RuntimeCase` can run without the management and control supervisors.
