defmodule Cadence.Fleet.MissionCountsTest do
  @moduledoc """
  QA-2104: the counts of the Setup landing screens (profiles, catalog, rollout) are grouped
  statements, and they equal what the old code made by loading the fleet and counting in Elixir.
  Each test builds a mission, asks the SQL count, and compares it with that Elixir count computed
  here from the same rows (the oracle is the old algorithm).
  """
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.CatalogRollout
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Fleet.Spacecraft.SpacecraftStore.Overrides
  alias Cadence.Fleet.SpacecraftAssignments
  alias Cadence.Fleet.SpacecraftDrafts
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Missions.Contracts.Mission
  alias Cadence.Platform.Organizations
  alias Cadence.Platform.Organizations.Contracts.Organization

  setup do
    {:ok, org} =
      Organizations.persist_organization(
        Organization.new(%{
          display_name: "Acme",
          slug: "acme-#{System.unique_integer([:positive])}"
        })
      )

    {:ok, mission} =
      Missions.persist_mission(
        Mission.new(%{
          organization_id: org.organization_id,
          slug: "m-#{System.unique_integer([:positive])}",
          display_name: "Mission One"
        })
      )

    %{org: org.organization_id, mission: mission}
  end

  defp craft(c, name, profile, version) do
    {:ok, craft} =
      SpacecraftStore.persist_spacecraft(
        c.org,
        Spacecraft.new(%{
          mission_id: c.mission.mission_id,
          display_name: name,
          spacecraft_type_id: profile,
          spacecraft_type_version: version
        })
      )

    craft
  end

  defp saved(c, craft, catalog) do
    document = %{"catalog_revision_id" => catalog}
    row = SpacecraftAssignments.new(c.mission, craft.spacecraft_id, 1, document, "test", %{})
    SpacecraftAssignments.append([%{row | application_basis: "basis"}])
  end

  defp override(c, craft, path, value) do
    {:ok, _} =
      Overrides.put(
        c.org,
        c.mission.mission_id,
        craft.spacecraft_id,
        path,
        value
      )
  end

  # A fleet with every bucket: current and older versions, an override-pinned craft (also on the
  # target), one already on the target, movable ones, an archived one, and one without a profile.
  defp fleet(c) do
    a = craft(c, "A cur-move", "p1", 3)
    b = craft(c, "B cur-on", "p1", 3)
    d = craft(c, "D cur-own", "p1", 3)
    e = craft(c, "E old-move", "p1", 2)
    f = craft(c, "F old-own-on", "p1", 1)
    g = craft(c, "G other profile", "p2", 1)
    _loose = craft(c, "H loose", nil, nil)
    gone = craft(c, "I archived", "p1", 3)

    {:ok, _} =
      SpacecraftStore.archive_spacecraft(c.org, c.mission.mission_id, gone.spacecraft_id, %{})

    saved(c, a, "rev-a")
    saved(c, b, "rev-b")
    saved(c, e, "rev-a")
    saved(c, f, "rev-b")
    saved(c, g, "rev-b")
    override(c, d, "catalog_revision_id", "rev-x")
    override(c, f, "catalog_revision_id", "rev-y")
    override(c, f, "frame_parameters.frame_size", 1115)
    override(c, g, "frame_parameters.frame_size", 1115)
    override(c, gone, "frame_parameters.frame_size", 1115)
    :ok
  end

  test "overrides are counted per profile, as listing every craft's overrides did", c do
    fleet(c)
    {org, mission} = {c.org, c.mission.mission_id}

    old =
      org
      |> Spacecraft.list_spacecraft(mission)
      |> Enum.reject(&is_nil(&1.spacecraft_type_id))
      |> Map.new(&{&1.spacecraft_id, &1.spacecraft_type_id})
      |> then(fn profile_of ->
        for {id, paths} <- Spacecraft.list_overrides(org, mission, Map.keys(profile_of)),
            reduce: %{} do
          acc -> Map.update(acc, profile_of[id], map_size(paths), &(&1 + map_size(paths)))
        end
      end)

    assert old == %{"p1" => 3, "p2" => 1}
    assert Spacecraft.override_counts_by_profile(org, mission) == old
  end

  test "the profile's overrides come with their spacecraft's name, for one craft or all", c do
    fleet(c)
    {org, mission} = {c.org, c.mission.mission_id}

    all = Spacecraft.list_profile_overrides(org, mission, "p1")

    assert all |> Enum.map(&{&1.display_name, &1.path}) |> Enum.sort() ==
             [
               {"D cur-own", "catalog_revision_id"},
               {"F old-own-on", "catalog_revision_id"},
               {"F old-own-on", "frame_parameters.frame_size"}
             ]

    assert [%{display_name: "D cur-own", override: %{value: "rev-x"}}] =
             Spacecraft.list_profile_overrides(
               org,
               mission,
               "p1",
               all |> hd() |> then(fn _ -> id_of(c, "D cur-own") end)
             )
  end

  # R95 (QA-2518): the profile's overrides are paged by name, id, path, and counted by path.
  test "the profile's overrides page by name, id and path, and count by path", c do
    fleet(c)
    {org, mission} = {c.org, c.mission.mission_id}
    key = &{&1.display_name, &1.path}

    all = Spacecraft.list_profile_overrides(org, mission, "p1")
    first = Spacecraft.page_profile_overrides(org, mission, "p1", limit: 2)
    assert Enum.map(first, key) == Enum.take(Enum.sort(Enum.map(all, key)), 2)

    last = List.last(first)

    rest =
      Spacecraft.page_profile_overrides(org, mission, "p1",
        limit: 2,
        after: {last.display_name, last.spacecraft_id, last.path}
      )

    assert Enum.sort(Enum.map(first ++ rest, key)) == Enum.sort(Enum.map(all, key))
    assert length(first ++ rest) == 3

    assert Spacecraft.profile_override_counts(org, mission, "p1") ==
             %{"catalog_revision_id" => 2, "frame_parameters.frame_size" => 1}

    assert Spacecraft.profile_override_counts(org, mission, "p1", id_of(c, "F old-own-on")) ==
             %{"catalog_revision_id" => 1, "frame_parameters.frame_size" => 1}
  end

  defp id_of(c, name) do
    c.org
    |> Spacecraft.list_spacecraft(c.mission.mission_id)
    |> Enum.find(&(&1.display_name == name))
    |> Map.fetch!(:spacecraft_id)
  end

  test "catalog usage is counted by revision, as the heads were", c do
    fleet(c)
    {org, mission} = {c.org, c.mission.mission_id}

    old =
      org
      |> SpacecraftDrafts.catalog_usage_entries(mission)
      |> Enum.frequencies_by(& &1.catalog_revision_id)

    assert old == %{"rev-a" => 2, "rev-b" => 3}
    assert SpacecraftDrafts.catalog_usage_counts(org, mission) == old
  end

  test "rollout buckets equal the old Elixir buckets", c do
    fleet(c)
    {org, mission} = {c.org, c.mission.mission_id}
    target = "rev-b"

    # The old algorithm: every craft, its overrides and its head, bucketed in Elixir.
    craft =
      Spacecraft.list_spacecraft(org, mission) |> Enum.reject(&is_nil(&1.spacecraft_type_id))

    overrides = Spacecraft.list_overrides(org, mission, Enum.map(craft, & &1.spacecraft_id))

    configured =
      org
      |> SpacecraftDrafts.catalog_usage_entries(mission)
      |> Map.new(&{&1.spacecraft_id, &1.catalog_revision_id})

    old =
      craft
      |> Enum.group_by(&{&1.spacecraft_type_id, &1.spacecraft_type_version}, fn craft ->
        cond do
          Map.has_key?(Map.get(overrides, craft.spacecraft_id, %{}), "catalog_revision_id") ->
            :override_pinned

          Map.get(configured, craft.spacecraft_id) == target ->
            :already_on_revision

          true ->
            :movable
        end
      end)
      |> Map.new(fn {key, buckets} -> {key, Enum.frequencies(buckets)} end)

    new =
      org
      |> SpacecraftAssignments.catalog_rollout_counts(mission, target)
      |> Map.new(fn r ->
        {{r.spacecraft_type_id, r.spacecraft_type_version},
         %{
           override_pinned: r.override_pinned,
           already_on_revision: r.already_on_revision,
           movable: r.count - r.override_pinned - r.already_on_revision
         }}
      end)

    expected =
      Map.new(old, fn {key, b} ->
        {key,
         %{
           override_pinned: Map.get(b, :override_pinned, 0),
           already_on_revision: Map.get(b, :already_on_revision, 0),
           movable: Map.get(b, :movable, 0)
         }}
      end)

    assert new == expected
    assert expected[{"p1", 3}] == %{override_pinned: 1, already_on_revision: 1, movable: 1}
    assert expected[{"p1", 1}] == %{override_pinned: 1, already_on_revision: 0, movable: 0}

    profile = %{
      spacecraft_type_id: "p1",
      display_name: "P1",
      version: 3,
      catalog_revision_id: "rev-a"
    }

    assert %{unprofiled_count: 1, profiles: [row]} =
             CatalogRollout.build(%{
               revision_id: target,
               numbers: %{},
               profiles: [profile],
               counts: SpacecraftAssignments.catalog_rollout_counts(org, mission, target),
               unprofiled_count: Spacecraft.fleet_summary(org, mission).missing_profile
             })

    assert %{
             spacecraft_count: 5,
             moves_default: 1,
             moves_all: 2,
             override_pinned: 2,
             already_on_revision: 1
           } = row
  end
end
