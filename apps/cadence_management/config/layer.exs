import Config

# The Management layer's own configuration. Platform's is imported by `config.exs` (or the root's):
# a file is imported once per load (DEC-AM-2), so a layer file never imports the layer below.

# The Management layer's durable job handlers, by job type (Cadence.Platform.Jobs.Handler). The
# root merges every layer's map in dependency order (Cadence.RootComposition.job_handlers/0).
config :cadence_management, :job_handlers, %{
  catalog_import_run: {Cadence.Management.Catalog, :execute_enqueued_run}
}

config :cadence_management,
  activation_governance: [approval_required: true],
  # #499: a tightening of a mission's approval setting suspends grants approved by one person.
  approval_tightening: Cadence.Management.PlanningPolicies.GrantSuspension,
  # Mission change-set kinds (Cadence.Platform.ConfigKind), see docs/apogee/domain/change-sets.md.
  # Management's own; the root's config names the full list, with Control's two kinds among them.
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
  composition_pins: Cadence.Management.MissionModels.CompositionPin

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
