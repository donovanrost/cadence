defmodule Cadence.Fleet.CatalogRollout do
  @moduledoc """
  Catalog C3 "Roll out to": what staging a catalog revision on each profile would move.

  Every non-archived spacecraft pinned to a profile (at any version) counts in exactly one
  bucket, in this order (domain, #65):
  - `override_pinned`: an override sets its own `catalog_revision_id`, so it keeps it either way;
  - `already_on_revision`: its configured catalog (latest configuration) is the revision;
  - otherwise it is movable.

  `moves_default` is the movable ones on the profile's current version: a plain profile op moves
  only those. `moves_all` is the movable ones at any version: a rollout naming them re-pins them
  to the new profile version. Spacecraft without a profile are never moved (`unprofiled_count`).
  Callers authorize first.
  """

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.SpacecraftAssignments
  alias Cadence.Fleet.SpacecraftTypes
  alias Cadence.Models.Catalog

  @spec load(binary(), binary(), binary()) :: {:ok, map()} | {:error, :catalog_revision_not_found}
  def load(organization_id, mission_id, revision_id) do
    with {:ok, revision} <- Catalog.fetch_revision(organization_id, mission_id, revision_id) do
      {:ok,
       build(%{
         revision_id: revision.catalog_revision_id,
         numbers: revision_numbers(organization_id, mission_id),
         profiles: SpacecraftTypes.list_spacecraft_types(organization_id, mission_id),
         counts:
           SpacecraftAssignments.catalog_rollout_counts(
             organization_id,
             mission_id,
             revision.catalog_revision_id
           ),
         unprofiled_count: Spacecraft.fleet_summary(organization_id, mission_id).missing_profile
       })}
    end
  end

  @doc """
  Pure builder. `numbers`: revision id => number; `counts`: the buckets of the mission's profiled
  spacecraft per profile and pinned version (`SpacecraftAssignments.catalog_rollout_counts/3`:
  `count`, `override_pinned`, `already_on_revision`; the rest of `count` is movable);
  `unprofiled_count`: the active spacecraft without a profile.
  """
  @spec build(map()) :: map()
  def build(%{
        revision_id: target,
        numbers: numbers,
        profiles: profiles,
        counts: counts,
        unprofiled_count: unprofiled
      }) do
    by_profile = Enum.group_by(counts, & &1.spacecraft_type_id)

    %{
      revision: ref(target, numbers),
      profiles:
        Enum.map(profiles, &profile(&1, Map.get(by_profile, &1.spacecraft_type_id, []), numbers)),
      unprofiled_count: unprofiled
    }
  end

  @doc "`{id, number, label}` for a catalog revision id (`label` is \"rev N\"), or nil."
  @spec ref(binary() | nil, %{binary() => pos_integer()}) :: map() | nil
  def ref(nil, _numbers), do: nil

  def ref(id, numbers) do
    number = Map.get(numbers, id)
    %{id: id, number: number, label: number && "rev #{number}"}
  end

  defp profile(profile, rows, numbers) do
    current = Enum.filter(rows, &(&1.spacecraft_type_version == profile.version))
    movable = fn rows -> Enum.sum(for row <- rows, do: movable(row)) end

    %{
      id: profile.spacecraft_type_id,
      name: profile.display_name,
      current_revision: ref(profile.catalog_revision_id, numbers),
      spacecraft_count: total(rows, :count),
      on_current_version: total(current, :count),
      on_older_versions: total(rows, :count) - total(current, :count),
      override_pinned: total(rows, :override_pinned),
      already_on_revision: total(rows, :already_on_revision),
      moves_default: movable.(current),
      moves_all: movable.(rows)
    }
  end

  defp total(rows, key), do: rows |> Enum.map(&Map.fetch!(&1, key)) |> Enum.sum()

  defp movable(row), do: row.count - row.override_pinned - row.already_on_revision

  defp revision_numbers(organization_id, mission_id) do
    organization_id
    |> Catalog.list_revisions(mission_id)
    |> Map.new(&{&1.catalog_revision_id, &1.revision_number})
  end
end
