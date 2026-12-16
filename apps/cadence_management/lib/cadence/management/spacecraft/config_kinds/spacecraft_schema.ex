defmodule Cadence.Management.Spacecraft.ConfigKinds.SpacecraftSchema do
  @moduledoc """
  The console's edit fields for the `spacecraft` kind (L17/L22): identity (`section: "identity"`) plus
  the commanding and telemetry switches (`section: "switches"`, help is ux's U40). Profile choices are
  the mission's shared profiles; a version left empty means the profile's latest.
  """

  alias Cadence.Management.SpacecraftTypes
  alias Cadence.Platform.ConfigFields, as: F

  @synthetic_profile "spacecraft_configuration_profile_"

  @commanding_help "Lets operators request and release commands to this spacecraft. Turning " <>
                     "it off cancels commands still waiting to be sent when the change is " <>
                     "applied."

  @telemetry_help "Cadence decodes this spacecraft's telemetry into live values, alarms and " <>
                    "history. Turning it off means no new live values, alarms or history " <>
                    "until it's turned on again."

  @doc "The fields."
  @spec fields(binary(), binary()) :: {:ok, [map()]}
  def fields(organization_id, mission_id) do
    profiles =
      organization_id
      |> SpacecraftTypes.list_spacecraft_types(mission_id)
      |> Enum.reject(&String.starts_with?(&1.spacecraft_type_id, @synthetic_profile))
      |> Enum.map(&%{value: &1.spacecraft_type_id, label: &1.display_name})

    identity = [
      F.schema_field("display_name", "Name", :string, required: true, range: %{min: 1, max: 200}),
      F.schema_field("scid", "SCID", :integer,
        range: %{min: 0, max: 1023},
        help: "The spacecraft ID its frames carry, unique in the mission."
      ),
      F.schema_field("spacecraft_type_id", "Profile", :enum, enum: profiles),
      F.schema_field("spacecraft_type_version", "Profile version", :integer,
        range: %{min: 1, max: 1_000_000},
        help: "Leave empty for the profile's latest version."
      )
    ]

    switches = [
      F.schema_field("commanding_enabled", "Commanding", :boolean, help: @commanding_help),
      F.schema_field("telemetry_enabled", "Telemetry", :boolean, help: @telemetry_help)
    ]

    {:ok,
     Enum.map(identity, &Map.put(&1, :section, "identity")) ++
       Enum.map(switches, &Map.put(&1, :section, "switches"))}
  end
end
