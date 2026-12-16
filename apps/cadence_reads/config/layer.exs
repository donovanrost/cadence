import Config

# The Reads layer's own configuration. Platform's, Data's, Management's and Control's are imported
# by `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so a layer file
# never imports the layer below.

# The Reads layer's durable job handlers, by job type (Cadence.Platform.Jobs.Handler). The root
# merges every layer's map in dependency order (Cadence.RootComposition.job_handlers/0).
config :cadence_reads, :job_handlers, %{
  mission_event_rebuild: {Cadence.Reads.MissionEvents.Projection, :execute_enqueued_run}
}

# The application status providers (Cadence.Reads.Applications.StatusProvider), by the
# `status_query_id` of the application definition that declares them.
config :cadence_reads,
  application_status_providers: %{
    "cadence.telemetry_decom.status" => Cadence.Reads.TelemetryDecom.Status
  }

# The deployment's source-adapter policy: the four logical sources, their Reads modules and
# Control's probes. The root's catalog reads it (Cadence.ExtensionCatalog).
config :cadence_reads,
  data_source_adapters: [
    telemetry: [
      version: 1,
      label: "Telemetry",
      description: "Latest and historical spacecraft telemetry.",
      module: Cadence.Reads.Dashboards.Sources.Telemetry,
      probe_module: Cadence.Control.TelemetryProbes.Telemetry,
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
  data_sources: [
    persisted?: true,
    bootstrap_defaults?: true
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
  dashboard_source_readiness_policy: [
    policy_id: :default,
    block_source_health: [:unavailable],
    block_freshness: [:fresh]
  ]

# The operational observable kinds, in registration order (the order aggregate products emit their
# frames). Each area owns the kinds for its data and the dashboards source names none of them
# (Cadence.Reads.Dashboards.Sources.OperationalObservables.Kinds).
config :cadence_reads, :operational_observable_kinds, [
  Cadence.Reads.TelemetryObservables.ConstellationHealth,
  Cadence.Reads.ContactObservables.ContactPhase,
  Cadence.Reads.GroundNetworkObservables.Connection,
  Cadence.Reads.GroundNetworkObservables.AntennaPointing,
  Cadence.Reads.GroundNetworkObservables.LinkRf,
  Cadence.Reads.GroundNetworkObservables.TransportBitrate,
  Cadence.Reads.CommandObservables.CommandQueueDepth,
  Cadence.Reads.TelemetryObservables.IngressProcessingLatency,
  Cadence.Reads.GroundNetworkObservables.TransportExecutionState,
  Cadence.MissionRuntime.RuntimeObservables.RuntimeActivity
]

# The module that answers the runtime activity dashboard's command outcome columns
# (Cadence.Contribution.RuntimeActivityOutcomes). Commanding implements it; a deployment without
# Commanding leaves it unset.
config :cadence_reads,
       :runtime_activity_outcomes,
       Cadence.Reads.CommandObservables.RuntimeActivityOutcomes

# The organization audit's sources, in the order the log merges them (a mission's sources in turn,
# then the organization's own). Each lives with the area that owns its records and implements
# Cadence.Contribution.Audit.Source; a deployment without an area leaves its source out.
config :cadence_reads, :organization_audit_sources, [
  Cadence.Reads.OrganizationAudit.RevisionEvents,
  Cadence.Reads.OrganizationAudit.SettingsEvents,
  Cadence.Reads.OrganizationAudit.CommandEvents,
  Cadence.Reads.OrganizationAudit.AlarmEvents,
  Cadence.Reads.OrganizationAudit.PlanEvents,
  Cadence.Reads.OrganizationAudit.PolicyEvents,
  Cadence.Reads.OrganizationAudit.ContactEvents,
  Cadence.Reads.OrganizationAudit.ModelEvents,
  Cadence.Reads.OrganizationAudit.DataSourceEvents,
  Cadence.Reads.OrganizationAudit.DashboardEvents,
  Cadence.Reads.OrganizationAudit.DashboardConfigEvents,
  Cadence.Reads.OrganizationAudit.AccessEvents,
  Cadence.Reads.OrganizationAudit.ProviderAccountEvents,
  Cadence.Reads.OrganizationAudit.AccountEvents,
  Cadence.Reads.OrganizationAudit.PlatformEvents
]

# No dev.exs or prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() == :test, do: import_config("test.exs")
