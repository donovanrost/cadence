defmodule Cadence.Fleet.DirectoryTest do
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.Directory
  alias Cadence.Fleet.Directory.Contracts.SourceEndpointRef
  alias Cadence.Fleet.Directory.Contracts.SpacecraftRef
  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Missions.Contracts.Mission
  alias Cadence.Platform.Organizations
  alias Cadence.Platform.Organizations.Contracts.Organization

  defp seed_mission do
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

    {org.organization_id, mission.mission_id}
  end

  defp craft(org, mission, name, attrs \\ %{}) do
    {:ok, craft} =
      SpacecraftStore.persist_spacecraft(
        org,
        Spacecraft.new(Map.merge(%{mission_id: mission, display_name: name}, attrs))
      )

    craft
  end

  test "spacecraft refs carry identity; archived ones only on request" do
    {org, mission} = seed_mission()
    {other_org, other_mission} = seed_mission()
    one = craft(org, mission, "Alpha", %{scid: 11})
    two = craft(org, mission, "Bravo", %{scid: 12})
    {:ok, _} = SpacecraftStore.archive_spacecraft(org, mission, two.spacecraft_id, %{})
    _elsewhere = craft(other_org, other_mission, "Elsewhere")

    assert [%SpacecraftRef{} = ref] = Directory.spacecraft(org, mission)

    assert %{
             spacecraft_id: id,
             mission_id: ^mission,
             organization_id: ^org,
             display_name: "Alpha",
             scid: 11,
             lifecycle_state: :active
           } = ref

    assert id == one.spacecraft_id

    assert [%{display_name: "Alpha"}, %{display_name: "Bravo", lifecycle_state: :archived}] =
             Enum.sort_by(
               Directory.spacecraft(org, mission, include_archived: true),
               & &1.display_name
             )

    assert SpacecraftRef.archived?(Map.fetch!(archived(org, mission), two.spacecraft_id))
  end

  defp archived(org, mission) do
    {:ok, all} =
      Directory.spacecraft(org, mission, include_archived: true)
      |> Enum.map(& &1.spacecraft_id)
      |> then(&Directory.spacecraft_by_ids(org, mission, &1))

    all
  end

  test "fetch, by ids and by SCID answer within the mission" do
    {org, mission} = seed_mission()
    one = craft(org, mission, "Alpha", %{scid: 21})
    two = craft(org, mission, "Bravo", %{scid: 22})

    assert {:ok, %{display_name: "Alpha"}} =
             Directory.fetch_spacecraft(org, mission, one.spacecraft_id)

    assert {:ok, %{display_name: "Alpha"}} =
             Directory.fetch_spacecraft(mission, one.spacecraft_id)

    assert {:error, :spacecraft_not_found} = Directory.fetch_spacecraft(org, mission, "nope")

    assert {:ok, found} =
             Directory.spacecraft_by_ids(org, mission, [
               one.spacecraft_id,
               two.spacecraft_id,
               "nope"
             ])

    assert Map.keys(found) |> Enum.sort() == Enum.sort([one.spacecraft_id, two.spacecraft_id])

    assert {:error, :batch_bounds_exceeded} = Directory.spacecraft_by_ids(org, mission, [""])

    assert %{22 => %{spacecraft_id: id}} =
             Directory.spacecraft_by_scids(org, mission, [22, 99])

    assert id == two.spacecraft_id
    assert Directory.spacecraft_by_scids(org, mission, []) == %{}
  end

  test "source endpoint refs, by id, by spacecraft and by SCID" do
    {org, mission} = seed_mission()
    one = craft(org, mission, "Alpha", %{scid: 31})

    {:ok, endpoint} =
      SourceEndpoints.create_source_endpoint(org, mission, %{
        spacecraft_id: one.spacecraft_id,
        source_ref: "alpha-feed",
        scid: 31,
        display_name: "Alpha feed"
      })

    id = endpoint.source_endpoint_id

    assert [
             %SourceEndpointRef{
               id: ^id,
               spacecraft_id: sc,
               scid: 31,
               source_ref: "alpha-feed",
               display_name: "Alpha feed"
             }
           ] = Directory.source_endpoints(org, mission)

    assert sc == one.spacecraft_id

    assert {:ok, %{id: ^id}} = Directory.fetch_source_endpoint(org, mission, id)
    assert {:ok, %{id: ^id}} = Directory.fetch_source_endpoint(mission, id)

    assert {:error, :source_endpoint_not_found} =
             Directory.fetch_source_endpoint(org, mission, "nope")

    assert %{^id => %{source_ref: "alpha-feed"}} =
             Directory.source_endpoints_by_ids(org, mission, [id, "nope"])

    assert %{^sc => [%{id: ^id}]} =
             Directory.source_endpoints_by_spacecraft(org, mission, [sc])

    assert Directory.spacecraft_ids_of_source_endpoints(org, mission, [id, "nope"]) ==
             %{id => sc}

    assert %{31 => [%{id: ^id}]} = Directory.source_endpoints_by_scids(org, mission, [31])
    assert Directory.source_endpoints_by_ids(org, mission, []) == %{}
  end
end
