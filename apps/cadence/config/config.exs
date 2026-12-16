import Config

# The layers' own configuration (ADR-021 section 5: a dependency's config is not loaded, so every
# project that runs a layer imports it through this chain). A file can be imported once per load
# (DEC-AM-2): Platform's config comes first, then each layer's own `layer.exs`, which never imports
# the layer below. Management and Data are siblings, Control sits on both and Reads on all three, so this file imports all four. A layer's own
# `config.exs` is Platform's config plus its `layer.exs`.
import_config "../../cadence_platform/config/config.exs"
import_config "../../cadence_mission_runtime/config/layer.exs"
import_config "../../cadence_data/config/layer.exs"
import_config "../../cadence_models/config/layer.exs"
import_config "../../cadence_fleet/config/layer.exs"
import_config "../../cadence_data_connections/config/layer.exs"
import_config "../../cadence_ground_network/config/layer.exs"
import_config "../../cadence_contacts/config/layer.exs"
import_config "../../cadence_contact_planning/config/layer.exs"
import_config "../../cadence_telemetry/config/layer.exs"
import_config "../../cadence_commanding/config/layer.exs"
import_config "../../cadence_workspace/config/layer.exs"
import_config "../../cadence_management/config/layer.exs"
import_config "../../cadence_control/config/layer.exs"

# Composition (the root's config): the values a lower layer reads through a documented port
# (DEC-SP-4, `Inversion (DEC-SP-4): config <app>, :<key>` in the port's moduledoc) but whose
# implementation lives in a higher layer. Only this file names those modules; a lower layer's own
# test config names a test double instead.
#
# The Mission runtime's plug-ins (Cadence.MissionRuntime.Engine.Contracts.Plugin): what each area contributes
# to the runtime. The runtime names none of them; this list is the composition, set only here. The
# order is the order the output sinks run in: telemetry storage, source watermarks, semantic
# observations (DEC-S3-4). A root test fails when the line is missing in dev or prod.
config :cadence_mission_runtime, :runtime_plugins, [
  Cadence.MissionRuntime.Capabilities.BuiltIns,
  Cadence.Telemetry.Storage.Runtime.Plugin,
  Cadence.DataConnections.SourceWatermarks.Runtime.Plugin,
  Cadence.Telemetry.Semantics.Runtime.Plugin,
  Cadence.Commanding.Uplink.Runtime.Plugin
]

# Uplink sessions are qualified only by signed provider attestations (#44 D2); without
# provider evidence a session stays blocked (fencing_unproven). The Mission runtime reads it,
# Control owns it.
config :cadence_mission_runtime,
       :uplink_session_policy,
       Cadence.Contacts.UplinkQualification.Session

# The module that answers the runtime activity dashboard's command outcome columns
# (Cadence.MissionRuntime.RuntimeObservables.Contracts.RuntimeActivityOutcomes). Commanding implements it; a deployment without
# Commanding leaves it unset.
config :cadence_mission_runtime,
       :runtime_activity_outcomes,
       Cadence.Commanding.CommandObservables.RuntimeActivityOutcomes

# What the mission reconciler tells when a generation is applied, in order
# (Cadence.Fleet.MissionControl.GenerationObservers): Telemetry retires the alarm rules a generation drops.
config :cadence_fleet, :generation_observers, [Cadence.Telemetry.AlarmActions.GenerationObserver]

# The processes other areas run inside each mission's control tree, in start order
# (Cadence.Fleet.MissionControl.Contracts.MissionProcess): the delivery listeners (Ground network),
# then the contact scheduler (Contacts). Fleet's mission supervisor names neither. A root test
# fails when the line is missing in dev or prod.
config :cadence_fleet, :mission_processes, [
  Cadence.GroundNetwork.DeliveryListeners.MissionProcess,
  Cadence.Contacts.Schedule.MissionProcess
]

# #499: a tightening of a mission's approval setting suspends grants approved by one person
# (Contact planning's `PlanningPolicies.GrantSuspension` implements Fleet's port).
config :cadence_fleet,
  approval_tightening: Cadence.ContactPlanning.PlanningPolicies.GrantSuspension

# The application definitions (Cadence.Fleet.Applications.Contracts.DefinitionSource) and inputs
# (Cadence.Fleet.Applications.Contracts.InputSource) Fleet's registry lists: Telemetry's decommutation
# application and its packet bindings.
config :cadence_fleet,
  application_definitions: [Cadence.Telemetry.TelemetryDecom],
  application_input_sources: [Cadence.Telemetry.PacketBindingInputs]

