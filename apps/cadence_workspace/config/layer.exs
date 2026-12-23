import Config

# The Workspace area's own configuration. Platform's and the areas below it are imported by
# `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so an area file never
# imports the one below.

# How long the operator's queue keeps a mission's readiness findings when no read-update event
# announces a change (Cadence.Workspace.Readiness.QueueCache).
config :cadence_workspace, readiness_queue_ttl_s: 30

# The Workspace area's durable job handlers, by job type (Cadence.Platform.Jobs.Handler). The root
# merges every app's map in dependency order (Cadence.RootComposition.job_handlers/0).
config :cadence_workspace, :job_handlers, %{
  mission_event_rebuild: {Cadence.Workspace.MissionEvents.Projection, :execute_enqueued_run}
}

# The deployment's source-adapter policy: the four logical sources, their Reads modules and
# Control's probes. The root's catalog reads it (Cadence.ExtensionCatalog).
config :cadence_workspace,
  data_source_adapters: [
    telemetry: [
      version: 1,
      label: "Telemetry",
      description: "Latest and historical spacecraft telemetry.",
      module: Cadence.Workspace.Dashboards.Sources.Telemetry,
      probe_module: Cadence.Telemetry.Probes.Telemetry,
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
      module: Cadence.Workspace.Dashboards.Sources.Limits,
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
      module: Cadence.Workspace.Dashboards.Sources.OperationalObservables,
      default_data_source_capabilities: %{
        constellation_health?: true,
        watermarks?: false
      }
    ],
    events: [
      version: 1,
      label: "Events",
      description: "Mission, contact, source, and data-management events.",
      module: Cadence.Workspace.Dashboards.Sources.Events,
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
  dashboard_source_readiness_policy: [
    policy_id: :default,
    block_source_health: [:unavailable],
    block_freshness: [:fresh]
  ]

# The operational observable kinds, in registration order (the order aggregate products emit their
# frames). Each area owns the kinds for its data and the dashboards source names none of them
# (Cadence.Workspace.Dashboards.Sources.OperationalObservables.Kinds).
config :cadence_workspace, :operational_observable_kinds, [
  Cadence.Telemetry.TelemetryObservables.ConstellationHealth,
  Cadence.Contacts.ContactObservables.ContactPhase,
  Cadence.GroundNetwork.GroundNetworkObservables.Connection,
  Cadence.GroundNetwork.GroundNetworkObservables.AntennaPointing,
  Cadence.GroundNetwork.GroundNetworkObservables.LinkRf,
  Cadence.GroundNetwork.GroundNetworkObservables.TransportBitrate,
  Cadence.Commanding.CommandObservables.CommandQueueDepth,
  Cadence.Telemetry.TelemetryObservables.IngressProcessingLatency,
  Cadence.GroundNetwork.GroundNetworkObservables.TransportExecutionState,
  Cadence.MissionRuntime.RuntimeObservables.RuntimeActivity
]

# The organization audit's sources, in the order the log merges them (a mission's sources in turn,
# then the organization's own). Each lives with the area that owns its records and implements
# Cadence.Contribution.Audit.Source; a deployment without an area leaves its source out. The
# projection reads them in this order (Cadence.Workspace.OrganizationAudit.Sources).
config :cadence_workspace, :organization_audit_sources, [
  Cadence.Fleet.AuditSources.RevisionEvents,
  Cadence.Workspace.OrganizationAudit.SettingsEvents,
  Cadence.Commanding.AuditSources.CommandEvents,
  Cadence.Telemetry.AuditSources.AlarmEvents,
  Cadence.ContactPlanning.AuditSources.PlanEvents,
  Cadence.ContactPlanning.AuditSources.PolicyEvents,
  Cadence.Contacts.AuditSources.ContactEvents,
  Cadence.Fleet.AuditSources.ModelEvents,
  Cadence.DataConnections.AuditSources.DataSourceEvents,
  Cadence.Workspace.OrganizationAudit.DashboardEvents,
  Cadence.Workspace.OrganizationAudit.DashboardConfigEvents,
  Cadence.Workspace.OrganizationAudit.AccessEvents,
  Cadence.GroundNetwork.AuditSources.ProviderAccountEvents,
  Cadence.Workspace.OrganizationAudit.AccountEvents,
  Cadence.Workspace.OrganizationAudit.PlatformEvents
]

# The settings sections each area registers (Cadence.Contribution.Settings.SectionSource), in the
# order Cadence.Workspace.Settings lists them: governance, pass review, then the unlisted
# configuration section.
config :cadence_workspace, :settings_sections, [
  Cadence.Fleet.ActivationPolicy.SettingsSections,
  Cadence.Contacts.PassReviewSettings.SettingsSections,
  Cadence.Fleet.ConfigurationSettings.SettingsSections
]

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() == :test, do: import_config("test.exs")
