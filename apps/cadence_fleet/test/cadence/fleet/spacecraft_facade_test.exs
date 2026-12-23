defmodule Cadence.Fleet.SpacecraftFacadeTest do
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.Directory
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Fleet.SpacecraftMetadata
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Missions.Contracts.Mission
  alias Cadence.Platform.Organizations
  alias Cadence.Platform.Organizations.Contracts.Organization

  defp seed_org_and_mission do
    org =
      Organization.new(%{
        display_name: "Acme",
        slug: "acme-#{System.unique_integer([:positive])}"
      })

    {:ok, org} = Organizations.persist_organization(org)

    mission =
      Mission.new(%{
        organization_id: org.organization_id,
        slug: "m-#{System.unique_integer([:positive])}",
        display_name: "Mission One"
      })

    {:ok, mission} = Missions.persist_mission(mission)
    {org, mission}
  end

  test "persist_spacecraft/2 + fetch_spacecraft/3 round-trip" do
    {org, mission} = seed_org_and_mission()

    spacecraft =
      Spacecraft.new(%{
        mission_id: mission.mission_id,
        display_name: "Sat-1"
      })

    assert {:ok, persisted} =
             SpacecraftStore.persist_spacecraft(org.organization_id, spacecraft)

    assert persisted.organization_id == org.organization_id
    assert persisted.mission_id == mission.mission_id
    assert persisted.display_name == "Sat-1"

    assert {:ok, fetched} =
             SpacecraftStore.fetch_spacecraft(
               org.organization_id,
               mission.mission_id,
               persisted.spacecraft_id
             )

    assert fetched.spacecraft_id == persisted.spacecraft_id
    assert fetched.display_name == "Sat-1"
  end

  test "list_spacecraft/2 returns only spacecraft for the given org + mission" do
    {org_a, mission_a} = seed_org_and_mission()
    {_org_b, mission_b} = seed_org_and_mission()

    {:ok, _} =
      SpacecraftStore.persist_spacecraft(
        org_a.organization_id,
        Spacecraft.new(%{mission_id: mission_a.mission_id, display_name: "A1"})
      )

    {:ok, _} =
      SpacecraftStore.persist_spacecraft(
        org_a.organization_id,
        Spacecraft.new(%{mission_id: mission_a.mission_id, display_name: "A2"})
      )

    {:ok, _} =
      SpacecraftStore.persist_spacecraft(
        mission_b.organization_id,
        Spacecraft.new(%{mission_id: mission_b.mission_id, display_name: "B1"})
      )

    names =
      SpacecraftStore.list_spacecraft(org_a.organization_id, mission_a.mission_id)
      |> Enum.map(& &1.display_name)

    assert Enum.sort(names) == ["A1", "A2"]
  end

  test "fetch_spacecraft/3 returns error for the wrong organization" do
    {org_a, mission_a} = seed_org_and_mission()
    {org_b, _mission_b} = seed_org_and_mission()

    {:ok, persisted} =
      SpacecraftStore.persist_spacecraft(
        org_a.organization_id,
        Spacecraft.new(%{mission_id: mission_a.mission_id, display_name: "Cross-org test"})
      )

    assert {:error, :spacecraft_not_found} =
             SpacecraftStore.fetch_spacecraft(
               org_b.organization_id,
               mission_a.mission_id,
               persisted.spacecraft_id
             )
  end

  test "inactive_ids_among/3 answers with the exceptions; active_excluding_page/4 with the rest, counted and paged" do
    {org, mission} = seed_org_and_mission()
    {other_org, other_mission} = seed_org_and_mission()
    ids = for n <- 1..4, do: "sc-#{n}-#{System.unique_integer([:positive])}"

    for {id, org_id, mission_id} <-
          Enum.map(ids, &{&1, org.organization_id, mission.mission_id}) ++
            [{"foreign", other_org.organization_id, other_mission.mission_id}] do
      {:ok, _} =
        SpacecraftStore.persist_spacecraft(
          org_id,
          Spacecraft.new(%{spacecraft_id: id, mission_id: mission_id, display_name: id})
        )
    end

    [one, two, three, four] = ids

    {:ok, _} =
      SpacecraftStore.archive_spacecraft(org.organization_id, mission.mission_id, two, %{})

    asked = [one, two, "nobody", "foreign"]

    assert Enum.sort(
             Spacecraft.inactive_ids_among(org.organization_id, mission.mission_id, asked)
           ) ==
             Enum.sort([two, "nobody", "foreign"])

    assert Spacecraft.inactive_ids_among(org.organization_id, mission.mission_id, []) == []

    assert %{count: 2, ids: rest} =
             Spacecraft.active_excluding_page(org.organization_id, mission.mission_id, [one], 10)

    assert rest == Enum.sort([three, four])

    assert %{count: 2, ids: [first]} =
             Spacecraft.active_excluding_page(org.organization_id, mission.mission_id, [one], 1)

    assert first == hd(rest)
  end

  test "grouped_by_plane/4 reads each spacecraft's plane as SpacecraftMetadata does, counts and pages" do
    {org, mission} = seed_org_and_mission()
    {other_org, other_mission} = seed_org_and_mission()
    t0 = ~U[2026-12-18 10:00:00.000000Z]

    # {id, metadata, minutes ago}: a whole number, digits in a string, wrong kinds and none.
    crafts = [
      {"a", %{"plane" => 1}, 50},
      {"b", %{"plane" => "1"}, 40},
      {"c", %{"plane" => 1}, 30},
      {"d", %{"plane" => "+2"}, 20},
      {"e", %{"plane" => 2.5}, 10},
      {"f", %{"plane" => "two"}, 60},
      {"g", %{"plane" => true}, 5},
      {"h", %{}, 1}
    ]

    for {id, metadata, _ago} <- crafts do
      {:ok, _} =
        SpacecraftStore.persist_spacecraft(
          org.organization_id,
          Spacecraft.new(%{
            spacecraft_id: id,
            mission_id: mission.mission_id,
            display_name: id,
            metadata: metadata
          })
        )
    end

    # The same ids in another mission have other planes: they do not count.
    {:ok, _} =
      SpacecraftStore.persist_spacecraft(
        other_org.organization_id,
        Spacecraft.new(%{
          spacecraft_id: "x",
          mission_id: other_mission.mission_id,
          display_name: "x",
          metadata: %{"plane" => 9}
        })
      )

    ranked =
      for {id, _metadata, ago} <- crafts, do: {id, DateTime.add(t0, -ago * 60, :second)}

    ranked = ranked ++ [{"nobody", t0}]

    by_plane = fn limit ->
      org.organization_id
      |> Directory.grouped_by_plane(mission.mission_id, ranked, limit)
      |> Map.new(&{&1.plane, &1})
    end

    # What the Elixir rule says of each, so the two cannot drift.
    expected =
      crafts
      |> Enum.group_by(fn {_id, metadata, _ago} ->
        SpacecraftMetadata.integer(metadata, "plane")
      end)
      |> Map.new(fn {plane, members} -> {plane, Enum.map(members, &elem(&1, 0))} end)

    got = by_plane.(10)

    assert Map.keys(got) |> Enum.sort_by(&(&1 || :infinity)) == [1, 2, nil]
    assert got[1].count == 3 and got[1].ids == ["a", "b", "c"]
    assert got[2].count == 1 and got[2].ids == ["d"]

    # Not a whole number, no plane, or not a spacecraft of the mission: no plane. The oldest first.
    assert got[nil].count == 5 and got[nil].ids == ["f", "e", "g", "h", "nobody"]
    assert got[1].since == DateTime.add(t0, -50 * 60, :second)

    for {plane, ids} <- expected,
        plane != nil,
        do: assert(Enum.sort(got[plane].ids) == Enum.sort(ids))

    # A page of two keeps the count and the since of the group.
    paged = by_plane.(2)
    assert paged[1] |> Map.take([:count, :ids]) == %{count: 3, ids: ["a", "b"]}
    assert paged[nil].count == 5 and length(paged[nil].ids) == 2

    assert Directory.grouped_by_plane(org.organization_id, mission.mission_id, [], 10) == []
  end

  test "ids_in_plane/3 finds the active spacecraft of a plane as SpacecraftMetadata reads it" do
    {org, mission} = seed_org_and_mission()
    {other_org, other_mission} = seed_org_and_mission()

    crafts = [
      {"a", %{"plane" => 1}},
      {"b", %{"plane" => "1"}},
      {"c", %{"plane" => 2}},
      {"d", %{"plane" => 2.5}},
      {"e", %{}}
    ]

    for {id, metadata} <- crafts do
      {:ok, _} =
        SpacecraftStore.persist_spacecraft(
          org.organization_id,
          Spacecraft.new(%{
            spacecraft_id: id,
            mission_id: mission.mission_id,
            display_name: id,
            metadata: metadata
          })
        )
    end

    {:ok, _} =
      SpacecraftStore.persist_spacecraft(
        other_org.organization_id,
        Spacecraft.new(%{
          spacecraft_id: "x",
          mission_id: other_mission.mission_id,
          display_name: "x",
          metadata: %{"plane" => 1}
        })
      )

    {:ok, _} =
      SpacecraftStore.archive_spacecraft(org.organization_id, mission.mission_id, "b", %{})

    assert Directory.ids_in_plane(org.organization_id, mission.mission_id, 1) == ["a"]
    assert Directory.ids_in_plane(org.organization_id, mission.mission_id, 2) == ["c"]
    assert Directory.ids_in_plane(org.organization_id, mission.mission_id, 9) == []
  end
end
