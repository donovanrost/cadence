import Config

config :opentelemetry, traces_exporter: :none

# Composition (the root's config): the values a lower layer reads through a documented port
# (DEC-SP-4, `Inversion (DEC-SP-4): config :cadence, :<key>` in the port's moduledoc) but whose
# implementation lives in a higher layer. Only this file names those modules; a lower layer's own
# test config names a test double instead.
#
# Uplink sessions are qualified only by signed provider attestations (#44 D2); without
# provider evidence a session stays blocked (fencing_unproven). Data reads it, Control owns it.
config :cadence, :uplink_session_policy, Cadence.Control.UplinkQualification.Session
# Provider ephemeris pairs: one statement over several features' tables, so Reads owns it
# (Cadence.Control.Ephemeris.Contracts.Pairs).
config :cadence, :ephemeris_pairs, Cadence.Reads.Ephemeris.Pairs
# The delivery listener's generations check: one statement over four management features' tables,
# owned by Reads (ProviderDeliveryCredentials.Contracts.Generations).
config :cadence, :provider_delivery_generations, Cadence.Reads.ProviderDeliveryGenerations
# #499: a tightening of a mission's approval setting suspends grants approved by one person.
config :cadence, :approval_tightening, Cadence.Management.PlanningPolicies.GrantSuspension
# Which spacecraft have had traffic, for the archive HOLD (#49/#50).
config :cadence, :spacecraft_traffic, Cadence.Control.Configuration.SpacecraftTraffic
# Which other missions of the organization fly a SCID through a shared provider account, for
# the same-SCID HOLD (ux U81 §1).
config :cadence, :scid_sharing, Cadence.Control.Configuration.ScidSharing
# What still uses a transport or ground station, for the archive refusal (ux U82).
config :cadence, :config_users, Cadence.Control.Configuration.ConfigUsers
# The withdrawal behind a :withdrawn pin, named by C1 (E2, #546).
config :cadence, :withdrawn_decisions, Cadence.Control.ModelPromotion.WithdrawnPins
# The mission's catalog points for the derived_telemetry kind's checks (#77), so governance has no
# compile-time edge to projections.
config :cadence, :derived_point_catalog, Cadence.Reads.PointCatalog
# The extension catalog (the root) the planes and Reads ask for algorithms, adapter policy and
# installed applications, through Cadence.Platform.ExtensionPorts.
config :cadence, :extension_ports, Cadence.ExtensionCatalog

# The durable job handlers, by job type (Cadence.Platform.Jobs.Handler). Each layer declares its
# own; the root merges them in dependency order (Cadence.RootComposition.job_handlers/0).
config :cadence, :management_job_handlers, %{
  catalog_import_run: {Cadence.Management.Catalog, :execute_enqueued_run}
}

config :cadence, :data_job_handlers, %{
  telemetry_latest_value_rebuild: {Cadence.Data.Telemetry.LatestValues, :execute_enqueued_run},
  derived_telemetry_evaluation: {Cadence.Data.DerivedTelemetry, :execute_enqueued_run},
  derived_telemetry_latest_value_rebuild:
    {Cadence.Data.DerivedTelemetry.LatestValues, :execute_enqueued_run},
  telemetry_limit_evaluation: {Cadence.Data.Limits, :execute_enqueued_run},
  telemetry_latest_limit_state_refresh:
    {Cadence.Data.Limits.LatestStates, :execute_enqueued_refresh_run},
  telemetry_latest_limit_state_rebuild: {Cadence.Data.Limits.LatestStates, :execute_enqueued_run}
}

