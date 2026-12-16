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
  # The activation participants (Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant) list
  # the mission change-set kinds (Cadence.Platform.ConfigKind), see docs/apogee/domain/change-sets.md.
  # Management's own; the root's config adds the other layers' participants.
  activation_participants: [
    Cadence.Management.Comms.ActivationParticipant,
    Cadence.Management.Configuration.FleetParticipant
  ],
  # Spacecraft archive listeners (Cadence.Management.Spacecraft.Contracts.ArchiveListener): ground network
  # recomputes the predicted passes of archived spacecraft.
  spacecraft_archive_listeners: [Cadence.Management.PassPredictionJobs.SpacecraftArchiveListener],
  # Application definitions (Cadence.Management.Applications.Contracts.DefinitionSource): the telemetry
  # decommutation application is Telemetry's.
  application_definitions: [Cadence.Management.TelemetryDecom],
  # The settings sections each area registers (Cadence.Management.Applications.Contracts.SettingsSectionSource), in
  # the order Settings lists them: governance, pass review, then the unlisted configuration section.
  settings_sections: [
    Cadence.Management.ActivationPolicy.SettingsSections,
    Cadence.Management.PassReviewSettings.SettingsSections,
    Cadence.Management.ConfigurationSettings.SettingsSections
  ],
  # Application inputs (Cadence.Management.Applications.Contracts.InputSource): the packet bindings are Telemetry's.
  application_input_sources: [Cadence.Management.PacketBindingInputs],
  # Catalog revision lookup for profile/override catalog changes (#36/#65), configured so the
  # spacecraft kinds have no compile-time edge to the catalog context.
  catalog_revisions: Cadence.Management.Catalog,
  # A catalog revision's APIDs, for profile/override handled_apids (L22), configured likewise.
  catalog_apids: Cadence.Management.CatalogApids,
  # D3's composition pin rules (#544) for the profile and override kinds, configured likewise.
  composition_pins: Cadence.Management.MissionModels.CompositionPin

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() == :test, do: import_config("test.exs")
