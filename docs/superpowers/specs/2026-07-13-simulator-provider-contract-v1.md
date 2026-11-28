# Simulator Provider Contract v1

- Status: implemented through Stage 5
- Created: 2026-07-13
- Scope: Define the external HTTP contract presented by the Cadence Ground
  Network Simulator and the normalized semantics consumed by Cadence provider
  adapters.
- Parent design:
  [Contact Scheduling and External Ground Network Simulation](2026-07-12-contact-scheduling-and-ground-network-simulation-design.md)
- Implementation plans:
  [Stage 2 Provider and Delivery Contract](../plans/2026-07-13-contact-scheduling-stage-2-provider-delivery-contract.md)
  and
  [Stage 3 Durable Integration Semantics](../plans/2026-07-15-contact-scheduling-stage-3-durable-integration-semantics.md)
  and
  [Stage 4 Requirements and Planning](../plans/2026-07-16-contact-scheduling-stage-4-requirements-and-planning.md)
  and
  [Stage 5 Fleet Planning and Automation](../plans/2026-07-16-contact-scheduling-stage-5-fleet-planning-and-automation.md)

## Summary

The simulator exposes two independent surfaces:

- an administration API for scenarios, runs, clocks, and faults;
- a customer-facing provider API for inventory, opportunity search, contact
  reservation, lifecycle reconciliation, and delivery negotiation.

Cadence uses only the provider API. It never creates simulator scenarios,
starts runs, advances simulation time, or activates faults.

The provider API does not make TCP the provider abstraction. A mission selects
a provider service profile and a provisioned delivery profile. A confirmed
contact returns or references an immutable delivery descriptor that Cadence
materializes into the ordinary contact and transport runtime.

TCP remains the first implemented data plane. The contract can also describe
UDP streams, object delivery, message buses, and provider-managed delivery
without changing contact scheduling semantics.

## North Star

> Cadence can replace the simulator with a commercial provider adapter without
> changing its operator contact workflow, canonical reservation semantics, or
> telemetry interpretation pipeline.

Provider-specific protocols and identifiers remain available as bounded
diagnostics. They are not required knowledge for an ordinary mission operator.

## Research Constraints

This contract reflects the documented differences between current providers:

- AWS Ground Station separates contact scheduling from Mission Profile and
  dataflow configuration. Contact confirmation is asynchronous, events are
  advisory, and data may be delivered through UDP-based dataflow endpoints,
  Ground Station Agent, or S3 recording.
- Leaf Space publicly describes a REST scheduling API with MQTT, TCP, UDP, and
  file-delivery options, while its detailed API and MQTT contracts are supplied
  during customer onboarding.

The simulator therefore models normalized provider behavior. It does not
attempt to reproduce AWS request signing, EventBridge, AWS packet formats, or
undocumented Leaf resources and MQTT topics.

Vendor-wire testing belongs in provider-specific adapter suites using official
digital twins, sandboxes, and sanitized fixtures.

## Locked Decisions

### Control plane and data plane are separate

The HTTP provider API carries low-rate control-plane resources and observations.
High-rate spacecraft data never travels through opportunity, contact, or event
JSON endpoints.

### Provider and Transport remain separate

A Provider is the external organization and control plane through which
capacity is discovered and reserved.

A Transport is a durable Cadence capability for moving bytes. It has one of two
origins:

- `direct`: configured by a Cadence administrator and usable without external
  scheduling;
- `provider_managed`: derived from a provider delivery profile and associated
  with an exact provider configuration version.

A provider-managed Transport still has an actual runtime kind such as TCP or
UDP. Its protocol fields are derived and normally read-only in Cadence.

### Service profiles and delivery profiles are distinct

A Service Profile describes what the provider supplies, such as realtime TT&C,
payload downlink, recording, or uplink.

A Delivery Profile describes where and how the supplied data is delivered. It
is provisioned before reservation and referenced by contacts. The exact
configuration is snapshotted for the contact.

### Contact state and delivery state are distinct

Provider reservation state, pass phase, and data-plane delivery state are
related but independently observable. A contact may enter pass while delivery
is degraded or failed.

### Polling remains authoritative

Events reduce latency but are advisory, at-least-once inputs. Describe and list
operations repair missing events and recover after restarts.

### The contract is versioned independently

