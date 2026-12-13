# SP design: data runs from exact specs

Status: DESIGN (awaiting orchestrator approval). Written against `planes/integration` at 06f927582
(D1, D2, M1, M2, B1 merged; C4 in flight in parallel).

ADR-025 section 6: "Data does not read management configuration. Control builds a runtime spec that
carries what data needs, with an exact basis." This design settles the one baselined edge
(`Data.ProviderAdapters.InboundSocket.Authorization -> Management.Comms.ProviderDeliveryListenerRead`)
and the hidden ones the checker cannot see.

## 1. Survey: how data gets its configuration today

The checker enforces data -> platform/libraries, so there is no direct edge left except the one in the
baseline. I looked for the indirect forms: modules named in `Application.get_env`, function options,
behaviours injected through `RootComposition`, raw SQL against other layers' tables, and `apply/3`.

| # | Consumer (data) | Where the configuration comes from | Exact? | Verdict |
|---|---|---|---|---|
| 1 | `Data.Runtime` mission partitions (`MissionRuntimeSpec`, `BindingSetIndex`, `SourceRuntimeBases`, `PartitionOwner`) | `Control.MissionRuntimeReconciler` builds `MissionRuntimeSpec` from the active generation and calls `Data.Runtime.Missions.apply/1`. The spec carries binding set id, version and content hash, mission-model revision and hash, runtime plans, `runtime_basis_sha256`; `reconciliation_guard/1` detects changed registered code. Partitions decode `activation.runtime_plans` from the spec. | Yes: immutable, identity `{activation_id, generation, runtime_basis_sha256}` | Reference implementation. No change. |
| 2 | Realized contacts (`RealizedContactRuntimeSpec`, `ContactPathSpec`, `ProviderBindingSpec`, `TransportBindingSpec`, `PathCoordinator`) | `Control.Contacts.runtime_spec/2` copies the persisted `RealizedContact` paths (a snapshot taken at realization) and resolves spacecraft id, SCID and ground-station id at start. The spec has `content_sha256`, `runtime_spec_id`, `generation`. `PathCoordinator` passes `provider_binding.configuration` and `.metadata` to the adapter. | Yes for the static part. The delivery-credential state the adapter needs is not in it. | Static part is exact. The credential state is finding A. |
| 3 | Provider adapters: `TCPSocket` and `InboundSocket.Authorization` | Static: host, port, mode, `delivery_credential_ref`, `mission_provider_id`, `materialized_from_transport_id` arrive in the spec. Dynamic: `Authorization` runs two SQL reads (`ProviderDeliveryListenerRead.transport/3`, `generations/5`) at start, on every `:provider_delivery_credentials_changed`, `:configuration_changed` and `:providers_changed` PubSub event, and every 30 s; the snapshot is fail-closed after 60 s. | No: live reads of `comms_transports`, `mission_providers`, `provider_account_grants`, `provider_accounts`, `provider_delivery_credentials`, `provider_delivery_certificate_generations`. | **Finding A** (the baselined edge). |
| 4 | `Data.Runtime.PartitionOwner.ScidRoutesCache` | `config :cadence, :scid_routes, module: Cadence.Control.ScidRoutes` (apps/cadence/config/config.exs:165). The partition owner calls `module.build(org, mission, endpoint)` at init and then on a clock (60 s for a relay, 5 min idle, 5 s after a refused batch). `Control.ScidRoutes.build/3` reads `SourceEndpoints` and `SpacecraftStore` (management). Invisible to the checker: it is an atom in app env, so data holds a runtime call into control that reads management. | No: a live pull, by design, because a craft's SCID is edited through the spacecraft API with no activation (the moduledoc says so). | **Finding B**. |
| 5 | `Data.Runtime.SessionReadiness` and `RootComposition.uplink_session_policy` (`config :cadence, :uplink_session_policy, Cadence.Control.UplinkSessionQualification`) | Data owns the behaviour `Data.Runtime.SessionQualification` (`verify_fencing/2`, `verify_protocol_recovery/3`, `verify_recovery_exchange/4`); control implements it and composition injects it. The implementation reads the provider booking and provider credential (control state), not management configuration. | n/a: an authority callout, not configuration. Data asks the owner to verify provider evidence. | **Keep**, documented as the sanctioned inversion (section 6). |
| 6 | `Data.Replay` | `Control.Replay` resolves the binding set and recorded hash into `Data.Replay.Contracts.ReplaySpec` (DEC-D2-4). | Yes | Done in D2. No change. |
| 7 | `ExtensionCatalog.registered_algorithms/0` in `MissionRuntimeSpec`, `PartitionOwner`, `MonitoringPlanCache`, `AlarmRules` | Compiled and registered code, not tenant configuration. Its effect on the plan is hashed into `runtime_basis_sha256` and checked by `reconciliation_guard/1`. | Yes (versioned by code) | No change. |
| 8 | `Application.get_env(:cadence, ...)` for `:ingress_archive`, `:ingress_journal`, `:protocol_record_archive`, `:telemetry_*`, `:relay_handoff`, `:source_watermark_*`, `:ingress_persistence_projector`, `:ingress_archive_consumer` (about 18 sites) and `:provider_delivery_listener` (the server TLS identity, via `Platform.Secrets`) | Deployment settings and platform secrets. They name no module of another layer and carry no tenant data. | Static per deployment | No change. Hygiene follow-up: ADR-015 section 14.6 says component tests do not depend on global app env; several tests `put_env` these keys. Not SP. |
| 9 | Raw SQL and string-table Ecto in data | `Data.Semantics.Observations` uses `"semantic_live_policies"`, which data writes itself. No data query names a management or control table. | n/a | No change. |
| 10 | Data processes that `GenServer.call` a control or management process | None found. `MissionCoordinator`, `MissionAdmission`, `PartitionOwner` only talk to data processes. | n/a | No change. |

