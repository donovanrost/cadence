# Research: live execution (the Data app) under product areas

Investigation of 2026-12-15 at develop 640fb087c (read-only). Paths are under
`apps/cadence_data/lib/cadence/data/` unless they say otherwise. Feeds S3 and E1.

## 1. What `Data.Runtime` is (verified)

It is a **shared execution engine that is wired to telemetry's outputs**. It is not telemetry's own
machinery.

- **Mission host.** `MissionRuntime` → `MissionAdmission` / `MissionExecution` /
  `MissionCoordinator` → `PartitionOwner`, with `PartitionBuilder` building partitions. It applies a
  `MissionRuntimeSpec` (binding set, mission-model plans, source bases;
  `runtime/contracts/mission_runtime_spec.ex:19`).
- **Downlink processing.**
  - `PartitionOwner` (2.1k lines) decodes through `Protocol`, sends work to capability families
    through `Dispatch`, and runs `Cadence.Semantics` for derived values and monitoring.
  - Its output type is telemetry's: "Persistence accepts only `Data.Telemetry.Contracts.Sample`
    outputs" (`runtime.ex:29`).
  - `Persistence` writes telemetry storage, semantic observations, downlink records and runtime
    records (`runtime/persistence.ex:9-42`).
  - Alarm episodes open inside that same transaction (`semantics/observations.ex:571` →
    `Alarms.Episodes.record`).
  - It also serves relays (`RelayHandoff`) and CFDP.
- **Contact execution.** `ContactCoordinator`, `PathCoordinator`, `ProviderIngressExecutor`,
  `IngressPersistenceProjector`, `DownlinkCombiner`, the journal and archive consumers,
  `ProfileAcceptor`, `ContactBacklog`. `Data.Contacts` (264 lines) is a facade over Runtime, and
  Runtime imports `Data.Contacts.Contracts`, so the two depend on each other.
- **Uplink.** `TransportRuntime` (1k lines), `TransportSession`, `SessionReadiness`,
  `UplinkAdmission`, and `TransportRecords` (send, reconciliation, checkpoints). `Data.Commanding`
  (447 lines) is thin: it calls `PathCoordinator.admit_uplink` and
  `TransportRuntime.handle_admitted_control_input` (`commanding.ex:29-55`).
- **Shared framework.** `CapabilityRegistry`, `TimerService`, `ActionExecutor`, `ManagedRecords`,
  `Cluster*`, `ExecutionAgent`, `Drain`, `ReplaySession`.
- **The modules around it are substrate too:**
  - `ProviderAdapters` (3.5k lines; TCP and inbound sockets) is transport I/O for both directions
    (`provider_adapters.ex:38`, `deliver_uplink`).
  - `Protocol` (5k lines) is CCSDS decode plus the packet and frame record archive.
  - `IngressJournal` and `IngressArchive` are the downlink durability path.
  - `ProcessNamespace` holds process addresses.
  - `MissionGenerations` is the API Control calls to apply a generation.
- **Not in the live path.** `Limits` and `DerivedTelemetry` are batch runs over stored samples,
  queued on `Platform.Jobs` (`limits.ex:342-346`). `Limits` also stores governed limit definitions
  that Control appends (`apps/cadence_control/.../configuration/limit_definition_kind.ex:115`).

## 2. How other areas put work in (verified)

- **Exact specs and pushes from Control** (ADR-025 §6):
  - `MissionRuntimeSpec` through `MissionGenerations.apply`
    (`apps/cadence_control/.../missions/reconciler.ex:307`);
  - `RealizedContactRuntimeSpec` through `Contacts.start` (`control/contacts/runtime.ex:27`);
  - `ScidRoutesBasis` pushes;
  - `ListenerAuthorization` leases;
  - `TransmitCommand` through `Commanding.transmit` (`control/commanding/release.ex:897`).
- **Capability families are the only plug-in seam.** There are three behaviours: `Family`,
  `ManagedApplication` and `TransportExtension` (with `uplink_readiness`).
  - The registry is a **closed, hard-coded map** in Data (`capabilities/registry.ex:14-22`):
    telemetry's `DefinitionBoundTelemetryHandler`, `cfdp_receive`, `packet_counter`,
    `heartbeat_monitor` and `uplink_gateway`.
  - `uplink_gateway` (959 lines, COP-1) is commanding's in substance.
- **No seam for outputs or persistence.** Telemetry storage, semantics and alarms are called directly
  from `PartitionOwner` and `Persistence`.

## 3. What ties Data to the same node (verified unless marked)

1. **Postgres.**
   - 57 tables in `data.*`.
   - 36 foreign keys to `platform.missions`.
   - Reads queries `data.*` directly (`apps/cadence_reads/.../command_request_history/evidence.ex:69`,
     `protocol_anomalies.ex:95`).
   - Every row changeset looks up the mission's organization (`OrganizationScope.put_organization_id`
     → `Platform.Missions.organization_id_for_mission`).
2. **Platform services at runtime.**
   - `EventBus` is an in-process GenServer (`event_bus.ex:1-16`). Control's ScidRoutes and
     DeliveryListeners reconcilers and Reads' fact consumers subscribe to Data facts.
   - `ScopedReadUpdates` is on Phoenix.PubSub.
   - `Jobs`, `ExtensionPorts` (→ root `ExtensionCatalog`), `Drain.draining?` (`runtime.ex:63`),
     `Retention`, `SegmentArchive`, `Observability`.
   - `MissionRuntimeSpec.new` hashes over `ExtensionPorts.registered_algorithms()`
     (`mission_runtime_spec.ex:92`).
3. **Control → Data is synchronous local calls.**
   - Control names `Data.ProcessNamespace` in 7 files.
   - `Commanding.admit` returns an `UplinkAdmission` holding a raw pid
     (`runtime/uplink_admission.ex:3`).
   - Names are node-local `Registry` entries unless `runtime_cluster` is set (then `:global` plus
     `:pg`, `runtime/cluster.ex:18-23,59-80`). That mode is tested only in `dev/otp_cluster/`.
4. **Reads and web inspect Data processes directly** (`Reads.MissionHealthSampler:287`,
   `ContactRuntimeController:14,25`).
5. **The journal is on node-local disk.** Control reclaims journals by directory path
   (`control/contacts/runtime.ex:111-114`).

## 4. Recommendation (adopted in ADR-026)

A shared **Mission runtime** substrate (about 39k lines) that areas plug into. The seam has two kinds
of contribution point:
- **Capability families**, with the registry supplied by the composition, like `ExtensionPorts`.
- **A new output-sink behaviour** that partition results go through: sample storage, observations,
  alarm episodes.

Area code that plugs in:
- **Telemetry:** `Data.Telemetry`, `TelemetryQuery`, `Semantics` store, `DefinitionBoundTelemetryHandler`
  (as a family), `Limits`, `DerivedTelemetry`, `Alarms`.
- **Commanding:** `Data.Commanding`, `UplinkGateway` (as a family), `UplinkSessions`, and the
  send/reconciliation parts of `TransportRecords`.
- **Data connections:** `SourceHealth`, `SourceState`, `SourceWatermarks`.

`Data.Contacts` folds into the substrate as its contact API.

Open questions:
- Alarm episodes opening inside telemetry persistence.
- Whether `Limits`' definition store belongs to Telemetry's authoring role.
- Whether COP-1 is Commanding's or the runtime's protocol.
