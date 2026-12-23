defmodule Cadence.Workspace.ProfileDetail do
  @moduledoc """
  One spacecraft profile for the Setup detail view: header, schema-driven
  sections with current values (`Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType.Schema`), inherit
  counts and version history. Callers authorize first.

  Profile-level routing rules and per-spacecraft overrides come from
  `Cadence.Workspace.ProfileRouting` (DECISIONS #3). `routing_model` is `:profile`
  when the profile has rules, else `:per_spacecraft` (legacy per-spacecraft
  rules not yet lifted onto the profile).
  """

  alias Cadence.Fleet.CatalogRollout
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.SpacecraftTypes
  alias Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType
  alias Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType.Schema
  alias Cadence.Models.Catalog
  alias Cadence.Models.Catalog.Contracts.Revision
  alias Cadence.Models.CatalogCompositions
  alias Cadence.Workspace.ProfileRouting

  @spec load(binary(), binary(), binary()) :: {:ok, map()} | {:error, :spacecraft_type_not_found}
  def load(organization_id, mission_id, profile_id) do
    case SpacecraftTypes.fetch_spacecraft_type(
           organization_id,
           mission_id,
           profile_id
         ) do
      {:ok, %SpacecraftType{} = profile} ->
        {:ok, build(input(organization_id, mission_id, profile))}

      _missing ->
        {:error, :spacecraft_type_not_found}
    end
  end

  @doc """
  One page of the profile's overrides with the composition behind each catalog override
  (`ProfileRouting.overrides_page/4`). Callers authorize first.
  """
  @spec overrides_page(binary(), binary(), binary(), keyword()) ::
          {:ok, %{overrides: [map()], total: non_neg_integer(), next_cursor: binary() | nil}}
          | {:error, :spacecraft_type_not_found | :invalid_cursor}
  def overrides_page(organization_id, mission_id, profile_id, opts \\ []) do
    with {:ok, %SpacecraftType{} = profile} <-
           SpacecraftTypes.fetch_spacecraft_type(organization_id, mission_id, profile_id),
         {:ok, page} <- ProfileRouting.overrides_page(organization_id, mission_id, profile, opts) do
      compositions =
        CatalogCompositions.load(
          organization_id,
          mission_id,
          CatalogCompositions.override_ids(page.overrides)
        )

      {:ok,
       %{
         page
         | overrides:
             Enum.map(page.overrides, &CatalogCompositions.put_override(&1, compositions))
       }}
    else
      {:error, :invalid_cursor} = error -> error
      _missing -> {:error, :spacecraft_type_not_found}
    end
  end

  defp input(organization_id, mission_id, profile) do
    revisions = Catalog.list_revisions(organization_id, mission_id)

    override_counts =
      Spacecraft.profile_override_counts(organization_id, mission_id, profile.spacecraft_type_id)

    %{
      profile: profile,
      versions:
        SpacecraftTypes.list_spacecraft_type_version_history(
          organization_id,
          mission_id,
          profile.spacecraft_type_id
        ),
      version_counts:
        Spacecraft.fleet_summary(organization_id, mission_id).profile_version_counts,
      rules: ProfileRouting.rules(organization_id, mission_id, profile),
      override_counts: override_counts,
      extra_routes: ProfileRouting.extra_routes(organization_id, mission_id, profile),
      catalog_choices: Enum.map(revisions, &catalog_choice/1),
      revision_numbers: Map.new(revisions, &{&1.catalog_revision_id, &1.revision_number}),
      # D2 (#543): the profile's catalog revision's composition (the overrides' are read with
      # their page, `overrides_page/4`).
      compositions:
        CatalogCompositions.by_catalog_revision(organization_id, mission_id, revisions, [
          profile.catalog_revision_id
        ])
    }
  end

  @doc "Pure builder; see `load/3` for the inputs."
  @spec build(map()) :: map()
  def build(%{profile: %SpacecraftType{} = profile} = input) do
    versions = Map.get(input, :versions, [])
    rules = Map.get(input, :rules, [])
    compositions = Map.get(input, :compositions, %{})

    override_counts = Map.get(input, :override_counts, %{})

    pinned =
      input
      |> Map.get(:version_counts, [])
      |> Enum.filter(&(&1.spacecraft_type_id == profile.spacecraft_type_id))

    inherit_count = pinned |> Enum.map(& &1.count) |> Enum.sum()
    pinned_by_version = Map.new(pinned, &{&1.spacecraft_type_version, &1.count})

    %{
      profile: %{
        id: profile.spacecraft_type_id,
        name: profile.display_name,
        version: profile.version,
        # {id, number, label} as the profile list sends it (qa 11-18: the console requires the
        # number; {id} alone made the page unreadable for a profile with a catalog revision).
        catalog_revision:
          CatalogRollout.ref(profile.catalog_revision_id, Map.get(input, :revision_numbers, %{})),
        # D2 (#543): the composition behind that catalog revision, or nil.
        composition: Map.get(compositions, profile.catalog_revision_id),
        protocols: %{
          downlink: enum_value(profile.downlink_protocol),
          uplink: enum_value(profile.uplink_protocol),
          packet: enum_value(profile.packet_protocol)
        },
        last_change: last_change(profile, versions)
      },
      inherit_count: inherit_count,
      on_older_versions:
        pinned
        |> Enum.filter(&(&1.spacecraft_type_version < profile.version))
        |> Enum.map(& &1.count)
        |> Enum.sum(),
      override_count: override_counts |> Map.values() |> Enum.sum(),
      sections: sections(profile, override_counts, Map.get(input, :catalog_choices)),
      applications: profile.applications || %{},
      rules: rules,
      # ux U79: each spacecraft's own extra routes, beside the field overrides.
      extra_routes: Map.get(input, :extra_routes, []),
      routing_model: if(rules == [], do: :per_spacecraft, else: :profile),
      # ux: "12 spacecraft on v5".
      versions:
        Enum.map(versions, fn version ->
          %{
            version: version.version,
            created_at: version.created_at,
            actor: nil,
            spacecraft_count: Map.get(pinned_by_version, version.version, 0)
          }
        end)
    }
  end

  defp sections(profile, override_counts, catalog_choices) do
    counts =
      Enum.reduce(override_counts, %{}, fn {path, count}, acc ->
        Map.update(acc, path |> to_string() |> String.replace("/", "."), count, &(&1 + count))
      end)

    Enum.map(Schema.sections(), fn section ->
      %{
        key: section.key,
        label: section.label,
        fields:
          Enum.map(section.fields, fn field ->
            field
            |> with_choices(catalog_choices)
            |> Map.put(:value, Schema.value(profile, field.path))
            |> Map.put(:overridden_by, Map.get(counts, field.path, 0))
          end)
      }
    end)
  end

  # fe-setup: the catalog field offers the mission's catalog revisions, newest first, so the
  # form renders a select. Without any, the field keeps no enum.
  defp with_choices(%{path: "catalog_revision_id"} = field, [_ | _] = choices),
    do: Map.put(field, :enum, choices)

  defp with_choices(field, _choices), do: field

  defp catalog_choice(revision),
    do: %{value: revision.catalog_revision_id, label: Revision.label(revision)}

  defp last_change(profile, versions) do
    case Enum.find(versions, &(&1.version == profile.version)) do
      nil -> nil
      version -> %{version: version.version, revision: nil, at: version.created_at, actor: nil}
    end
  end

  defp enum_value(nil), do: nil

  defp enum_value(value) do
    [option] = Schema.protocol_enum([value])
    option
  end
end