So two fixes (A, B), one documented inversion (5), and a clean bill for the rest. Everything else in
data already runs from an exact spec or from deployment settings.

## 2. Pattern

Both findings are the same situation: **configuration that legitimately changes during a run and
must be reflected in the running process within seconds, with no new generation.** A run-start spec
cannot carry it (the spec is exact and hashed), and data may not pull it. The pattern, as the ADR
describes it:

1. **Desired state is durable in its owner.** Management rows (credential generations, transport and
   provider versions, spacecraft and source-endpoint rows) are the authority. No new table (rule 8,
   no migrations): nothing new needs to survive a restart, because desired state can always be
   re-derived from those rows.
2. **Control derives an exact, identified value from it** (a `Data.*.Contracts` type, owned by data
   as the receiver), and pushes it with a typed request. The push is idempotent and ordered: newest
   `issued_at` wins, an equal `content_sha256` only renews the lease.
3. **Data applies it and reports what it holds** (an observation: `*Applied`, plus a read of the
   currently held identity). Control reconciles by comparing desired with applied. A lost push is
   repaired by the next reconcile tick (ADR "Handoffs Are Durable": a message is never the only
   record).
4. **Fail closed where it is a security decision.** The pushed value carries a lease. When the lease
   lapses without a renewal data refuses (this is today's behaviour: the snapshot ages out after
   60 s). Where it is a routing aid (SCID routes) a stale value is only stale, as today ("a doubt
   refuses no frame").
5. **Management publishes a typed fact** after commit for the changes that must be fast. The fact is a
   trigger only; reconcile does not depend on it.

## 3. Finding A: the listener credential index

### 3.1 Data types (owned by data, receiver of the command)

All under `Cadence.Data.ProviderAdapters.Contracts`. A feature's `Contracts.*` is its public surface
(ADR-025 section 4); `Data.ProviderAdapters` already has a top module.

```elixir
defmodule Cadence.Data.ProviderAdapters.Contracts.ListenerLeaf do
  # One client certificate generation, already reduced to what a handshake needs.
  @enforce_keys [:fingerprint, :generation, :state]
  defstruct [:fingerprint,      # lower-case hex SHA-256 of the DER, the key of the index
             :generation,       # pos_integer, recorded in the ingress metadata (unchanged)
             :state,            # :live | :revoked
             :valid_until]      # DateTime.t() | nil. Control computes it: `expires_at` for a
                                # current generation, min(`expires_at`, `overlap_ends_at`) for a
                                # previous one; nil for :revoked. Data compares it with now, so
                                # data knows nothing about overlap rules.
end

defmodule Cadence.Data.ProviderAdapters.Contracts.ListenerAuthorization do
  # The exact authorization basis of one delivery binding. Immutable, identified, leased.
  @enforce_keys [:organization_id, :mission_id, :delivery_binding_id, :credential_ref,
                 :issued_at, :lease_ms, :verdict, :leaves, :content_sha256]
  defstruct [:organization_id, :mission_id,
             :delivery_binding_id,   # the transport id: `materialized_from_transport_id`
             :credential_ref,        # == the adapter's `delivery_credential_ref`
             :issued_at,             # DateTime.t(), microseconds, set by control: the order key
             :lease_ms,              # pos_integer. Data fails closed this long after receipt
             :verdict,               # :eligible | {:ineligible, :wrong_binding | :mode_mismatch}
             :leaves,                # %{fingerprint => ListenerLeaf.t()}; empty unless :eligible
             :content_sha256]        # of verdict + leaves + binding keys (not issued_at/lease_ms)

  @spec new(map()) :: {:ok, t()} | {:error, {:invalid_listener_authorization, atom()}}
  # computes content_sha256 with Platform.ContentHash.term_sha256/1, as RealizedContactRuntimeSpec does
end

defmodule Cadence.Data.ProviderAdapters.Contracts.UpdateListenerAuthorization do
  # ADR-015 section 7: identity, correlation, scope, target, artifact identity.
  @enforce_keys [:request_id, :organization_id, :mission_id, :realized_contact_id,
                 :path_id, :provider_binding_id, :authorization]
  defstruct [:request_id,            # idempotency key: "#{binding}:#{content_sha256}:#{issued_at}"
             :causation_id,          # the fact id that triggered it, nil for a tick
             :organization_id, :mission_id,
             :realized_contact_id, :path_id, :provider_binding_id,  # the adapter, as ProviderAdapters.snapshot/5 addresses it
             :authorization]         # ListenerAuthorization.t()
end

defmodule Cadence.Data.ProviderAdapters.Contracts.ListenerAuthorizationApplied do
  # The observation data returns (and ListenerAuthorizationStatus reports at any time).
  @enforce_keys [:request_id, :content_sha256, :issued_at, :applied_at, :effect]
  defstruct [:request_id, :content_sha256, :issued_at, :applied_at,
             :effect,               # :installed | :renewed | :ignored_older | :rejected_mismatch
             :listener]             # :open | :closed_replaced (a mode_mismatch verdict closed it)
end

defmodule Cadence.Data.ProviderAdapters.Contracts.ListenerAuthorizationStatus do
  # What one running listener adapter holds (the "applied" half of the reconcile).
  @enforce_keys [:realized_contact_id, :path_id, :provider_binding_id, :binding]
  defstruct [:realized_contact_id, :path_id, :provider_binding_id,
             :binding,             # %{provider_id, delivery_binding_id, credential_ref, host, port, mode}
             :held]                # nil | %{content_sha256, issued_at, lease_remaining_ms}
end
```

`binding` is the adapter's own, spec-carried identity (it is what `Authorization` already stores:
`provider_id`, `binding_id`, `ref`, `host`, `port`, `mode`). It is exact. Control needs it to ask
management the right question and data echoes it back instead of control re-deriving it.