`/provider/v1` is the simulator provider wire version. Cadence's normalized
Provider Client types have their own version. Vendor API versions remain inside
their adapters.

## API Surfaces

### Process health

`GET /health` reports only that the simulator process and HTTP listener are
available. It does not validate provider credentials, environment selection, or
run readiness.

### Administration API

The administration API is rooted at `/admin/v1` and uses an administrator
credential distinct from customer/provider credentials.

Initial resources are:

| Method | Path | Purpose |
| --- | --- | --- |
| `POST` | `/admin/v1/scenarios` | Create a reusable scenario version |
| `GET` | `/admin/v1/scenarios` | List scenario versions |
| `GET` | `/admin/v1/scenarios/:id` | Read a scenario version |
| `POST` | `/admin/v1/scenarios/:id/runs` | Start an immutable run snapshot |
| `GET` | `/admin/v1/runs` | List runs |
| `GET` | `/admin/v1/runs/:id` | Inspect a run |
| `POST` | `/admin/v1/runs/:id/pause` | Pause lifecycle advancement |
| `POST` | `/admin/v1/runs/:id/resume` | Resume lifecycle advancement |
| `POST` | `/admin/v1/runs/:id/stop` | Stop a run |
| `PATCH` | `/admin/v1/runs/:id/fault-profile` | Change bounded run-scoped provider and event faults |
| `POST` | `/admin/v1/runs/:id/contacts/:contact_id/changes` | Initiate a provider-side Contact change |

Creating a run returns a `provider_environment_ref`. Cadence stores that
reference as simulator-specific Provider Account configuration. It is not part
of an opportunity or contact request.

### Provider API

