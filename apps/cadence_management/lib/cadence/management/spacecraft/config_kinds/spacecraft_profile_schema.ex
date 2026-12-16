defmodule Cadence.Management.Spacecraft.ConfigKinds.SpacecraftProfileSchema do
  @moduledoc """
  The console's edit fields for the `spacecraft_profile` kind (fe-setup, New profile): the name plus
  the profile sections of `Cadence.Management.SpacecraftTypes.Contracts.SpacecraftType.Schema`
  (framing, catalog), each field carrying its `section`; routing rules, applications and metadata
  have their own editors. The catalog field offers the mission's catalog revisions.
  """

  alias Cadence.Management.Catalog
  alias Cadence.Management.Catalog.Contracts.Revision
  alias Cadence.Management.SpacecraftTypes.Contracts.SpacecraftType.Schema, as: ProfileSchema
  alias Cadence.Platform.ConfigFields, as: F

  # A profile can't be framed without both transfer frames.
  @profile_required ~w(downlink_protocol uplink_protocol)

  @doc "The fields."
  @spec fields(binary(), binary()) :: {:ok, [map()]}
  def fields(organization_id, mission_id) do
    choices =
      organization_id
      |> Catalog.list_revisions(mission_id)
      |> Enum.map(&%{value: &1.catalog_revision_id, label: Revision.label(&1)})

    name =
      "display_name"
      |> F.schema_field("Name", :string, required: true, range: %{min: 1, max: 200})
      |> Map.put(:section, "profile")

    {:ok, [name | Enum.flat_map(ProfileSchema.sections(), &profile_section(&1, choices))]}
  end

  defp profile_section(section, catalog_choices) do
    Enum.map(section.fields, fn schema_field ->
      enum =
        if schema_field.path == "catalog_revision_id" and catalog_choices != [],
          do: catalog_choices,
          else: schema_field.enum

      schema_field.path
      |> F.schema_field(schema_field.label, schema_field.type,
        unit: schema_field.unit,
        enum: enum,
        range: schema_field.range,
        default: schema_field.default,
        required: schema_field.path in @profile_required,
        help: schema_field.help
      )
      |> Map.put(:section, Atom.to_string(section.key))
    end)
  end
end