### 3.2 Data behaviour

- `Authorization` becomes pure over the pushed value. It keeps its ETS table and the single
  `{:snapshot, received_monotonic_ms, result}` row, where `result` is exactly what `load/1` produced
  (`{:ok, %{fingerprint => leaf}} | {:error, :wrong_binding | :mode_mismatch}`) so `authorize/2`,
  `stream_allowed?/2`, `listener_ready/1` and `snapshot/1` keep their shape and the acceptor, which
  reads the protected table from another process, needs no change.
- Removed from it: `ProviderDeliveryListenerRead` alias, `ScopedReadUpdates.subscribe`, `@events`,
  `refresh/1`, `load/1`, `load_transport/2`, `invalidation?/2`, `schedule_refresh/0`, the periodic
  `:refresh_delivery_authorization` timer and the `{event, org, mission}` `handle_info` clause in
  `TCPSocket`. Added: `install(policy, %ListenerAuthorization{})`, `status(policy)`.
- `install/2` rules (one `:ets.insert` of the new snapshot row; the old row is replaced atomically):
  1. wrong `delivery_binding_id` or `credential_ref`: `:rejected_mismatch`, snapshot untouched;
  2. `issued_at` older than the held one: `:ignored_older`;
  3. same `content_sha256`: `:renewed` (lease restarts from receipt, `System.monotonic_time`);
  4. **revocation is sticky**: a fingerprint that was `:revoked` in any accepted authorization stays
     refused for the life of the adapter (`{:revoked, fingerprint}` rows). A late or reordered older
     push can therefore never re-grant a revoked leaf (revocation is irreversible in management:
     `revoke_generations` never un-revokes; reissue creates a new fingerprint);
  5. otherwise `:installed`.
- After `install/2`, `TCPSocket` runs the existing `refresh_delivery_authorization/1` body
  (`listener_ready` -> `:mode_mismatch` closes the replaced listener, otherwise `recheck_peer`
  disconnects a connected peer whose leaf is no longer live). That logic is unchanged.
- `check_generation/1` becomes `leaf.state == :live and now < leaf.valid_until`.
  `ProviderDeliveryListenerRead.live_generation?/2` stays in management for its own
  `check_binding/5`; control computes `valid_until` with the same rule. Two small predicates, one in
  each layer, instead of a shared module (the logic is 6 lines; a library for it is not worth it).
