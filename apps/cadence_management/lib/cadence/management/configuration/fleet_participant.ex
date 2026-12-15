defmodule Cadence.Management.Configuration.FleetParticipant do
  @moduledoc """
  Fleet's own part in a configuration apply
  (`Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant`): the kinds of the entities
  it owns (source endpoints, spacecraft, profiles, overrides) and the three derived HOLD checks it
  words (catalog, switch and handled APIDs). The other areas' kinds come from their own
  participants.
  """

  @behaviour Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant

  @impl true
  def key, do: :fleet

  @impl true
  def config_kinds do
    [
      {Cadence.Management.SourceEndpoints.ConfigKind, :entity},
      {Cadence.Management.Spacecraft.ConfigKinds.Spacecraft, :entity},
      {Cadence.Management.Spacecraft.ConfigKinds.SpacecraftProfile, :entity},
      {Cadence.Management.Spacecraft.ConfigKinds.SpacecraftOverride, :entity},
      # App configuration through change sets (DECISIONS #77): derived telemetry points. Listed here
      # because Control may not name a Management feature's kind; S1c re-homes it with telemetry.
      {Cadence.Management.Governance.DerivedTelemetryKind, :entity},
      # Derived: catalog compatibility HOLDs when spacecraft move to another catalog (#36/#65).
      {Cadence.Management.Spacecraft.ConfigKinds.CatalogCompatibility, :holds},
      # Derived: commanding and telemetry switch HOLDs (L22).
      {Cadence.Management.Spacecraft.ConfigKinds.SwitchCompatibility, :holds},
      # Derived: handled APIDs HOLDs (L22).
      {Cadence.Management.Spacecraft.ConfigKinds.ApidCompatibility, :holds}
    ]
  end
end
