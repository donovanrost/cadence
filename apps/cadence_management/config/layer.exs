import Config

# The Management layer's own configuration. Platform's is imported by `config.exs` (or the root's):
# a file is imported once per load (DEC-AM-2), so a layer file never imports the layer below.

# The Fleet area's registrations whose implementation is a module of an area above Fleet or still a
# Management-layer module (the area reads them through ports it defines, `config :cadence_fleet`).
# The Ground network's two are the area's own modules now, set here for the projects that run the
# planes and in the root's composition block for the node; each Management-layer one moves to its
# own area's `layer.exs`, or to the root's composition block, when that feature leaves this app. The
# root's `root_config_environments_test` pins them for dev and prod (BUG-X0-1).
config :cadence_fleet,
  # #499: a tightening of a mission's approval setting suspends grants approved by one person.
  approval_tightening: Cadence.ContactPlanning.PlanningPolicies.GrantSuspension,
  # The activation participants (Cadence.Fleet.ActivationParticipants.Contracts.ActivationParticipant)
  # list the mission change-set kinds (Cadence.Platform.ConfigKind), see docs/apogee/domain/change-sets.md.
  # The root's config adds the other layers' participants.
  activation_participants: [
    Cadence.GroundNetwork.Comms.ActivationParticipant,
    Cadence.Fleet.ChangeSets.FleetParticipant
  ],
  # Spacecraft archive listeners (Cadence.Fleet.Spacecraft.Contracts.ArchiveListener): ground network
  # recomputes the predicted passes of archived spacecraft.
  spacecraft_archive_listeners: [
    Cadence.GroundNetwork.PassPredictionJobs.SpacecraftArchiveListener
  ],
  # Application definitions (Cadence.Fleet.Applications.Contracts.DefinitionSource): the telemetry
  # decommutation application is Telemetry's.
  application_definitions: [Cadence.Management.TelemetryDecom],
  # Application inputs (Cadence.Fleet.Applications.Contracts.InputSource): the packet bindings are Telemetry's.
  application_input_sources: [Cadence.Management.PacketBindingInputs]

config :cadence_management,
  # The settings sections each area registers (Cadence.Contribution.Settings.SectionSource), in
  # the order Settings lists them: governance, pass review, then the unlisted configuration section.
  settings_sections: [
    Cadence.Fleet.ActivationPolicy.SettingsSections,
    Cadence.Contacts.PassReviewSettings.SettingsSections,
    Cadence.Fleet.ConfigurationSettings.SettingsSections
  ]

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() == :test, do: import_config("test.exs")