- The initial authorization comes with the start input (3.3). If it is missing, `Authorization.start/6`
  fails closed exactly as today when the first load fails (`{:error, :wrong_binding}`); if the initial
  authorization's wall-clock `issued_at + lease_ms` is already past (a supervisor restart of the adapter
  re-runs its original opts, which hold the start-time index), `start/6` also fails closed with
  `:stale_index` and waits for control, instead of resurrecting stale credentials with a fresh lease.
  That wall-clock check is the only time comparison across nodes and it only ever denies.

### 3.3 Where it enters data

- **At start:** `RealizedContactRuntimeSpec` gains `listener_authorizations :: %{provider_binding_id => ListenerAuthorization.t()}`
  (default `%{}`). It is **excluded from `content_sha256`** (`Map.drop([..., :listener_authorizations])`
  in `new/1`): the spec identity is the static exact content, and the authorization is a leased
  state with its own identity. `PathCoordinator.start_provider_runtime/3` adds
  `listener_authorization: spec.listener_authorizations[provider_binding.provider_binding_id]` to the
  adapter opts. `TCPSocket.init` passes it to `Authorization.start/6` (the extra argument).
- **While running:** new top-module functions, the public surface Control calls.
  - `Cadence.Data.ProviderAdapters.update_listener_authorization(mission_id, realized_contact_id, path_id, provider_binding_id, adapter_key, %UpdateListenerAuthorization{})` ->
    `{:ok, ListenerAuthorizationApplied.t()} | {:error, :adapter_not_running | term()}`
    (same addressing as `snapshot/5` and `quiesce/5`; a `GenServer.call` to the adapter, which calls
    `Authorization.install/2`). `Adapter` gains an optional callback `update_listener_authorization/2`.
  - `Cadence.Data.ProviderAdapters.listener_authorizations(mission_id)` ->
    `[ListenerAuthorizationStatus.t()]`: the cluster-wide observation of the running listener adapters
    (the same `Cluster.select` + per-adapter call approach as `Runtime.Contacts.listener_refusals/1`,
    which exists for the same kind of listener fan-in). Starts nothing; an adapter that has gone is
    left out.
- `Data.Runtime.Contacts.start/1` is unchanged in signature (it takes the spec).

### 3.4 Control

New feature `Cadence.Control.DeliveryListeners` (top module + pure core + one process). It is its own
feature so SP does not depend on C2's internal layout; C2 later keeps or renames it.

```
Cadence.Control.DeliveryListeners                  top module: authorizations_for_contact/1 (spec), reconcile/2
Cadence.Control.DeliveryListeners.Eligibility      pure: evaluate(binding, transport, generations, now) -> ListenerAuthorization
Cadence.Control.DeliveryListeners.Reconciler       per-mission GenServer (the process)
```

- **`Eligibility.evaluate/4`** is the body of today's `load_transport/2` and `load_transport/2`
  clauses, moved: mode mismatch, `origin == "provider_managed"`, same provider, `delivery_auth == "mtls"`,
  same `delivery_credential_ref`, same host and port; otherwise `:wrong_binding`. It reads nothing and
  gets `now` as an argument, so it is a pure unit test.
