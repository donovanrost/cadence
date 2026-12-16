import Config

# The fleet read asks the durable history store every time in tests (the cache is tested on its own).
config :cadence_reads, durable_receipts_ttl_ms: 0

# The organization audit builds its entries on every read in tests (the bound is tested on its own).
config :cadence_reads, organization_audit_ttl_ms: 0

# ... and reads the whole history again (an overlap of ten years): tests insert rows at any time.
config :cadence_reads, organization_audit_overlap_ms: 315_360_000_000

config :cadence_reads, data_sources: [persisted?: false, bootstrap_defaults?: false]

config :cadence_reads, dashboard_source_circuit_breaker: [enabled?: false]

# Ports and composition values a layer below reads but Reads implements (DEC-SP-4): this app's
# tests name Reads' own modules. The layers below set their own doubles and values first; the
# root's config names the real catalog after this one.
config :cadence_management, :derived_point_catalog, Cadence.Reads.PointCatalog
config :cadence_control, :ephemeris_pairs, Cadence.Reads.Ephemeris.Pairs

# The runtime plug-ins the Mission runtime runs with (Cadence.MissionRuntime.Engine.Contracts.Plugin), in
# sink order: this layer's tests run a real runtime, so they name the same list as the root's config.
config :cadence_mission_runtime, :runtime_plugins, [
  Cadence.MissionRuntime.Capabilities.BuiltIns,
  Cadence.Data.Telemetry.Runtime.Plugin,
  Cadence.DataConnections.SourceWatermarks.Runtime.Plugin,
  Cadence.Data.Semantics.Runtime.Plugin,
  Cadence.Data.Commanding.Runtime.Plugin
]

# The module that answers the runtime activity dashboard's command outcome columns
# (Cadence.MissionRuntime.RuntimeObservables.Contracts.RuntimeActivityOutcomes), as the root composes it.
config :cadence_mission_runtime,
       :runtime_activity_outcomes,
       Cadence.Reads.CommandObservables.RuntimeActivityOutcomes

# What other areas add to a pass, as the root composes it (apps/cadence/config/config.exs).
config :cadence_reads,
  pass_contributions: [Cadence.Reads.PassUplink.Contribution, Cadence.Reads.PassBooking]

# The attention sources, their actors and the directory, as the root composes them
# (apps/cadence/config/config.exs): this app's tests drive them through Cadence.Attention.Issues.
config :cadence_attention,
  attention_sources: [
    Cadence.Reads.PassResolutionAttention,
    Cadence.Reads.UplinkBlockedAttention,
    Cadence.Reads.PassReleaseAttention,
    Cadence.Reads.ContactSettlementAttention,
    Cadence.Reads.ContactStartAttention,
    Cadence.Reads.MissionRuntimeAttention,
    Cadence.Fleet.ActivationApplyAttention,
    Cadence.Reads.ProviderChangeAttention,
    Cadence.Reads.IngressBackpressureAttention,
    Cadence.Reads.ArchiveQuarantineAttention,
    Cadence.Reads.JobOutcomeUnknownAttention,
    Cadence.Reads.ListenerRefusalAttention,
    Cadence.Reads.ExpiredGroupAttention,
    Cadence.Reads.PlanCoverageAttention,
    Cadence.Reads.ScidMismatchAttention,
    Cadence.Fleet.WithdrawnApprovalAttention,
    Cadence.Reads.ProviderEphemerisAttention,
    Cadence.Reads.ProviderArchiveAttention,
    Cadence.Reads.RelayRefusalAttention,
    Cadence.Reads.AlarmEpisodes.QueueSource,
    Cadence.Reads.FleetStatus.QueueSource,
    Cadence.Reads.MonitoredParameters.QueueSource,
    Cadence.Reads.Commands.QueueSource,
    Cadence.Reads.Readiness.QueueSource,
    Cadence.Fleet.ChangeSetViewer.QueueSource,
    Cadence.Reads.ContactStations.QueueSource
  ],
  attention_actors: [
    Cadence.Control.Settlement.AttentionActions,
    Cadence.Control.Execution.RuntimeAttentionActions,
    Cadence.Control.CommandGroups.AttentionActions
  ],
  attention_directory: Cadence.Reads.FleetStatus.Members

config :cadence_management,
       :provider_delivery_generations,
       Cadence.Reads.ProviderDeliveryGenerations

# Reads owns the logical sources, so its tests resolve them from the real adapter policy; Data's
# registries sit behind the same double.
config :cadence_platform, :extension_ports, Cadence.Reads.TestPorts
