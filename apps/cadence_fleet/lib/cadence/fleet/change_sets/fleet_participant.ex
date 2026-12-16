defmodule Cadence.Fleet.ChangeSets.FleetParticipant do
  @moduledoc """
  Fleet's own part in a configuration apply
  (`Cadence.Fleet.ActivationParticipants.Contracts.ActivationParticipant`): the kinds of the entities
  it owns (source endpoints, spacecraft, profiles, overrides) and the three derived HOLD checks it
  words (catalog, switch and handled APIDs). The other areas' kinds come from their own
  participants.
  """

  @behaviour Cadence.Fleet.ActivationParticipants.Contracts.ActivationParticipant

  @impl true
  def key, do: :fleet

  @impl true
  def config_kinds do
    [
      {Cadence.Fleet.SourceEndpoints.ConfigKind, :entity},
      {Cadence.Fleet.Spacecraft.ConfigKinds.Spacecraft, :entity},
      {Cadence.Fleet.Spacecraft.ConfigKinds.SpacecraftProfile, :entity},
      {Cadence.Fleet.Spacecraft.ConfigKinds.SpacecraftOverride, :entity},
      # Derived: catalog compatibility HOLDs when spacecraft move to another catalog (#36/#65).
      {Cadence.Fleet.Spacecraft.ConfigKinds.CatalogCompatibility, :holds},
      # Derived: commanding and telemetry switch HOLDs (L22).
      {Cadence.Fleet.Spacecraft.ConfigKinds.SwitchCompatibility, :holds},
      # Derived: handled APIDs HOLDs (L22).
      {Cadence.Fleet.Spacecraft.ConfigKinds.ApidCompatibility, :holds}
    ]
  end
end