# The QuestDB schema a managed QuestDB source is provisioned with
# (Cadence.DataConnections.DataSourceOperations.Contracts.QuestDBSchema): the telemetry store's.
config :cadence_data_connections, :questdb_schema, Cadence.Telemetry.Probes.QuestDBSchema

# Who guards a switch of a platform-wide data binding
# (Cadence.DataConnections.DataSourceWrites.Contracts.SwitchGuard): the Workspace's blast-radius check.
config :cadence_data_connections, :switch_guard, Cadence.Workspace.PlatformBindings

# The application status providers (Cadence.Fleet.ApplicationViews.StatusProvider), by the
# `status_query_id` of the application definition that declares them: Telemetry's decommutation
# status.
config :cadence_fleet,
  application_status_providers: %{
    "cadence.telemetry_decom.status" => Cadence.Telemetry.TelemetryDecomViews.Status
  }

# The withdrawal behind a :withdrawn pin, named by C1 (E2, #546).
config :cadence_models, :withdrawn_decisions, Cadence.Fleet.ModelPromotion.WithdrawnPins
# The extension catalog (the root) the planes and Reads ask for algorithms, adapter policy and
# installed applications, through Cadence.Platform.ExtensionPorts.
config :cadence_platform, :extension_ports, Cadence.ExtensionCatalog

# The planes' operational event vocabularies (Cadence.Platform.OperationalEvents.Contracts.Vocabulary):
# every module that registers event kinds with the store. The store names none of them; this list
# is the composition, set only here. A root test fails when a vocabulary module is missing.
# The order is the order the retention sweeper walks the classes.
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

# What needs an operator (Cadence.Attention.Issues): every area's issue sources (the read side)
# and the actors that perform their operator actions (the write side). Attention names none of
# them; this list is the composition, set only here. A root test fails when a module does not
# implement its behaviour. Platform's directory names spacecraft until the fleet directory (S6).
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

# Who hears a provider booking's late outcome (Cadence.Contacts.Bookings.Contracts.BookingOutcomeListener),
# in this order: Execution cancels the lost booking's contact, then Contact planning moves the plan
# item an uncertain or lost booking belongs to. Bookings names no listener; without this line a lost
# booking leaves its contact open and never reaches its plan. The contact scheduler's reconciler
# (Cadence.Contacts.Schedule.Contracts.Reconciler) is Execution; the scheduler fails loudly without it.
config :cadence_contacts,
  booking_outcome_listeners: [
    Cadence.Contacts.Execution.LostBookingContacts,
    Cadence.ContactPlanning.Planner.BookingOutcomeListener
  ],
  contact_reconciler: Cadence.Contacts.Execution

# Ground network's three listener ports (grant revocation, provider events, mission provider
# archive) are implemented by Contacts, which owns the reservations they touch; the calls fail
# loudly when one is missing.
config :cadence_ground_network,
  grant_revocation_listener: Cadence.Contacts.Bookings.ProviderGrants,
  reservation_listener: Cadence.Contacts.Bookings.ProviderEvents,
  archive_listener: Cadence.Contacts.Execution.ProviderArchiveReservations

# What other areas add to a pass (Cadence.Contacts.PassContributions.Contracts.PassContribution), in order: Commanding's uplink
# readiness and queued commands, then Contact planning's plan and requirement names. Contacts' pass
# read names neither; a deployment without one leaves it out and the fields are absent.
config :cadence_contacts,
  pass_contributions: [
    Cadence.Commanding.PassUplink.Contribution,
    Cadence.ContactPlanning.PassBooking
  ]

# The activation participants (Cadence.Fleet.ActivationParticipants.Contracts.ActivationParticipant),
# in registration order: each lists its change-set kinds (Cadence.Platform.ConfigKind) with a phase
# and takes part in the apply. A list is replaced, not merged, so this one wins over Management's
# own default.
config :cadence_fleet,
  activation_participants: [
    Cadence.GroundNetwork.Comms.ActivationParticipant,
    Cadence.Fleet.ChangeSets.FleetParticipant,
    Cadence.Contacts.Execution.ActivationParticipant,
    Cadence.Commanding.Queue.ActivationParticipant,
    Cadence.Telemetry.Monitoring.ActivationParticipant
  ]

# The root's own key (DEC-AZ-4): the allowlist `Cadence.ExtensionCatalog` serves as the registered
# semantic algorithms. It is empty unless a test or an installation sets it; only the root reads
# it, so it keeps the `:cadence` namespace.
# config :cadence, :semantic_algorithm_implementations, %{}

import_config "#{config_env()}.exs"
