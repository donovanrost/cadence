defmodule Cadence.Management.Comms.ActivationParticipant do
  @moduledoc """
  Ground network's part in a configuration apply
  (`Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant`): its kinds (stations,
  transports, a spacecraft's routes, the derived routes and the framing compatibility HOLDs).

  S1b adds what is still read through the `:config_users` and `:scid_sharing` ports (what uses a
  transport or station, which missions share a SCID).
  """

  @behaviour Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant

  @impl true
  def key, do: :ground_network

  @impl true
  def config_kinds do
    [
      {Cadence.Management.GroundStations.ConfigKinds.GroundStation, :entity},
      # Composition: provider-managed transports cross Ground Networks and Comms (comms parity 2).
      {Cadence.Management.Comms.ConfigKinds.Transport, :entity},
      # A spacecraft's own extra routes (DECISIONS #3 per-spacecraft overrides; profile-routing.md §2.2).
      {Cadence.Management.Comms.ConfigKinds.SpacecraftRoute, :entity},
      # Derived: re-materializes profile routes after the ops above (finalize/3).
      {Cadence.Management.Comms.ConfigKinds.SpacecraftRoutes, :derived},
      # Derived: framing compatibility HOLDs when the profile becomes framing authority.
      {Cadence.Management.Comms.ConfigKinds.FramingCompatibility, :holds}
    ]
  end
end