config :cadence, :control_job_handlers, %{
  contact_schedule_operation:
    {Cadence.Control.Contacts.ScheduleOperations, :execute_enqueued_run},
  replay_telemetry_scope: {Cadence.Control.Replay, :execute_enqueued_run},
  managed_questdb_provisioning:
    {Cadence.Control.DataSources.ManagedQuestDBProvisioningJobs, :execute_enqueued_run},
  tsdb_backend_lifecycle:
    {Cadence.Control.DataSources.TSDBBackendLifecycleJobs, :execute_enqueued_run},
  pass_prediction: {Cadence.Control.PassPrediction, :execute_enqueued_run},
  ephemeris_upload: {Cadence.Control.Providers.EphemerisUploads, :execute_enqueued_run}
}

config :cadence, :reads_job_handlers, %{
  mission_event_rebuild: {Cadence.Reads.MissionEvents.Projection, :execute_enqueued_run}
}

config :logger, :default_formatter,
  metadata: [
    :request_id,
    :otel_trace_id,
    :otel_span_id,
    :cadence_event,
    :mission_id,
    :partition_id,
    :generation,
    :duration_ms,
    :status,
    :spacecraft_id,
    :source_endpoint_id,
    :realized_contact_id,
    :path_id,
    :provider_binding_id,
    :journal_stream_id,
    :transport_session_id,
    :previous_transport_session_id,
    :error_class
  ]

# os_mon runs for disksup only: the ingress journal reads its own disk on demand
# (Cadence.Data.IngressJournal.Volume, ux U66). No cpu/mem/os supervisors; its periodic check is
# hourly and its almost-full alarm threshold is 100 %, so it never raises alarms of its own.
config :os_mon,
  start_cpu_sup: false,
  start_memsup: false,
  start_os_sup: false,
  start_disksup: true,
  disk_space_check_interval: 60,
  disk_almost_full_threshold: 1.0

config :cadence, Cadence.Platform.Repo, telemetry_prefix: [:cadence, :repo]

