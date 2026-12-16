defmodule Cadence.GroundNetwork.Comms.ConfigKinds.SpacecraftRouteSchema do
  @moduledoc """
  The console's edit fields for the `spacecraft_route` kind (DECISIONS #3, ux U79): spacecraft
  (`create_only`), station, optional transport, required `downlink` and `uplink` (`none` or a role;
  the kind maps them to legs), route name and purpose.
  """

  alias Cadence.Fleet.Spacecraft
  alias Cadence.GroundNetwork.Comms
  alias Cadence.GroundNetwork.GroundStations
  alias Cadence.Platform.ConfigFields, as: F

  @doc "The fields; the choices come from the mission's spacecraft, stations and transports."
  @spec fields(binary(), binary()) :: {:ok, [map()]}
  # A spacecraft's own extra route (DECISIONS #3; lead + ux U79, 11-16). downlink and uplink are
  # required so the create form opens on their defaults (primary / none); the kind maps them to
  # legs. Words are ux's.
  def fields(organization_id, mission_id) do
    stations = GroundStations.list_ground_stations(organization_id, mission_id)
    station_names = Map.new(stations, &{&1.ground_station_id, &1.display_name})

    roles =
      Enum.map(
        [{"none", "Not used"}, {"primary", "Primary"}] ++
          [{"candidate", "Candidate"}, {"contributing", "Contributing"}],
        fn {value, label} -> %{value: value, label: label} end
      )

    {:ok,
     [
       "spacecraft_id"
       |> F.schema_field("Spacecraft", :enum,
         required: true,
         enum:
           organization_id
           |> Spacecraft.list_spacecraft(mission_id)
           |> Enum.map(&%{value: &1.spacecraft_id, label: &1.display_name})
       )
       |> Map.put(:create_only, true),
       F.schema_field("ground_station_id", "Station", :enum,
         required: true,
         enum: Enum.map(stations, &%{value: &1.ground_station_id, label: station_label(&1)})
       ),
       F.schema_field("transport_id", "Transport", :enum,
         enum:
           organization_id
           |> Comms.list_transports(mission_id)
           |> Enum.reject(&is_nil(&1.ground_station_id))
           |> Enum.map(
             &%{
               value: &1.transport_id,
               label: "#{&1.display_name} · #{station_names[&1.ground_station_id]}"
             }
           ),
         help: "Leave empty to use the station's transport for each direction."
       ),
       F.schema_field("downlink", "Downlink", :enum,
         required: true,
         enum: roles,
         default: "primary"
       ),
       F.schema_field("uplink", "Uplink", :enum, required: true, enum: roles, default: "none"),
       F.schema_field("display_name", "Route name", :string,
         range: %{max: 200},
         help:
           "Leave empty for “{station} · {spacecraft}”. You can use {station}, {spacecraft} " <>
             "and {scid}."
       ),
       F.schema_field("purpose_label", "Purpose", :string,
         range: %{max: 200},
         help: "Shown with the route, e.g. Anomaly recovery."
       )
     ]}
  end

  defp station_label(%{code: code, display_name: name}) when is_binary(code) and code != "",
    do: "#{name} · #{code}"

  defp station_label(station), do: station.display_name
end
