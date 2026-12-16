defmodule Cadence.GroundNetwork.Comms.ActivationParticipant do
  @moduledoc """
  Ground network's part in a configuration apply
  (`Cadence.Fleet.ActivationParticipants.Contracts.ActivationParticipant`): its kinds (stations,
  transports, a spacecraft's routes, the derived routes and the framing compatibility HOLDs).

  It answers `uses/4` for a transport or station (its routes, profile routes and a station's
  transports) and for a SCID (which other missions of the organization share a provider account with
  it).
  """

  @behaviour Cadence.Fleet.ActivationParticipants.Contracts.ActivationParticipant

  alias Cadence.GroundNetwork.Comms.{ConfigUses, ScidSharing}

  @impl true
  def key, do: :ground_network

  @impl true
  def config_kinds do
    [
      {Cadence.GroundNetwork.GroundStations.ConfigKinds.GroundStation, :entity},
      # Composition: provider-managed transports cross Ground Networks and Comms (comms parity 2).
      {Cadence.GroundNetwork.Comms.ConfigKinds.Transport, :entity},
      # A spacecraft's own extra routes (DECISIONS #3 per-spacecraft overrides; profile-routing.md §2.2).
      {Cadence.GroundNetwork.Comms.ConfigKinds.SpacecraftRoute, :entity},
      # Derived: re-materializes profile routes after the ops above (finalize/3).
      {Cadence.GroundNetwork.Comms.ConfigKinds.SpacecraftRoutes, :derived},
      # Derived: framing compatibility HOLDs when the profile becomes framing authority.
      {Cadence.GroundNetwork.Comms.ConfigKinds.FramingCompatibility, :holds}
    ]
  end

  @impl true
  def uses(org, mission, {:transport, ids}, opts),
    do: ConfigUses.transport_uses(org, mission, ids, opts)

  def uses(org, mission, {:ground_station, ids}, opts),
    do: ConfigUses.station_uses(org, mission, ids, opts)

  def uses(org, mission, {:scid, scids}, _opts) do
    org
    |> ScidSharing.shared_many(mission, scids)
    |> Map.new(fn {scid, shared} -> {scid, %{shared: shared}} end)
  end

  def uses(_org, _mission, _subject, _opts), do: %{}
end
