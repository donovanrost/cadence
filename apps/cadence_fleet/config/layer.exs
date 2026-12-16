import Config

# The Fleet area's own configuration. Platform's is imported by `config.exs` (or the root's): a
# file is imported once per load (DEC-AM-2), so an area file never imports the one below.

config :cadence_fleet,
  activation_governance: [approval_required: true],
  # The activation participants (Cadence.Fleet.ActivationParticipants.Contracts.ActivationParticipant)
  # list the mission change-set kinds (Cadence.Platform.ConfigKind), see
  # docs/apogee/domain/change-sets.md. This is the area's own; the other areas' participants are
  # added in the root's composition block (and, until their features leave the plane apps, in
  # Management's `layer.exs`).
  activation_participants: [Cadence.Fleet.ChangeSets.FleetParticipant]

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() == :test, do: import_config("test.exs")
