defmodule Cadence.Control.Configuration.FleetDelta do
  @moduledoc """
  Builds the `Cadence.Management.ActivationParticipants.Contracts.FleetDelta` the activation participants
  read: which spacecraft an apply (or its preview) moves, and why. Fleet's own knowledge of the
  running entries, the effective catalog and the switches goes in; a participant never reads it.

  The managed source endpoints of every moved spacecraft are read once for the whole delta, and
  only when a participant can need them (a catalog change or commanding turned off).
  """

  alias Cadence.Control.Configuration.Switches
  alias Cadence.Management.ActivationParticipants.Contracts.FleetDelta
  alias Cadence.Management.SourceEndpoints

  @doc """
  The delta of `catalog` changes (`%{id => %{from, to}}`) and `switches` (`Switches.targets/2`)
  over `spacecraft` (`%{id => Spacecraft.t()}`) and the running `entries`.
  """
  @spec build(String.t(), String.t(), map(), map(), map(), :preview | :apply) :: FleetDelta.t()
  def build(org, mission_id, spacecraft, entries, {catalog, switches}, mode) do
    ids = (Map.keys(catalog) ++ Map.keys(switches)) |> Enum.uniq() |> Enum.sort()
    endpoints = endpoints(org, mission_id, ids, catalog, switches)

    %FleetDelta{
      mode: mode,
      spacecraft:
        for id <- ids,
            sc = Map.get(spacecraft, id) do
          change(sc, entries[id], Map.get(catalog, id), Map.get(switches, id, %{}), endpoints[id])
        end
    }
  end

  defp change(sc, entry, catalog, switches, endpoints) do
    running = Switches.running(entry)
    from = (entry || %{})["catalog_revision_id"]

    %{
      spacecraft_id: sc.spacecraft_id,
      display_name: sc.display_name,
      scid: sc.scid,
      source_endpoint_ids: endpoints || [],
      before: %{
        catalog_revision_id: from,
        commanding_enabled: running["commanding_enabled"],
        telemetry_enabled: running["telemetry_enabled"]
      },
      after: %{
        catalog_revision_id: catalog || from,
        commanding_enabled:
          Map.get(switches, "commanding_enabled", running["commanding_enabled"]),
        telemetry_enabled: Map.get(switches, "telemetry_enabled", running["telemetry_enabled"])
      },
      reasons: reasons(catalog, switches)
    }
  end

  defp reasons(catalog, switches) do
    List.flatten([
      if(catalog, do: [:catalog_changed], else: []),
      switch_reason(switches["commanding_enabled"], :commanding_on, :commanding_off),
      switch_reason(switches["telemetry_enabled"], :telemetry_on, :telemetry_off)
    ])
  end

  defp switch_reason(true, on, _off), do: [on]
  defp switch_reason(false, _on, off), do: [off]
  defp switch_reason(_unchanged, _on, _off), do: []

  # `%{spacecraft_id => [source_endpoint_id]}`, one read, only when an endpoint-reading
  # participant has something to look at.
  defp endpoints(org, mission_id, ids, catalog, switches) do
    wanted =
      Enum.filter(
        ids,
        &(Map.has_key?(catalog, &1) or switches[&1]["commanding_enabled"] == false)
      )

    if wanted == [] do
      %{}
    else
      wanted = MapSet.new(wanted)

      org
      |> SourceEndpoints.list_source_endpoints(mission_id)
      |> Enum.filter(&MapSet.member?(wanted, &1.spacecraft_id))
      |> Enum.group_by(& &1.spacecraft_id, & &1.source_endpoint_id)
    end
  end
end
