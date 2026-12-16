import Config

# The organization audit builds its entries on every read in tests (the bound is tested on its own).
config :cadence_reads, organization_audit_ttl_ms: 0

# ... and reads the whole history again (an overlap of ten years): tests insert rows at any time.
config :cadence_reads, organization_audit_overlap_ms: 315_360_000_000

# Ports and composition values a layer below reads but Reads implements (DEC-SP-4): this app's
# tests name Reads' own modules. The layers below set their own doubles and values first; the
# root's config names the real catalog after this one.

# The runtime plug-ins the Mission runtime runs with (Cadence.MissionRuntime.Engine.Contracts.Plugin), in
# sink order: this layer's tests run a real runtime, so they name the same list as the root's config.
config :cadence_mission_runtime, :runtime_plugins, [
  Cadence.MissionRuntime.Capabilities.BuiltIns,
  Cadence.Telemetry.Storage.Runtime.Plugin,
  Cadence.DataConnections.SourceWatermarks.Runtime.Plugin,
  Cadence.Telemetry.Semantics.Runtime.Plugin,
  Cadence.Commanding.Uplink.Runtime.Plugin
]

# The module that answers the runtime activity dashboard's command outcome columns
# (Cadence.MissionRuntime.RuntimeObservables.Contracts.RuntimeActivityOutcomes), as the root composes it.
config :cadence_mission_runtime,
       :runtime_activity_outcomes,
       Cadence.Commanding.CommandObservables.RuntimeActivityOutcomes

# What other areas add to a pass, as the root composes it (apps/cadence/config/config.exs).
config :cadence_contacts,
  pass_contributions: [
    Cadence.Commanding.PassUplink.Contribution,
    Cadence.ContactPlanning.PassBooking
  ]

# The attention sources, their actors and the directory, as the root composes them
# (apps/cadence/config/config.exs): this app's tests drive them through Cadence.Attention.Issues.
config :cadence_attention,
  attention_sources: [
    Cadence.Contacts.PassResolutionAttention,
    Cadence.Commanding.UplinkBlockedAttention,
    Cadence.Contacts.PassReleaseAttention,
    Cadence.Contacts.ContactSettlementAttention,
    Cadence.Contacts.ContactStartAttention,
    Cadence.Contacts.MissionRuntimeAttention,
    Cadence.Fleet.ActivationApplyAttention,
    Cadence.Contacts.ProviderChangeAttention,
    Cadence.Contacts.IngressBackpressureAttention,
    Cadence.Contacts.ArchiveQuarantineAttention,
    Cadence.Contacts.JobOutcomeUnknownAttention,
    Cadence.Contacts.ListenerRefusalAttention,
    Cadence.Commanding.ExpiredGroupAttention,
    Cadence.ContactPlanning.PlanCoverageAttention,
    Cadence.Contacts.ScidMismatchAttention,
    Cadence.Fleet.WithdrawnApprovalAttention,
    Cadence.GroundNetwork.ProviderEphemerisAttention,
    Cadence.Contacts.ProviderArchiveAttention,
    Cadence.Telemetry.RelayRefusalAttention,
    Cadence.Telemetry.AlarmEpisodes.QueueSource,
    Cadence.Workspace.FleetStatus.QueueSource,
    Cadence.Telemetry.MonitoredParameters.QueueSource,
    Cadence.Commanding.Commands.QueueSource,
    Cadence.Workspace.Readiness.QueueSource,
    Cadence.Fleet.ChangeSetViewer.QueueSource,
    Cadence.Contacts.ContactStations.QueueSource
  ],
  attention_actors: [
    Cadence.Contacts.Settlement.AttentionActions,
    Cadence.Contacts.Execution.RuntimeAttentionActions,
    Cadence.Commanding.CommandGroups.AttentionActions
  ],
  attention_directory: Cadence.Workspace.FleetStatus.Members

# The Workspace area owns the logical sources, so Reads' tests resolve them from the real adapter
# policy; the Mission runtime's registries sit behind the same double.
config :cadence_platform, :extension_ports, Cadence.Workspace.TestPorts

# The operational event vocabularies the layers and areas below Reads register, with the dashboards'
# (Cadence.Platform.OperationalEvents.Contracts.Vocabulary): a list is replaced, not merged.
config :cadence_platform,
  operational_event_vocabularies: [
    Cadence.MissionRuntime.Engine.Contracts.OperationalEvents,
    Cadence.MissionRuntime.Engine.Contracts.ManagedOperationalEvents,
    Cadence.DataConnections.SourceState.Contracts.SourceStateEvents,
    Cadence.Workspace.DashboardDefinitions.Contracts.OperationalEvents,
    Cadence.MissionRuntime.Engine.Contracts.ObservableOperationalEvents,
    Cadence.Fleet.ActivationGenerations.Contracts.OperationalEvents,
    Cadence.Models.Catalog.Contracts.OperationalEvents,
    Cadence.Contacts.Schedule.Contracts.OperationalEvents,
    Cadence.DataConnections.DataSources.Contracts.OperationalEvents,
    Cadence.GroundNetwork.ProviderAudit.Contracts.OperationalEvents,
    Cadence.Telemetry.Limits.Contracts.OperationalEvents,
    Cadence.Telemetry.Storage.Contracts.OperationalEvents
  ]
