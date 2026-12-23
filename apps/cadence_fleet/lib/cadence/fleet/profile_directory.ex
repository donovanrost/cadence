defmodule Cadence.Fleet.ProfileDirectory do
  @moduledoc """
  The Setup profiles list: each active spacecraft profile at its latest
  version, with how many spacecraft pin it and how many of those pin an older
  version, how many per-spacecraft overrides it has (as the detail's `override_count`) and its
  `last_change` (as the detail's). Callers authorize first.
  """

  alias Cadence.Fleet.CatalogRollout
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.SpacecraftTypes
  alias Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType
  alias Cadence.Models.Catalog
  alias Cadence.Models.CatalogCompositions

  @protocol_labels %{
    tm: "CCSDS TM",
    aos: "CCSDS AOS",
    uslp: "CCSDS USLP",
    tc: "CCSDS TC",
    space_packet: "CCSDS Space Packet"
  }

  @doc "Display label for a protocol enum value."
  @spec protocol_label(atom() | nil) :: binary() | nil
  def protocol_label(nil), do: nil
  def protocol_label(value), do: Map.get(@protocol_labels, value, to_string(value))

  @doc "`[%{value, label}]` options for a protocol field."
  @spec protocol_options(:downlink | :uplink | :packet) :: [map()]
  def protocol_options(:downlink), do: options(SpacecraftType.downlink_protocols())
  def protocol_options(:uplink), do: options(SpacecraftType.uplink_protocols())
  def protocol_options(:packet), do: options(SpacecraftType.packet_protocols())

  @spec load(binary(), binary()) :: [map()]
  def load(organization_id, mission_id) do
    profiles = SpacecraftTypes.list_spacecraft_types(organization_id, mission_id)
    revisions = Catalog.list_revisions(organization_id, mission_id)

    build(
      profiles,
      Spacecraft.fleet_summary(organization_id, mission_id).profile_version_counts,
      Map.new(revisions, &{&1.catalog_revision_id, &1.revision_number}),
      %{
        override_counts: Spacecraft.override_counts_by_profile(organization_id, mission_id),
        version_times: SpacecraftTypes.latest_version_times(organization_id, mission_id),
        compositions:
          CatalogCompositions.by_catalog_revision(
            organization_id,
            mission_id,
            revisions,
            Enum.map(profiles, & &1.catalog_revision_id)
          )
      }
    )
  end

  @doc """
  Pure builder over latest profile versions, per-(profile, version) spacecraft counts, catalog
  revision numbers (id => number) and `extras`: `override_counts` (profile id => count),
  `version_times` (`{profile id, version}` => when that version was made) and `compositions`
  (catalog revision id => its composition, D2 #543).
  """
  @spec build([SpacecraftType.t()], [map()], %{binary() => pos_integer()}, map()) :: [map()]
  def build(profiles, version_counts, revision_numbers \\ %{}, extras \\ %{}) do
    override_counts = Map.get(extras, :override_counts, %{})
    version_times = Map.get(extras, :version_times, %{})
    compositions = Map.get(extras, :compositions, %{})
    counts = Enum.group_by(version_counts, & &1.spacecraft_type_id)

    Enum.map(profiles, fn %SpacecraftType{} = profile ->
      pinned = Map.get(counts, profile.spacecraft_type_id, [])

      %{
        id: profile.spacecraft_type_id,
        name: profile.display_name,
        version: profile.version,
        downlink_protocol: enum(profile.downlink_protocol),
        uplink_protocol: enum(profile.uplink_protocol),
        packet_protocol: enum(profile.packet_protocol),
        catalog_revision: CatalogRollout.ref(profile.catalog_revision_id, revision_numbers),
        composition: Map.get(compositions, profile.catalog_revision_id),
        spacecraft_count: pinned |> Enum.map(& &1.count) |> Enum.sum(),
        spacecraft_on_older_versions:
          pinned
          |> Enum.filter(&(&1.spacecraft_type_version < profile.version))
          |> Enum.map(& &1.count)
          |> Enum.sum(),
        override_count: Map.get(override_counts, profile.spacecraft_type_id, 0),
        last_change:
          last_change(
            profile,
            Map.get(version_times, {profile.spacecraft_type_id, profile.version})
          )
      }
    end)
  end

  # The detail's shape (ProfileDetail): which version and when; no revision or actor yet.
  defp last_change(_profile, nil), do: nil

  defp last_change(profile, at),
    do: %{version: profile.version, revision: nil, at: at, actor: nil}

  defp enum(nil), do: nil
  defp enum(value), do: %{value: to_string(value), label: protocol_label(value)}

  defp options(values), do: Enum.map(values, &enum/1)
end
