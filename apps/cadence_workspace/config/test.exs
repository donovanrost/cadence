import Config

# The dispatcher and the verifier scheduler stay down in tests; a test that needs one starts it.
config :cadence_commanding, command_dispatcher: [enabled: false]
config :cadence_commanding, command_verifier_scheduler: [enabled: false]

# In tests the organization audit's entries are always past their bound (the bound is tested on its own).
config :cadence_workspace, organization_audit_ttl_ms: 0

# ... and no build starts on its own: a test builds with `OrganizationAudit.Refresher.refresh_now/1`.
config :cadence_workspace, organization_audit_refresh: :manual

# ... and reads the whole history again (an overlap of ten years): tests insert rows at any time.
config :cadence_workspace, organization_audit_overlap_ms: 315_360_000_000

# A dashboard source that fails does not open the circuit in tests.
config :cadence_workspace, dashboard_source_circuit_breaker: [enabled?: false]

# Ports and composition values a layer reads but a higher area implements (DEC-SP-4): this app's
# tests name test doubles or the modules of the areas below; the Workspace area owns the logical sources, so
# its double answers with the real source-adapter policy. The root's config names the real
# catalog and the full lists after this one.
config :cadence_platform, :extension_ports, Cadence.Workspace.TestPorts

# Who guards a switch of a platform-wide data binding, as the root composes it.
config :cadence_data_connections, :switch_guard, Cadence.Workspace.PlatformBindings

# The runtime plug-ins this app's tests run with (Cadence.MissionRuntime.Engine.Contracts.Plugin), in
# sink order: they run a real runtime, so they name the same list as the root's config.
config :cadence_mission_runtime, :runtime_plugins, [
  Cadence.MissionRuntime.Capabilities.BuiltIns,
  Cadence.Telemetry.Storage.Runtime.Plugin,
  Cadence.DataConnections.SourceWatermarks.Runtime.Plugin,
  Cadence.Telemetry.Semantics.Runtime.Plugin,
  Cadence.Commanding.Uplink.Runtime.Plugin
]

# What the mission reconciler tells when a generation is applied, in order.
config :cadence_fleet, :generation_observers, [Cadence.Telemetry.AlarmActions.GenerationObserver]

# The processes other areas run inside each mission's control tree, in start order.
config :cadence_fleet, :mission_processes, [
  Cadence.GroundNetwork.DeliveryListeners.MissionProcess,
  Cadence.Contacts.Schedule.MissionProcess
]

# The application status providers, by the `status_query_id` of the definition that declares them.
config :cadence_fleet,
  application_status_providers: %{
    "cadence.telemetry_decom.status" => Cadence.Telemetry.TelemetryDecomViews.Status
  }

# The Mission runtime reads the session policy; Contacts implements it.
config :cadence_mission_runtime,
       :uplink_session_policy,
       Cadence.Contacts.UplinkQualification.Session

config :cadence_models, :withdrawn_decisions, Cadence.Fleet.ModelPromotion.WithdrawnPins

# Contacts announces a settled or lost booking to the listeners registered here (Contact planning's
# is the root's alone).
config :cadence_contacts,
  booking_outcome_listeners: [Cadence.Contacts.Execution.LostBookingContacts],
  contact_reconciler: Cadence.Contacts.Execution

# Ground network's three listener ports are implemented by Contacts.
config :cadence_ground_network,
  grant_revocation_listener: Cadence.Contacts.Bookings.ProviderGrants,
  reservation_listener: Cadence.Contacts.Bookings.ProviderEvents,
  archive_listener: Cadence.Contacts.Execution.ProviderArchiveReservations

# What other areas add to a pass: Commanding's uplink readiness and queued commands.
config :cadence_contacts, pass_contributions: [Cadence.Commanding.PassUplink.Contribution]

# The activation participants, in registration order: what takes part in a mission's activation
# as the root composes it, without the areas above.
config :cadence_fleet,
  activation_participants: [
    Cadence.GroundNetwork.Comms.ActivationParticipant,
    Cadence.Fleet.ChangeSets.FleetParticipant,
    Cadence.Contacts.Execution.ActivationParticipant,
    Cadence.Commanding.Queue.ActivationParticipant,
    Cadence.Telemetry.Monitoring.ActivationParticipant
  ]

# The attention sources, their actors and the directory, as the root composes them
# (apps/cadence/config/config.exs): a list is replaced, not merged.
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

# The operational event vocabularies this app's tests register with the store
# (Cadence.Platform.OperationalEvents.Contracts.Vocabulary): the areas below.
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
