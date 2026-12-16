defmodule Cadence.GroundNetwork.GroundStations.ConfigKinds.GroundStationSchema do
  @moduledoc """
  The console's edit fields for the `ground_station` kind: name, code, provider (options from the
  mission's ground-network providers), region, the #890 location and elevation mask as numbers, and
  `metadata` (`type: :json`, an object, default `{}`; comms parity 4). Same field shape as
  `Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType.Schema`.
  """

  alias Cadence.GroundNetwork.ProviderSetup
  alias Cadence.Platform.ConfigFields, as: F

  @doc "The fields; `provider`'s options come from the mission's providers."
  @spec fields(binary(), binary()) :: {:ok, [map()]}
  def fields(organization_id, mission_id) do
    providers =
      organization_id
      |> ProviderSetup.list_providers(mission_id)
      |> Enum.map(&%{value: &1.display_name, label: &1.display_name})

    {:ok,
     [
       F.schema_field("display_name", "Name", :string,
         required: true,
         range: %{min: 1, max: 200}
       ),
       # ux U25: optional while none is stored (the console marks it required once set).
       F.schema_field("code", "Code", :string,
         required: false,
         range: %{min: 2, max: 8},
         help: "2–8 capital letters or digits, unique in the mission (e.g. SVB)."
       )
       |> Map.put(:pattern, "^[A-Z0-9]{2,8}$"),
       if(providers == [],
         do: F.schema_field("provider", "Provider", :string, range: %{max: 200}),
         else: F.schema_field("provider", "Provider", :enum, enum: providers)
       ),
       F.schema_field("region", "Region", :string, range: %{max: 200}),
       # #890: the mission's own location and mask for pass prediction (WGS84 geodetic).
       F.schema_field("latitude_deg", "Latitude", :number,
         unit: "°",
         range: %{min: -90, max: 90},
         help: "North is positive. Leave empty to use the location the provider reports."
       ),
       F.schema_field("longitude_deg", "Longitude", :number,
         unit: "°",
         range: %{min: -180, max: 180},
         help: "East is positive."
       ),
       F.schema_field("height_m", "Height", :number,
         unit: "m",
         range: %{min: -1000, max: 10_000},
         help: "Above the WGS84 ellipsoid. 0 m when left empty."
       ),
       F.schema_field("elevation_mask_deg", "Elevation mask", :number,
         unit: "°",
         range: %{min: 0, max: 89.9},
         default: 5.0,
         help: "Passes are predicted above this elevation."
       ),
       # Comms parity (4): legacy comms could edit station metadata. `:json` is an object only,
       # default {} (the console reads it as of 5040bd149; the kind already checks it's a map).
       F.schema_field("metadata", "Metadata", :json, default: %{})
     ]}
  end
end