config :cadence,
  activation_governance: [approval_required: true],
  # Mission change-set kinds (Cadence.Platform.ConfigKind), see docs/apogee/domain/change-sets.md.
  configuration_kinds: [
    Cadence.Management.GroundStations.ConfigKinds.GroundStation,
    # Composition: provider-managed transports cross Ground Networks and Comms (comms parity 2).
    Cadence.Management.Comms.ConfigKinds.Transport,
    Cadence.Management.SourceEndpoints.ConfigKind,
    Cadence.Management.Spacecraft.ConfigKinds.Spacecraft,
    Cadence.Management.Spacecraft.ConfigKinds.SpacecraftProfile,
    Cadence.Management.Spacecraft.ConfigKinds.SpacecraftOverride,
    # App configuration through change sets (DECISIONS #77): derived telemetry points.
    Cadence.Management.Governance.DerivedTelemetryKind,
    # ... and limit definitions (DECISIONS #77, stage 2).
    Cadence.Control.Configuration.LimitDefinitionKind,
    # The monitoring lane (ADR-020 P3, #451): a mission's limits and alarm rules.
    Cadence.Control.Configuration.MonitoringPolicyKind,
    # A spacecraft's own extra routes (DECISIONS #3 per-spacecraft overrides; profile-routing.md §2.2).
    Cadence.Management.Comms.ConfigKinds.SpacecraftRoute,
    # Derived: re-materializes profile routes after the ops above (finalize/3).
    Cadence.Management.Comms.ConfigKinds.SpacecraftRoutes,
    # Derived: framing compatibility HOLDs when the profile becomes framing authority.
    Cadence.Management.Comms.ConfigKinds.FramingCompatibility,
    # Derived: catalog compatibility HOLDs when spacecraft move to another catalog (#36/#65).
    Cadence.Management.Spacecraft.ConfigKinds.CatalogCompatibility,
    # Derived: commanding and telemetry switch HOLDs (L22).
    Cadence.Management.Spacecraft.ConfigKinds.SwitchCompatibility,
    # Derived: handled APIDs HOLDs (L22).
    Cadence.Management.Spacecraft.ConfigKinds.ApidCompatibility
  ],
  # Catalog revision lookup for profile/override catalog changes (#36/#65), configured so the
  # spacecraft kinds have no compile-time edge to the catalog context.
  catalog_revisions: Cadence.Management.Catalog,
  # A catalog revision's APIDs, for profile/override handled_apids (L22), configured likewise.
  catalog_apids: Cadence.Management.CatalogApids,
  # D3's composition pin rules (#544) for the profile and override kinds, configured likewise.
  composition_pins: Cadence.Management.MissionModels.CompositionPin,
  # Builds runtime activations for profile-framed change-set applies (DECISIONS #36).
  configuration_generation: Cadence.Control.Configuration.Generation,
  ecto_repos: [Cadence.Platform.Repo],
  start_background_jobs: true,
  background_jobs: [
    safety_poll_interval_ms: 60_000,
    max_concurrency: 4
  ],
  # On by default (DECISIONS #95): received bytes are journaled before processing. The off path
  # stays supported and tested (the :ingest_journal_matrix tag, CADENCE_TEST_INGRESS_JOURNAL=off).
  ingress_journal: [
    enabled?: true,
    base_path: Path.expand("../../../var/ingress_journal", __DIR__),
    max_bytes: 8 * 1_024 * 1_024 * 1_024,
    segment_bytes: 256 * 1_024 * 1_024,
    capture_record_bytes: 256 * 1_024,
    processing_max_batch_entries: 8,
    processing_max_batch_bytes: 2 * 1_024 * 1_024,
    durability: :sync,
    checkpoint_interval_ms: 250,
    consumers: [:processing, :archive]
  ],
  ingress_archive: [
    module: Cadence.Data.IngressArchive.FileSystem,
    base_path: Path.expand("../../../var/ingress_archive", __DIR__),
    flush_interval_ms: 250,
    flush_count: 100
  ],
  ingress_archive_consumer: [
    required_completion: :durable,
    max_batch_entries: 128,
    max_batch_bytes: 8 * 1_024 * 1_024,
    max_dwell_ms: 25,
    retry_initial_ms: 50,
    retry_max_ms: 5_000
  ],
  protocol_record_archive: [
    module: Cadence.Data.Protocol.RecordArchive.FileSystem,
    base_path: Path.expand("../../../var/protocol_record_archive", __DIR__),
    flush_interval_ms: 250,
    flush_count: 250
  ],
  # The planes' operational event vocabularies (Cadence.Platform.OperationalEvents.Contracts.Vocabulary):
  # every module that registers event kinds with the store. The store names none of them; this list
  # is the composition. A test fails when a vocabulary module is missing here.
  # The order is the order the retention sweeper walks the classes.
  operational_event_vocabularies: [
    Cadence.Data.Runtime.Contracts.OperationalEvents,
    Cadence.Data.Runtime.Contracts.ManagedOperationalEvents,
    Cadence.Data.SourceState.Contracts.SourceStateEvents,
    Cadence.Management.Dashboards.Contracts.OperationalEvents,
    Cadence.Data.Runtime.Contracts.ObservableOperationalEvents,
    Cadence.Control.ActivationGenerations.Contracts.OperationalEvents,
    Cadence.Management.Catalog.Contracts.OperationalEvents,
    Cadence.Control.Contacts.Contracts.OperationalEvents,
    Cadence.Management.DataSources.Contracts.OperationalEvents,
    Cadence.Management.ProviderAudit.Contracts.OperationalEvents,
    Cadence.Data.Limits.Contracts.OperationalEvents,
    Cadence.Data.Telemetry.Contracts.OperationalEvents
  ],

  # Retention for the tables nothing else cleans (#694; Cadence.Platform.Retention): chunk size,
  # pause, budget and interval are its defaults; the archives follow the observation retention.
  retention: [enabled?: true],
  telemetry_current_value_store: [module: Cadence.Data.Telemetry.CurrentValueStore.ETS],
  # QuestDB day-partition retention (#693; Cadence.Data.Telemetry.Storage.QuestDB.Retention): partitions
  # wholly older than `retention_days` are dropped. One platform setting: the table is shared.
  telemetry_observation_retention: [enabled?: true, retention_days: 30],
  telemetry_storage: [
    writer: Cadence.Data.Telemetry.Storage.Writers.QuestDB,
    realm: :flight,
    data_source_id: "managed_questdb_primary",
    binding_id: "default_flight_telemetry"
  ],
  telemetry_history_store: [
    module: Cadence.Data.Telemetry.HistoryStore.QuestDB,
    realm: :flight,
    data_source_id: "managed_questdb_primary"
  ],
  data_sources: [
    persisted?: true,
    bootstrap_defaults?: true
  ],
  data_source_adapters: [
    telemetry: [
      version: 1,
      label: "Telemetry",
      description: "Latest and historical spacecraft telemetry.",
      module: Cadence.Reads.Dashboards.Sources.Telemetry,
      probe_module: Cadence.Control.DataSources.Probes.Telemetry,
      default_data_source_capabilities: %{
        latest?: true,
        range_scan?: true,
        bounded_history?: true,
        watermarks?: true,
        native_decimation?: false
      }
    ],
    limits: [
      version: 1,
      label: "Limits",
      description: "Current and historical telemetry limit state.",
      module: Cadence.Reads.Dashboards.Sources.Limits,
      default_data_source_capabilities: %{
        latest_state?: true,
        event_history?: true,
        definition_intervals?: true,
        watermarks?: true
      }
    ],
    operational_observables: [
      version: 1,
      label: "Operational observables",
      description: "Cadence operational state and metric projections.",
      module: Cadence.Reads.Dashboards.Sources.OperationalObservables,
      default_data_source_capabilities: %{
        constellation_health?: true,
        watermarks?: false
      }
    ],
    events: [
      version: 1,
      label: "Events",
      description: "Mission, contact, source, and data-management events.",
      module: Cadence.Reads.Dashboards.Sources.Events,
      default_data_source_capabilities: %{
        contact_intervals?: true,
        mission_timeline?: true,
        source_health_transitions?: true,
        source_watermark_events?: true,
        source_capability_postures?: true,
        telemetry_revision_decisions?: true,
        watermarks?: false
      }
    ]
  ],
  dashboard_source_circuit_breaker: [
    enabled?: true,
    failure_threshold: 3,
    backoff_ms: 30_000
  ],
  dashboard_source_execution: [
    max_concurrency: 4,
    timeout_ms: 5_000
  ],
  data_source_health_events: [
    enabled?: true,
    freshness: [
      default_max_age_ms: 300_000,
      managed_tsdb: [questdb: 60_000],
      byo_tsdb: [questdb: 300_000],
      projection: [postgres_projection: 300_000]
    ]
  ],
  dashboard_source_readiness_policy: [
    policy_id: :default,
    block_source_health: [:unavailable],
    block_freshness: [:fresh]
  ],
  data_source_probe_scheduler: [
    enabled?: true,
    interval_ms: 60_000,
    max_concurrency: 4,
    probe_timeout_ms: 5_000
  ],
  data_source_watermark_events: [
    enabled?: true
  ],
  contact_scheduler: [enabled: true, safety_poll_interval_ms: 60_000],
  contact_scheduler_global_safety: [enabled: false, safety_poll_interval_ms: 300_000],
  provider_reservation_reconciler: [
    enabled: true,
    safety_poll_interval_ms: 5_000,
    max_concurrency: 4
  ],
  command_dispatcher: [
    enabled: true,
    safety_poll_interval_ms: 60_000,
    lane_safety_poll_interval_ms: 60_000
  ],
  environment_admin: [enabled: false],
  command_verifier_scheduler: [enabled: true, safety_poll_interval_ms: 60_000],
  generators: [timestamp_type: :utc_datetime_usec]

import_config "#{config_env()}.exs"