The customer-facing provider API is rooted at `/provider/v1`.

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/provider/v1/account` | Validate credentials and selected environment |
| `GET` | `/provider/v1/capabilities` | Read behavior, operation, and delivery capabilities |
| `GET` | `/provider/v1/spacecraft` | Discover provider spacecraft inventory |
| `PUT` | `/provider/v1/spacecraft/:ref/ephemeris` | Upload a spacecraft's current orbit (#968), when `orbit.source` is `accepts_ephemeris_upload` |
| `GET` | `/provider/v1/spacecraft/:ref/ephemeris` | Read the orbit the provider holds for a spacecraft |
| `GET` | `/provider/v1/ground-stations` | Discover stations and service pools |
| `GET` | `/provider/v1/service-profiles` | Discover provisioned provider services |
| `GET` | `/provider/v1/delivery-profiles` | Discover delivery destinations |
| `POST` | `/provider/v1/delivery-profiles` | Provision a destination when supported |
| `GET` | `/provider/v1/delivery-profiles/:id` | Read one delivery profile and health |
| `POST` | `/provider/v1/opportunities/search` | Search provider availability |
| `POST` | `/provider/v1/contacts` | Request provider capacity |
| `GET` | `/provider/v1/contacts` | Reconcile by client reference or bounded filters |
| `GET` | `/provider/v1/contacts/:id` | Read authoritative provider state |
| `PATCH` | `/provider/v1/contacts/:id` | Modify capability-declared schedule or resource fields |
| `POST` | `/provider/v1/contacts/:id/cancel` | Request cancellation |
| `GET` | `/provider/v1/contacts/:id/result` | Read delivered-contact summary when available |
| `GET` | `/provider/v1/events` | Consume advisory provider events |

The first implementation may select a simulator environment through an
`X-Simulator-Environment-Ref` header supplied by the simulator adapter. A
shared deployment may instead derive the environment from the credential. The
header is simulator-specific account context and must not leak into Cadence's
canonical contact model.

## Authentication and Correlation

The initial simulator uses bearer credentials, with separate configured values
for `/admin/v1` and `/provider/v1`.

Every request accepts `X-Request-ID`. The simulator returns it in response
metadata and includes it in provider events caused by that request.

Cadence stores a stable credential-registry reference, not raw credentials, on
the organization-owned Provider Account. The account also owns base URL,
environment selection, event configuration, request policy, and organization
guardrails. Exact versioned grants authorize missions; Mission Providers own
mission mappings and delivery policy but do not copy account endpoint,
environment, or credential fields.

The local adapter may resolve an environment-backed credential only when local
credentials are explicitly enabled. Production accounts use a reviewed secret
backend. Secrets are never returned in API evidence, delivery descriptors,
diagnostics, events, logs, or provider audit entries. Credential rotation keeps
the stable registry reference, while revocation blocks new provider operations
without deleting historical Contacts or evidence.

## Envelopes

Successful singular responses use:

```json
{
  "data": {},
  "meta": {
    "contract_version": "1.0",
    "request_id": "request-123"
  }
}
```

List responses additionally include bounded pagination metadata:

```json
{
  "data": [],
  "meta": {
    "contract_version": "1.0",
    "request_id": "request-123",
    "next_cursor": null,
    "truncated": false
  }
}
```

Opportunity pages may additionally include provider-level evidence that remains
meaningful when `data` is empty:

```json
{
  "meta": {
    "provider_evidence": {
      "orbit_readiness": {
        "status": "current",
        "source_kind": "synthetic",
        "ephemeris_ref": "synthetic-ephemeris-v1",
        "version": 1,
        "epoch": "2026-07-13T12:00:00Z",
        "valid_until": "2026-07-20T12:00:00Z"
      }
    }
  }
}
```

Provider-native extension fields live under an `extensions` object. Cadence
retains bounded, sanitized extensions as provider evidence instead of promoting
every field into its canonical model.

## Capabilities

`GET /provider/v1/capabilities` returns the behavior of the selected simulator
environment, not merely all features the simulator binary knows how to run.

Minimum shape:

```json
{
  "contract_version": "1.0",
  "provider": {
    "type": "cadence_ground_network_simulator",
    "display_name": "Cadence Ground Network Simulator",
    "simulated": true
  },
  "operations": {
    "opportunity_search": true,
    "contact_reservation": true,
    "contact_modification": true,
    "contact_cancellation": true,
    "inventory_discovery": true,
    "delivery_profile_provisioning": true
  },
  "reservation": {
    "confirmation": "asynchronous",
    "idempotency": "native",
    "recovery": "client_reference"
  },
  "events": {
    "polling": true,
    "webhooks": false,
    "delivery_semantics": "at_least_once"
  },
  "search": {
    "spacecraft_batch_limit": 100,
    "station_batch_limit": 30,
    "page_size_limit": 100
  },
  "orbit": {
    "source": "accepts_ephemeris_upload"
  },
  "delivery": {
    "kinds": ["realtime_stream"],
    "protocols": ["tcp"],
    "directions": ["downlink"]
  }
}
```

`orbit.source` (#968) says how the provider gets each spacecraft's orbit:

- `accepts_ephemeris_upload`: the customer uploads it (see Ephemeris Upload). The simulator
  declares this.
- `looks_up_by_norad_id`: the provider fetches public element sets by catalog number itself, so
  the customer's element set must carry a NORAD id.

`orbit` is optional. A provider that omits it behaves as `looks_up_by_norad_id`. Cadence never
calls an operation the provider didn't declare, and a spacecraft without a NORAD id is still
reported as `norad_id_missing`, not dropped. Cadence's providers read shows such a provider's
`orbit_source` as `null` (not declared), while counting it as a lookup provider.

The simulator can exercise these reservation modes:

- `native`: repeated mutations with the same provider idempotency key return
  the original resource; a conflicting payload returns `409`;
- `client_reference`: the provider has no native idempotency guarantee, but a
  timed-out request can be reconciled by a unique client reference or tag;
- `none`: Cadence cannot safely retry an ambiguous mutation automatically.

Cadence always creates a durable internal idempotency key. The adapter decides
whether the provider supports sending it, translating it into a client
reference, or retaining it only as local evidence.

## Ephemeris Upload

`PUT /provider/v1/spacecraft/:ref/ephemeris` gives an `accepts_ephemeris_upload` provider the
customer's current orbit for one spacecraft, as the provider knows it (`:ref`, the spacecraft's
provider-side reference). Cadence sends it whenever an element set becomes the spacecraft's
current one, and retries a failed upload with backoff. The request carries no credentials beyond
the adapter's own.

```json
{
  "omm": {
    "OBJECT_NAME": "EARENDIL 1",
    "NORAD_CAT_ID": 90001,
    "CENTER_NAME": "EARTH",
    "REF_FRAME": "TEME",
    "TIME_SYSTEM": "UTC",
    "MEAN_ELEMENT_THEORY": "SGP4",
    "EPOCH": "2026-11-27T00:00:00.000000",
    "MEAN_MOTION": 15.2,
    "ECCENTRICITY": 0.0005,
    "INCLINATION": 53.0,
    "RA_OF_ASC_NODE": 10.0,
    "ARG_OF_PERICENTER": 20.0,
    "MEAN_ANOMALY": 30.0,
    "BSTAR": 0.00002,
    "MEAN_MOTION_DOT": 0.0,
    "MEAN_MOTION_DDOT": 0.0
  },
  "epoch": "2026-11-27T00:00:00.000000Z",
  "content_sha256": "<64 lowercase hex digits>"
}
```

- `omm` uses the CCSDS OMM keys CelesTrak publishes. `EPOCH`, `MEAN_MOTION`, `ECCENTRICITY`,
  `INCLINATION`, `RA_OF_ASC_NODE`, `ARG_OF_PERICENTER` and `MEAN_ANOMALY` are required.
- The upload is idempotent per `content_sha256`. The same hash again answers `200` with the
  stored upload, a new one answers `201` and replaces it, an unknown spacecraft answers `404`,
  and a malformed body answers `422 invalid_request`.
- A provider declaring `looks_up_by_norad_id` doesn't implement this operation; Cadence never
  calls it there.
- The simulator keeps one upload per run and spacecraft. A scenario whose
  `orbit_readiness.source_kind` is `"uploaded"` reads its readiness from the uploads: every
  searched spacecraft needs one whose epoch is at most 14 days old at the search start, else
  `orbit_not_ready` with status `missing` or `expired`. `"synthetic"`, the default, keeps the
  configured status.

## Inventory

Provider inventory identifiers are external references, never Cadence mission
identities.

Spacecraft responses include:

```text
id
display_name
supported_service_profile_refs
state
extensions
```

Ground-station responses include:

```text
id
display_name
region
service_pool_refs
antenna_count, when meaningful
location, when known: {latitude_deg, longitude_deg, height_m} (WGS84 geodetic, #890)
state
extensions
```

Cadence stores a reported `location` apart from the mission's own station location and uses it
only while the mission has set none (`docs/apogee/api/setup.md`, ground stations).

Cadence maps these references explicitly to mission spacecraft and configured
provider use. It does not treat SCID as durable provider identity.

## Service Profiles

A Service Profile is provider-owned, reusable, and versioned.

Minimum shape:

```json
{
  "id": "service-realtime-ttc",
  "version": 1,
  "display_name": "Realtime TT&C downlink",
  "service_kind": "realtime_telemetry",
  "direction": "downlink",
  "supported_delivery_kinds": ["realtime_stream"],
  "data_families": ["ccsds_tm"],
  "minimum_duration_seconds": 30,
  "state": "active",
  "extensions": {}
}
```

Provider-specific names such as an AWS Mission Profile ARN or a Leaf service
configuration are adapter evidence. Cadence presents the operator summary and
keeps the external reference available in diagnostics.

## Delivery Profiles

A Delivery Profile is provisioned before contact reservation and versioned when
its effective destination changes.

Minimum read shape:

```json
{
  "id": "delivery-cadence-primary",
  "version": 1,
  "display_name": "Cadence primary telemetry ingress",
  "direction": "downlink",
  "delivery_kind": "realtime_stream",
  "supported_service_profile_refs": ["service-realtime-ttc"],
  "state": "ready",
  "operator_summary": "Streaming to Cadence",
  "target": {
    "protocol": "tcp",
    "mode": "provider_connects",
    "host": "cadence.internal",
    "port": 4100
  },
  "framing": {
    "family": "ccsds_tm",
    "mode": "fixed_size",
    "frame_bytes": 1115
  },
  "diagnostics": {
    "endpoint_health": "healthy"
  },
  "egress": {
    "source_addresses": ["203.0.113.10/32", "198.51.100.0/24"]
  },
  "extensions": {}
}
```

For realtime TCP delivery, `target` and `framing` carry the same settings on reads
and on provisioning requests. Cadence derives the transport from `target.protocol`,
`target.mode`, `target.host`, and `target.port`. For `provider_connects`, the provider
opens the connection and Cadence listens at the target address. `framing` supplies the
frame family, mode, and byte count. `diagnostics` is informational and can report details
such as endpoint health.

`egress` describes where the provider connects from (#990, DECISIONS #115). Its
`source_addresses` is required for plaintext `provider_connects` delivery. It lists the
IP addresses or CIDR ranges the provider connects from. An entry that
allows every address (`0.0.0.0/0`, `::/0`, `::ffff:0:0/96` or any spelling of them) is refused.
A plaintext delivery without a usable list can't become a Cadence listen transport (named refusals
`provider_egress_addresses_missing`, `provider_egress_addresses_too_broad`,
`provider_egress_addresses_invalid`). Cadence refuses any peer outside the list before reading a
frame. The simulator reports loopback (`127.0.0.1/32`, `::1/128`) unless configured with
`:delivery_source_addresses`.

A provider that supports mutual TLS declares `delivery.delivery_auth: "mtls"` in capabilities.
An opted-in downlink delivery profile declares top-level `delivery_auth: "mtls"` and
`egress.delivery_credential_ref` with the opaque Cadence-issued reference for that transport
binding. A supplied source allowlist applies in addition to mutual TLS. Omit the profile's
`delivery_auth` for plaintext delivery, which requires a source allowlist. Exchange certificates
during enrollment and keep private keys in the provider's secret store.

Provisioning a TCP destination is a setup operation, not a reservation field:

```json
{
  "display_name": "Cadence primary telemetry ingress",
  "client_reference": "mission-123-primary-downlink",
  "direction": "downlink",
  "delivery_kind": "realtime_stream",
  "target": {
    "protocol": "tcp",
    "mode": "provider_connects",
    "host": "cadence.internal",
    "port": 4100
  },
  "framing": {
    "family": "ccsds_tm",
    "mode": "fixed_size",
    "frame_bytes": 1115
  }
}
```

For mTLS, add `"delivery_auth": "mtls"` to the provisioning request and supply the
enrolled reference at `egress.delivery_credential_ref`. The simulator advertises the capability
when its delivery credential backend is configured and refuses a reference unavailable in the
request's provider run. The booked profile pins the reference independently of the target address.
The simulator verifies the server against the trust chain for that credential and the target's
DNS name or IP address. A refused TLS handshake sets delivery status to `failed` with reason
`delivery_tls_handshake_failed`.

Cadence normally shows `operator_summary` and readiness. Administrators can inspect
the target, framing, endpoint health, provider identifiers, and encryption metadata.

Credentials are represented only by opaque credential references. A delivery
profile response never returns a secret, private key, password, or bearer token.

## Opportunity Search

Minimum request:

```json
{
  "spacecraft_refs": ["SC-001"],
  "ground_station_refs": [],
  "service_profile_ref": "service-realtime-ttc",
  "starts_at": "2026-07-13T12:00:00Z",
  "ends_at": "2026-07-14T12:00:00Z",
  "page_size": 100,
  "cursor": null
}
```

The selected capability profile may restrict searches to one spacecraft, one
station, or a smaller page. The adapter performs bounded fan-out when a real
provider has a narrower API.

Minimum opportunity shape:

```text
id
spacecraft_ref
ground_station_ref
antenna_or_service_pool_ref
service_profile_ref
starts_at
ends_at
expires_at
availability
estimated_capacity, when known
synthetic
extensions
```

Opportunity IDs are stable within an immutable run. An opportunity is still a
proposal: successful search never guarantees successful reservation.

The provider, not Cadence, owns ephemeris, station geometry, propagation, and
visibility generation. An opportunity may report its pass geometry under `extensions`:
`max_elevation_deg` (degrees) and `tca` (UTC time of closest approach). Cadence shows that as
the provider's elevation. The simulator reports both for its pass-backed offers
(`orbit_readiness.source_kind: "uploaded"`, model `sgp4_pass_v1`), and neither for synthetic
ones. Current readiness is repeated under each opportunity's
`extensions.orbit_readiness` and retained at page level for empty availability.
Missing, expired, or processing orbit state returns `422 orbit_not_ready` with
bounded readiness evidence. Cadence must distinguish that result from a
successful search containing zero opportunities.

## Contacts

Cadence's durable `ProviderReservation` is integration state. The external
provider resource is called a Contact in this API.

Minimum reservation request:

```json
{
  "opportunity_ref": "opportunity-123",
  "spacecraft_ref": "SC-001",
  "service_profile_ref": "service-realtime-ttc",
  "delivery_profile_ref": "delivery-cadence-primary",
  "client_reference": "cadence-reservation-123",
  "tags": {
    "cadence_mission_ref": "mission-123"
  }
}
```

The `Idempotency-Key` header is sent only when the selected environment
declares native idempotency. `client_reference` remains present for correlation
and recovery.

Minimum contact response:

```json
{
  "id": "contact-123",
  "revision": 2,
  "client_reference": "cadence-reservation-123",
  "opportunity_ref": "opportunity-123",
  "spacecraft_ref": "SC-001",
  "ground_station_ref": "station-svalbard",
  "antenna_or_service_pool_ref": "station-svalbard-antenna-1",
  "service_profile_ref": "service-realtime-ttc",
  "delivery_profile_ref": "delivery-cadence-primary",
  "starts_at": "2026-07-13T12:10:00Z",
  "ends_at": "2026-07-13T12:20:00Z",
  "status": "confirmed",
  "pass_phase": "scheduled",
  "delivery": {},
  "status_reason": null,
  "tags": {},
  "extensions": {}
}
```

The service and delivery profiles used for reservation are snapshotted. Later
profile changes do not silently alter an existing contact.

### Contact modification

When `contact_modification` is declared, Cadence may send
`PATCH /provider/v1/contacts/:id` before the Contact becomes active:

```json
{
  "client_reference": "cadence-change-123",
  "expected_revision": 2,
  "starts_at": "2026-07-13T12:11:00Z",
  "ends_at": "2026-07-13T12:21:00Z",
  "antenna_or_service_pool_ref": "station-svalbard-antenna-2",
  "reason": "operator_requested"
}
```

The simulator accepts only schedule and ground-resource fields. Service,
Delivery Profile, spacecraft, direction, protocol, endpoint, framing, and
credential changes are rejected as setup changes. `expected_revision` provides
optimistic concurrency. Every successful Contact change increments `revision`.

Modification uses the environment's declared mutation idempotency behavior.
Under native idempotency, `Idempotency-Key` is required and repeating the same
key and payload returns the current Contact without creating another revision.
A reused identity with a different payload or a stale expected revision returns
`409`.

Cadence normalizes every Contact response into an authoritative snapshot.
Requested, provider-confirmed, and Cadence-accepted snapshots remain distinct;
receiving a higher provider revision does not itself authorize an execution
change.

Cadence evaluates each higher revision with the exact snapshotted mission
delivery-policy version. A bounded match may be accepted automatically. A future
material proposal requires a current authorized approval or rejection with a
reason. A provider fact already in effect requires acknowledgment and
contingency, because rejection cannot reverse provider reality. Protocol,
endpoint, framing, credential, spacecraft, direction, Service Profile, or
Delivery Profile drift is a non-approvable configuration failure. Every
accepted execution change appends exactly one Scheduled Contact revision.

### Contact lifecycle

Normalized contact status is:

```text
pending -> confirmed -> active -> completed
   |          |            |
   +-> rejected            +-> failed
              +-> canceling -> canceled
```

Pass phase is separate:

```text
scheduled -> prepass -> pass -> postpass -> closed
```

Not every provider exposes every phase. Missing phases are allowed and declared
through capabilities or adapter normalization.

`status` drives reservation convergence. `pass_phase` explains operational
timing and contact diagnostics.

### Delivery descriptor

Once known, `delivery` contains an immutable contact-scoped descriptor:

```json
{
  "status": "ready",
  "direction": "downlink",
  "delivery_kind": "realtime_stream",
  "mode": "provider_connects",
  "protocol": "tcp",
  "endpoint_ref": "endpoint-456",
  "framing": {
    "family": "ccsds_tm",
    "mode": "fixed_size",
    "frame_bytes": 1115
  },
  "allowed_source_refs": ["SC-001"],
  "activation_window": {
    "starts_at": "2026-07-13T12:09:30Z",
    "ends_at": "2026-07-13T12:20:30Z"
  },
  "credential_ref": null,
  "diagnostics": {
    "endpoint_health": "healthy"
  }
}
```

Delivery status is independent of contact status:

```text
pending -> ready -> connected -> flowing -> ended
                          |          |
                          +-> degraded
                          +-> failed
```

`protocol`, endpoint details, and framing are adapter/runtime inputs and
administrator diagnostics. The primary operator label comes from the delivery
profile, such as `Streaming to Cadence` or `Recording to object storage`.

### Contact result

After or during a contact, `/contacts/:id/result` may return:

```text
planned and actual acquisition/loss times
delivered duration
bytes, frames, packets, and objects delivered
loss, duplication, corruption, and disconnect observations
provider and delivery failure reasons
delivery-profile and descriptor references
extensions
```

The provider result is evidence. Cadence combines it with its own runtime and
telemetry observations to produce the canonical Contact Result.

## Events

`GET /provider/v1/events?cursor=...&limit=...` returns ordered events for the
selected provider environment.

Minimum event shape:

```json
{
  "id": "event-123",
  "schema_version": "1.0",
  "sequence": 123,
  "occurred_at": "2026-07-13T12:10:00Z",
  "type": "contact.status_changed",
  "resource_type": "contact",
  "resource_id": "contact-123",
  "resource_revision": 2,
  "request_id": "request-123",
  "client_reference": "cadence-reservation-123",
  "data": {}
}
```

Supported event families include:

```text
contact.status_changed
contact.modified
contact.pass_phase_changed
delivery.status_changed
delivery.health_changed
contact.result_updated
inventory.changed
provider.health_changed
```

Events are at-least-once inputs and may be duplicated. Configured simulator
behavior may delay or omit advisory delivery to test polling repair. A Cadence
polling cursor advances only after every event in the page is durably inserted,
deduplicated, or quarantined in the same commit as the cursor. Domain processing
may happen later and remains idempotent; its state transition and audit evidence
commit together.

Provider adapters normalize each event into a `ProviderEvent` before returning
the page. Event types remain bounded strings rather than dynamically created
atoms so a future provider-native event can be durably quarantined without
expanding the VM atom table.

Event objects always contain string-keyed JSON data. Any LiveView or UI that
streams them must normalize them to a struct or configure the stream DOM ID;
wire maps are not UI models.

Cadence owns one durable inbox and cursor per exact Provider Account version,
environment, channel, and stream. A database lease makes workers restart-safe.
The polling cursor advances in the same transaction that durably inserts,
deduplicates, or quarantines the whole page. Duplicate ID and identical hash
converges; duplicate ID and different hash creates immutable collision evidence
and quarantine. Unknown or poison events are quarantined without blocking later
pages. An organization-authorized reprocess request is itself audited and
converges through provider revision and change identity. Events remain advisory:
authoritative describe and the ordinary safety poller repair missing, delayed,
or reordered delivery.

## Errors

Error responses use:

```json
{
  "error": {
    "code": "no_capacity",
    "detail": "The selected antenna is no longer available.",
    "retryable": false,
    "retry_after_seconds": null,
    "provider_request_ref": "provider-request-123"
  },
  "meta": {
    "contract_version": "1.0",
    "request_id": "request-123"
  }
}
```

Canonical error categories are:

```text
invalid_request
authentication_failed
authorization_failed
unsupported_capability
not_found
conflict
no_capacity
rate_limited
provider_unavailable
known_timeout
ambiguous_outcome
malformed_response
permanent_rejection
```

HTTP status alone is insufficient for retry decisions. `429` includes a retry
hint. A simulator fault can commit a mutation and then terminate the response
to produce a genuine ambiguous outcome.

## Configurable Provider Behavior

Scenario versions define a provider behavior profile in addition to stations,
fleet, opportunities, telemetry, and network faults.

Initial behavior controls include:

```text
native, client-reference, or no provider idempotency
immediate or asynchronous confirmation
confirmation delay
single or batched spacecraft/station search
page and horizon limits
rate limiting
request latency and provider outage
response loss before or after mutation commit
event duplication, delay, and omission
event reordering and identity collision
cancellation cutoff and ambiguity
contact phase support
delivery readiness, degradation, partial delivery, and failure
```

The run-scoped fault profile exposes scheduling rejection, acquisition failure,
early termination, packet loss, response loss after Contact create or modify,
provider outage, network latency/jitter, and bounded event omission,
duplication, delayed polls, reordering, and identity collision. Administrator
Contact-change controls cover timing shift, antenna or station substitution,
capacity reduction, expiring counteroffer, cancellation, and deliberate
delivery endpoint/framing mismatch. Cadence never calls these administrator
controls.

Named built-in profiles describe behaviors rather than vendors:

- `reference_native`
- `reference_async`
- `reference_best_effort_events`
- `reference_client_reference_recovery`
- `reference_non_idempotent`

They must not be labeled AWS-compatible or Leaf-compatible without a verified
vendor wire contract.

## Security and Evidence

- Admin and provider credentials are distinct outside an explicitly local
  profile.
- Provider environment selection is authorized by the provider credential.
- Returned evidence is bounded and sanitized before Cadence persists it.
- Provider evidence is integrity-hashed and provider audit entries are
  append-only; inbox processing state remains a separate mutable queue record.
- Raw delivery credentials never appear in provider evidence.
- Diagnostics may include endpoint addresses, ports, regions, profile IDs,
  protocol, framing, encryption mode, and health, but never secret material.
- Correlation IDs cross control-plane and data-plane logs.
- Delivery endpoint provisioning is auditable and idempotent.

## Stage 1 Migration

Stage 1 currently exposes scenarios and customer operations under one `/v1`
namespace and sends `host`, `port`, and `tm_frame_size` inside every contact
reservation.

Stage 2 replaces that contract atomically across the simulator and Cadence
adapter:

1. Move scenario/run operations to `/admin/v1`.
2. Move customer operations to `/provider/v1`.
3. Provision the TCP destination once as a Delivery Profile.
4. Reference Service and Delivery Profiles during search and reservation.
5. Return a delivery descriptor from contact describe.
6. Materialize the descriptor through the ordinary Transport and contact
   runtime.

The API has not been released as a public compatibility promise. Stage 2 does
not retain legacy `/v1` aliases or the per-reservation `data_plane` object. The
two applications and their tests change in one bounded implementation stage.

## Explicit Non-Goals

- General runtime plugin loading
- AWS or Leaf wire-protocol emulation
- Provider Account CRUD wire endpoints on the simulator (accounts are Cadence
  integration configuration, not simulator resources)
- High-rate data delivery through JSON or the event feed
- Uplink and bidirectional execution in the first v1 implementation
- UDP, MQTT, and object-delivery runtime implementations before the
  provider-managed TCP proof is green
- A simulator console as part of the provider contract
- Hiding provider-specific evidence from administrators

## Contract Test Requirements

The simulator provider contract suite must cover:

- admin/provider namespace and credential separation;
- capability discovery for every built-in behavior profile;
- inventory and profile pagination;
- delivery-profile provisioning, sanitization, and health;
- opportunity pagination, expiry, and contention;
- all idempotency and ambiguous-outcome modes;
- contact and pass-phase transitions;
- independent delivery transitions;
- event duplication and polling repair;
- durable cursor restart, ordering, omission, delay, identity collision,
  quarantine, and authorized reprocessing;
- provider and operator Contact modification revision/idempotency behavior;
- bounded automatic acceptance, material approval, already-effective
  acknowledgment, configuration failure, and exactly-once schedule revision;
- cancellation cutoff and uncertainty;
- result evidence;
- restart recovery from durable simulator state;
- absence of high-rate telemetry in HTTP provider resources.

The Cadence simulator adapter suite must cover the same semantics after
normalization. The end-to-end proof must still reserve over HTTP and receive
CCSDS telemetry through the ordinary contact-time transport.

## Definition of Done

- Cadence never calls `/admin/v1`.
- Simulator administration and provider credentials are independently
  configurable.
- Provider capability, service-profile, and delivery-profile resources exist.
- Contact requests contain profile references rather than raw TCP endpoint
  fields.
- Contact describe returns or references an immutable delivery descriptor.
- Contact status, pass phase, and delivery status are separately observable.
- Provider idempotency support is a declared capability rather than an assumed
  universal feature.
- Polling can repair missing or duplicated advisory events.
- Cursor advancement, inbox durability, quarantine, and audit evidence survive
  restart and converge idempotently.
- Provider Account, exact mission grant, Mission Provider, delivery policy,
  Transport, and profile versions are snapshotted for reservation decisions.
- Future material proposals use approval; already-effective facts use
  acknowledgment; configuration/security drift is never approvable.
- Ordinary Cadence users see provider service and delivery summaries.
- Administrators can inspect protocol and endpoint diagnostics without seeing
  secrets.
- The separate-app TCP scheduling and telemetry proof remains green.