- **`DeliveryListeners.resolve(binding)`** performs the two management reads the data plane does
  today (kept as two statements, so cost per binding is unchanged) and calls `evaluate/4`:
  - `Cadence.Management.Comms.listener_transport(org, mission, binding_id)` ->
    `{:ok, %Comms.Contracts.ListenerTransport{lifecycle_state, origin, mission_provider_id, configuration}} | {:error, :wrong_binding}`
    (today's `ProviderDeliveryListenerRead.transport/3`, behind a new `Management.Comms` top module).
  - `delivery_credential_generations(org, mission, provider, binding, ref)` on the credential
    owner (today's `ProviderDeliveryListenerRead.generations/5`, same single SQL statement, returning
    `[%Contracts.CredentialGeneration{fingerprint, generation, state, expires_at, overlap_ends_at}]`).
    Today's join is raw SQL over six tables from two future owners; it moves to the owner of the
    credential tables (C4's decision; see 3.6), so no raw SQL in management reads a control table.
- **At contact start:** `Control.Contacts.runtime_spec/2` (called by `start_realized_contact/1`)
  collects the listener bindings of the contact's paths (`tcp_socket`, provider-managed, a
  `materialized_from_transport_id`, `mode: :listen`; the predicate `materialized_tcp_path?/1`
  already exists next to it) and puts `listener_authorizations: DeliveryListeners.authorizations_for_contact(realized_contact)`
  in the spec. A binding that cannot be resolved yields an `{:ineligible, :wrong_binding}`
  authorization, so the adapter start fails closed exactly as it does today.
- **Reconciler** (`Control.DeliveryListeners.Reconciler`, a child of `Control.MissionRuntime`, one per
  mission, beside `MissionRuntimeReconciler`; it follows that module's pattern: safety poll plus
  event-driven reconcile):
  1. `applied = ProviderAdapters.listener_authorizations(mission_id)` (data observation);
  2. group `applied` by `binding`; for each distinct binding call `resolve/1` once;
  3. for every applied adapter push `%UpdateListenerAuthorization{}` carrying the desired value
     (`:ok` renewal when the hash is equal; data replies `:renewed`);
  4. emit telemetry on `:ignored_older` / `:adapter_not_running` and log an adapter whose held
     identity stayed behind after a push (`:rejected_mismatch`).
  Triggers: a tick (every 30 s, lease 60 s: today's numbers, configurable in Control), the credential
  fact (3.5, restricted to that binding, so revocation reaches the adapter in one query pair plus one
  call), and the two existing `ScopedReadUpdates` events `:configuration_changed` and
  `:providers_changed` (published by activations and `GroundNetworks`; control subscribes instead of
  data). The reconciler holds no state worth persisting: after a restart it re-observes data and
  recomputes desired from management rows.
  Cost: today every adapter does the pair of queries every 30 s; with the reconciler it is once per
  distinct binding per tick, so the same or fewer.
- **Order of safety:** the hash-equal renewal and the sticky revocation make duplicate reconcilers
  (several nodes each running the mission supervisor) harmless.

### 3.5 What management publishes

A typed fact beside the existing `ScopedReadUpdates.publish_result(... :provider_delivery_credentials_changed ...)`,
which stays (it feeds Reads and the console). Owned by the producer (credential owner), published
after commit through `Platform.EventBus` like `Management.Dashboards.Contracts.Facts`:

```elixir
defmodule <CredentialOwner>.Contracts.Facts do
  @topic {:cadence, :delivery_credentials, :facts}
  def subscribe(subscriber \\ self())
  def publish_changed(%{organization_id: _, mission_id: _, provider_id: _,
                        delivery_binding_id: _, credential_ref: _,
                        change: :issued | :rotated | :revoked, occurred_at: _})
  # published as {:delivery_credentials_changed, filters}
end
```

`ProviderDeliveryCredentials.changed/3` calls it, for `issue`, `rotate` and `revoke`. The reconciler
subscribes, and ignores the fact for any binding it has no adapter for. The fact is only a trigger,
so a lost delivery costs at most one tick.

### 3.6 Who owns the credential tables (question for C4)

`planes/MAP.tsv` drafts `ProviderDeliveryCredentials` (+ `CredentialRow`, `GenerationRow`, `Issuer`)
as control, because the heuristic saw provider clients. issue/rotate/revoke are operator commands
authorized by `Policy` against a mission-provider grant, and the rows are provider-account
configuration: I recommend **management**. The design is layer-agnostic: if C4 puts them in control,
the fact is control-internal and `delivery_credential_generations/5` is a control read of its own
rows; nothing in data changes. SP's implementation should start after C4 merges, or rebase on it,
because both touch `ground_networks/provider_delivery_credentials.ex`.

### 3.7 Revocation, end to end

```
operator -> Management.<owner>.revoke(scope, ...)           Repo.transact: generation row -> revoked
         -> after commit: EventBus fact {:delivery_credentials_changed, ...}
Control.DeliveryListeners.Reconciler (per mission)
         -> Data.ProviderAdapters.listener_authorizations(mission)       observation: who listens
         -> Management comms/credential reads (2 statements per binding) desired state
         -> Eligibility.evaluate/4                                        ListenerAuthorization (leaf :revoked)
         -> Data.ProviderAdapters.update_listener_authorization(...)      typed request
Data TCPSocket -> Authorization.install/2 -> recheck_peer -> close socket "peer_authorization_revoked"
              <- {:ok, ListenerAuthorizationApplied{effect: :installed}}
```

If the fact is lost: the 30 s tick repairs it. If control is down: new handshakes and the connected peer
are refused when the 60 s lease lapses (`:stale_index`), as when the database read failed today.
That is deliberately unchanged fail-closed behaviour; it means a control outage over 60 s drops live
listener peers. Decision requested (section 9, Q3).

## 4. Finding B: SCID routes

### 4.1 Problem and options

`ScidRoutesCache` calls `Cadence.Control.ScidRoutes.build/3` (control reading management) through a
module name in app env, from inside a partition owner, synchronously, on a clock. Options:

1. **Make an SCID edit a runtime generation.** Exact, but it changes the product: editing a craft's SCID
   would require activation. Rejected.
2. **Keep the callback, make it explicit:** a data-owned behaviour `Data.Protocol.ScidRoutesSource`
   injected by `RootComposition`, as `uplink_session_policy` is. Behaviour-preserving and small, but data
   still pulls mutable management state at runtime through control, which the brief and ADR-025
   section 6 say to remove. Rejected as the end state; it is the fallback if option 3 proves too
   large.
3. **Push (chosen).** Control computes the routes and pushes them to the mission; data holds the
   latest in the mission coordinator and the partition owners read it locally.

### 4.2 Types and flow

`Cadence.Data.Protocol.ScidRoutes` (the existing pure value) moves to
`Cadence.Data.Protocol.Contracts.ScidRoutes` (it is already "what control hands data").

```elixir
defmodule Cadence.Data.Protocol.Contracts.ScidRoutesBasis do
  @enforce_keys [:organization_id, :mission_id, :issued_at, :routes, :content_sha256]
  defstruct [:organization_id, :mission_id,
             :issued_at,        # control's clock; newest wins; equal hash = no-op
             :routes,           # %{source_endpoint_id => ScidRoutes.t()}, the source endpoints the
                                # mission's active generation names (a page, not a per-craft request)
             :content_sha256]
end

defmodule Cadence.Data.Protocol.Contracts.UpdateScidRoutes do
  @enforce_keys [:request_id, :organization_id, :mission_id, :basis]
  defstruct [:request_id, :causation_id, :organization_id, :mission_id, :basis]
end
```

- Data: `Cadence.Data.Runtime.Missions.update_scid_routes(%UpdateScidRoutes{})` (the module is
  already the public mission command boundary) -> `MissionCoordinator` stores the basis next to
  `runtime_spec`, then casts `{:scid_routes, basis}` to its partition owners (it already tracks
  `partitions`). A partition owner takes a push, and a coordinator that starts a partition hands it
  the current basis with the activation. `ScidRoutesCache` loses `module/0`, `fetch/2`,
  `Application.get_env(:cadence, :scid_routes)` and its clocks: `build/3` and `current/4` read the
  held basis (`ScidRoutes.none()` when the endpoint is absent or nothing was pushed: "a doubt
  refuses no frame", unchanged). The `refused?` flag stays: a refused batch sends
  `{:scid_refused, endpoint}` to the coordinator, which publishes it as an observation on its facts
  topic (`Data.Protocol.Contracts.ScidRefused`).
- Control: `Cadence.Control.ScidRoutes` (the builder, kept) gains `Control.ScidRoutes.Reconciler`
  under `Control.MissionRuntime`. It builds the basis for the active generation's source endpoints
  (the reads `build/3` already does, batched: today's cost is 2 + 1 reads per endpoint per refresh;
  one batch per mission per tick is smaller), pushes after `GenerationApplied`, on a 60 s tick
  (the relay clock), and promptly on `ScidRefused`. 500 spacecraft is the floor: no per-spacecraft
  requests, one basis per mission.
- The spacecraft API write that edits an SCID also publishes the existing `ScopedReadUpdates` event if
  one exists (to verify in implementation); otherwise the tick and the refusal observation carry it,
  which is today's contract (re-read within minutes, sooner after a refusal).

### 4.3 Risk

A partition that has never received a basis returns `none()`: no SCID check. Today the first
`build/3` happens inside partition init and is synchronous, so a fresh partition gets real routes
immediately. To keep that, `GenerationApplied` is not reported until control has pushed the basis for
that generation (the reconciler pushes inside `apply_generation`), or the partition asks the
coordinator at init. Choose in implementation; the first is simpler and matches "spec with an exact
basis". Flagged as the main risk of SP2.

## 5. Tests (ADR-015 section 14)

Rule 2: data tests construct exact runtime specs and typed actions directly, not through control.

- **Constructors** are the receiver's: `ListenerAuthorization.new/1`, `UpdateListenerAuthorization`,
  `ScidRoutesBasis` are in data. A fixture module `Cadence.DataFixtures.ListenerAuthorizations`
  (`test/support/data/`) builds an authorization with a leaf from `Platform.Secrets.DevelopmentDeliveryTLS`
  (platform, already used by the current test) without any management row:

  ```elixir
  {:ok, auth} = ListenerAuthorization.new(%{organization_id: org, mission_id: mission,
    delivery_binding_id: "transport_1", credential_ref: "cred_1", issued_at: DateTime.utc_now(),
    lease_ms: 60_000, verdict: :eligible,
    leaves: %{client.fingerprint => %ListenerLeaf{fingerprint: client.fingerprint, generation: 1,
                                                  state: :live, valid_until: in_one_hour}}})
  {:ok, spec} = RealizedContactRuntimeSpec.new(%{..., listener_authorizations: %{id => auth}})
  ```

  The existing `start_listener!` starts `TCPSocket` with `configuration:` and `provider_binding_metadata:`
  from a management `ProfileStore` row; the new helper passes the same two values as literals plus
  `listener_authorization: auth`.
- **Data (`test/cadence/data/provider_adapters/`)**: the `inbound_delivery_tls_test.exs` cases that
  need only an authorization move here: authenticate-before-read and generation recorded; verified shared
  peer hands first frame; a revocation push (`update_listener_authorization` with a `:revoked` leaf)
  closes the peer and `reason == "revoked"` (replaces `send(adapter, {:provider_delivery_credentials_changed, ...})`);
  an `{:ineligible, :mode_mismatch}` push closes the replaced listener and refuses registrations;
  a stale lease (`lease_ms: 1`, no more `:ets.insert` into the table) gives `:stale_index`;
  sticky revocation (a revoked fingerprint pushed again as `:live` with an older and then a newer
  `issued_at`) and `:ignored_older`; `:rejected_mismatch`; expired initial authorization fails start closed.
  A new `authorization_test.exs` covers `install/2` as a pure unit. `scid_routes_cache_test.exs` pushes a basis
  instead of `Application.put_env(:cadence, :scid_routes, module: Builder)`.
- **Control (`test/cadence/control/delivery_listeners/`)**: `eligibility_test.exs` is the old
  "credential lookup refuses a different binding, an ended overlap, and an inactive grant" matrix over
  plain values (no database); `reconciler_test.exs` runs the reconciler against a fake data
  adapter module (the receiver's behaviour) and fake management reads passed as options.
- **Adjacent integration (`test/integration/` per T1)**: management revoke -> fact -> reconciler -> real
  `TCPSocket` closes a connected peer (the old first test's tail); activating mTLS closes a plaintext
  stream; management-side `Transports.persist_transport` listener mismatch and the shared-claim
  exclusivity cases stay with their setup. The `ListenAllowlist`/`TransportStore.check_binding` tests are
  management/control tests and do not move.
- Boundary tests for the end state: the `inbound_delivery_tls` data cases must pass with
  `Cadence.Management`/`Control` supervisors not started (`mix test.data`, boot isolation in T1).

## 6. The sanctioned inversion (row 5)

Data-owned behaviour, typed arguments, control implements, composition injects, used for synchronous
verification of provider evidence. Keep. Rules recorded in DEC-SP-4 and enforced later by Z1:
(a) the behaviour module lives in data; (b) the data call site names only the behaviour; (c) a
config key may hold such a module only if the behaviour documents it. `:scid_routes` fails (a) and (c),
which is why it is replaced rather than kept.

## 7. Does C2 need SP first, and how to cut SP

- **SP1 (listener authorization) must precede C2.** C2 splits `Control.Contacts`, including
  `runtime_spec/2`, `start_realized_contact/1` and the `RuntimeContacts` passthroughs, and moves
  `Data.Runtime.Contacts` callers. SP1 edits exactly those: `runtime_spec`, one spec field,
  `Contacts.start`, and adds `Control.DeliveryListeners`, a new feature C2 does not touch. Doing SP1
  first means C2 moves the finished shape once; doing it after means C2's move is replayed over a changed
  `runtime_spec`. SP1's seam to C2 is two call sites in `Control.Contacts`.
- **SP2 (SCID routes) does not touch contacts.** It edits `Data.Protocol`, `PartitionOwner`,
  `MissionCoordinator`, `Data.Runtime.Missions`, `Control.ScidRoutes`, `Control.MissionRuntime` and
  config. It does not block C2; it blocks only Z1 (and the checker's confidence). It may run in
  parallel with C2 or any other C node, with `MissionRuntime` as the one shared file (C2 does not
  touch it).
- **Therefore: split into two implementation nodes, SP1 and SP2**, not one, and not folded into C2/C4.
  C4 is not a dependency of the data side; it is only a merge-order and rebase concern for the
  credential read (3.6). Estimate SP1 M to L (one session; about 10 data files, 4 new control
  files, 3 management edits, 7 test files re-cut from a 691-line test); SP2 M (about 8 files and
  3 tests).
- DAG edit proposed: `SP` becomes `SP1` and `SP2`; `SP1 --> C2`; `SP1 & SP2 --> Z1`; `C4 --> SP1`
  as a soft edge (merge C4 first when both are ready; they can run in parallel).

## 8. File and module mapping

New or changed, by layer. Names as of 06f927582.

**Data**
- new `data/provider_adapters/contracts/{listener_leaf, listener_authorization, update_listener_authorization, listener_authorization_applied, listener_authorization_status}.ex`
- changed `data/provider_adapters/inbound_socket/authorization.ex` (pure; no management alias),
  `data/provider_adapters/tcp_socket.ex` (about 40 lines: opts, `install` call, delete refresh timer
  and event clause), `data/provider_adapters.ex` (the two public functions), `data/provider_adapters/adapter.ex`
  (optional callback), `data/runtime/realized_contact_runtime_spec.ex` (field, hash exclusion),
  `data/runtime/path_coordinator.ex` (one opt)
- SP2: `data/protocol/scid_routes.ex` -> `data/protocol/contracts/scid_routes.ex`; new
  `data/protocol/contracts/{scid_routes_basis, update_scid_routes, scid_refused}.ex`;
  changed `data/runtime/partition_owner/scid_routes_cache.ex`, `partition_owner.ex`,
  `mission_coordinator.ex`, `missions.ex`.

**Control**
- new `control/delivery_listeners.ex`, `control/delivery_listeners/{eligibility, reconciler}.ex`;
  changed `control/contacts.ex` (`runtime_spec`, spec field), `control/mission_runtime.ex` (child)
- SP2: `control/scid_routes.ex` + new `control/scid_routes/reconciler.ex`; changed `control/mission_runtime.ex`.

**Management**
- new `management/comms.ex` (top module: `listener_transport/3`, plus `check_binding/5` for
  `ListenAllowlist` and `TransportStore`) and `management/comms/contracts/{listener_transport}.ex`;
  `management/comms/provider_delivery_listener_read.ex` is deleted (its `transport/3` and
  `check_binding/5` move to `Management.Comms`, `generations/5` to the credential owner,
  `live_generation?/2` with them); credential owner: `Contracts.{CredentialGeneration, Facts}` and
  one call in `changed/3`.

**Baseline / MAP / seal**
- delete `D2 direction Cadence.Data.ProviderAdapters.InboundSocket.Authorization -> Cadence.Management.Comms.ProviderDeliveryListenerRead`
  from `planes/wrong_way_baseline.tsv`; MAP rows for the new files (data/control/management, node SP1/SP2);
  `ProviderDeliveryListenerRead` row removed. Do not seal `Data.ProviderAdapters` (contacts and tests
  still reference its internals; C2 seals it). `scripts/SP1/` and `SP2/` hold manifests (module
  rename of `ScidRoutes`; the rest are new files).
- Decisions to log: DEC-SP-1 (leased push instead of spec-only), DEC-SP-2 (authorization outside the spec
  hash), DEC-SP-3 (sticky revocation and `issued_at` ordering), DEC-SP-4 (the inversion rules),
  DEC-SP-5 (SCID routes pushed), DEC-SP-6 (credential owner).

## 9. Rejected alternatives and risks

- **Put the credential index in the spec hash.** Revocation would be a new spec generation and a
  contact restart. Rejected: a pass cannot be restarted to revoke a certificate.
- **Move the read into data behind a data-owned behaviour** (the `ScidRoutesSource` idea for listeners).
  Still a data-initiated read of mutable management rows; the brief and ADR section 6 forbid it.
- **A durable outbox table for pushes.** No migrations in stage 1, and the desired state is already
  durable in management plus the 30 s reconcile, so a table would duplicate it. If stage 2 wants an
  audit trail of pushes, `Platform.OperationalEvents` already records the applied observation.
- **Sticky revocation hides a false revoke?** A leaf revoked in error cannot return; management
  would reissue a new fingerprint. That is today's domain rule, only enforced in data.
- **Clock skew** between control and data only affects `issued_at` ordering (equal or older pushes
  ignored, a newer one always wins) and the initial-authorization expiry (only denies). Single cluster,
  NTP-synced; revocation does not depend on ordering because it is sticky.
- **Control outage > 60 s drops live listener peers** (same as a database outage today). If undesirable,
  a fail-static rule for an already-authenticated peer could be added, which is a security decision.
- **Adapter restart** re-runs original start opts; handled by the expired-initial rule, with the
  refinement that `PathCoordinator` could hold the latest authorization and re-supply it; left for
  implementation.
- **SCID first-partition ordering** (4.3).
- Not in scope, recorded: the generations SQL joins tables of two owners as raw strings, so a layer
  reading another layer's tables by string is invisible to the checker (C4 and Z1 should add a
  string-table check); Z2 should add the data-spec rule to ADR-025 section 6 text.

## 10. Questions for the orchestrator

1. Approve the split into SP1 (listener, before C2) and SP2 (SCID routes, before Z1) and the DAG edit?
2. Credential owner (3.6): tell C4 to put `ProviderDeliveryCredentials` in management (my
   recommendation), and not to touch `management/comms/provider_delivery_listener_read.ex` (SP1 deletes it)?
3. Fail-closed on control outage: keep today's 60 s lease (peer dropped when control is down longer),
   or fail-static for an already-authenticated peer?
4. SCID routes: accept the push design (SP2), or the smaller behaviour-injection fallback (option 2) now
   and the push later? Option 2 leaves a runtime data -> control -> management read, so it would
   need a baseline-free but documented exception.
5. Keep the sanctioned inversion for `uplink_session_policy` (row 5)?
