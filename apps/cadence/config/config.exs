import Config

# The layers' own configuration (ADR-021 section 5: a dependency's config is not loaded, so every
# project that runs a layer imports it through this chain). A file can be imported once per load
# (DEC-AM-2): Platform's config comes first, then each layer's own `layer.exs`, which never imports
# the layer below. Management and Data are siblings, Control sits on both and Reads on all three, so this file imports all four. A layer's own
# `config.exs` is Platform's config plus its `layer.exs`.
import_config "../../cadence_platform/config/config.exs"
import_config "../../cadence_data/config/layer.exs"
import_config "../../cadence_management/config/layer.exs"
import_config "../../cadence_control/config/layer.exs"
import_config "../../cadence_reads/config/layer.exs"

# Composition (the root's config): the values a lower layer reads through a documented port
# (DEC-SP-4, `Inversion (DEC-SP-4): config <app>, :<key>` in the port's moduledoc) but whose
# implementation lives in a higher layer. Only this file names those modules; a lower layer's own
# test config names a test double instead.
#
# Uplink sessions are qualified only by signed provider attestations (#44 D2); without
# provider evidence a session stays blocked (fencing_unproven). Data reads it, Control owns it.
config :cadence_data, :uplink_session_policy, Cadence.Control.UplinkQualification.Session
# Provider ephemeris pairs: one statement over several features' tables, so Reads owns it
# (Cadence.Control.Ephemeris.Contracts.Pairs).
config :cadence_control, :ephemeris_pairs, Cadence.Reads.Ephemeris.Pairs
# The delivery listener's generations check: one statement over four management features' tables,
# owned by Reads (ProviderDeliveryCredentials.Contracts.Generations).
config :cadence_management,
       :provider_delivery_generations,
       Cadence.Reads.ProviderDeliveryGenerations

# Which spacecraft have had traffic, for the archive HOLD (#49/#50).
config :cadence_management, :spacecraft_traffic, Cadence.Control.Configuration.SpacecraftTraffic
# Which other missions of the organization fly a SCID through a shared provider account, for
# the same-SCID HOLD (ux U81 §1).
config :cadence_management, :scid_sharing, Cadence.Control.Configuration.ScidSharing
# What still uses a transport or ground station, for the archive refusal (ux U82).
config :cadence_management, :config_users, Cadence.Control.Configuration.ConfigUsers
# The withdrawal behind a :withdrawn pin, named by C1 (E2, #546).
config :cadence_management, :withdrawn_decisions, Cadence.Control.ModelPromotion.WithdrawnPins
# The mission's catalog points for the derived_telemetry kind's checks (#77), so governance has no
# compile-time edge to projections.
config :cadence_platform, :derived_point_catalog, Cadence.Reads.PointCatalog
# The extension catalog (the root) the planes and Reads ask for algorithms, adapter policy and
# installed applications, through Cadence.Platform.ExtensionPorts.
config :cadence_platform, :extension_ports, Cadence.ExtensionCatalog

# The planes' operational event vocabularies (Cadence.Platform.OperationalEvents.Contracts.Vocabulary):
# every module that registers event kinds with the store. The store names none of them; this list
# is the composition, set only here. A root test fails when a vocabulary module is missing.
# The order is the order the retention sweeper walks the classes.
config :cadence_platform,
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
  ]

# What needs an operator (Cadence.Platform.Attention): every area's issue sources (the read side)
# and the actors that perform their operator actions (the write side). Attention names none of
# them; this list is the composition, set only here. A root test fails when a module does not
# implement its behaviour. Platform's directory names spacecraft until the fleet directory (S6).
config :cadence_platform,
  attention_sources: [
    Cadence.Reads.PassResolutionAttention,
    Cadence.Reads.UplinkBlockedAttention,
    Cadence.Reads.PassReleaseAttention,
    Cadence.Reads.ContactSettlementAttention,
    Cadence.Reads.ContactStartAttention,
    Cadence.Reads.MissionRuntimeAttention,
    Cadence.Reads.ActivationApplyAttention,
    Cadence.Reads.ProviderChangeAttention,
    Cadence.Reads.IngressBackpressureAttention,
    Cadence.Reads.ArchiveQuarantineAttention,
    Cadence.Reads.JobOutcomeUnknownAttention,
    Cadence.Reads.ListenerRefusalAttention,
    Cadence.Reads.ExpiredGroupAttention,
    Cadence.Reads.PlanCoverageAttention,
    Cadence.Reads.ScidMismatchAttention,
    Cadence.Reads.WithdrawnApprovalAttention,
    Cadence.Reads.ProviderEphemerisAttention,
    Cadence.Reads.ProviderArchiveAttention,
    Cadence.Reads.RelayRefusalAttention
  ],
  attention_actors: [
    Cadence.Control.Contacts.AttentionActions,
    Cadence.Control.Contacts.RuntimeAttentionActions,
    Cadence.Control.CommandGroups.AttentionActions
  ],
  attention_directory: Cadence.Reads.AttentionDirectory

# The full list of mission change-set kinds in application order (Cadence.Platform.ConfigKind):
# Management's own kinds with Control's two (limit definitions, monitoring policy) among them. A
# list is replaced, not merged, so this one wins over Management's own default.
config :cadence_management,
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
  # Builds runtime activations for profile-framed change-set applies (DECISIONS #36).
  configuration_generation: Cadence.Control.Configuration.Generation

# The root's own key (DEC-AZ-4): the allowlist `Cadence.ExtensionCatalog` serves as the registered
# semantic algorithms. It is empty unless a test or an installation sets it; only the root reads
# it, so it keeps the `:cadence` namespace.
# config :cadence, :semantic_algorithm_implementations, %{}

import_config "#{config_env()}.exs"
