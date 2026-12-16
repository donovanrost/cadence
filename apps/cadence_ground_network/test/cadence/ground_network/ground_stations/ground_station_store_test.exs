defmodule Cadence.GroundNetwork.GroundStations.GroundStationStoreTest do
  use Cadence.DataCase, async: false

  alias Cadence.GroundNetwork.GroundStations.Contracts.GroundStation
  alias Cadence.GroundNetwork.GroundStations.GroundStationStore

  test "persists, fetches, lists, and archives mission ground stations" do
    persist_mission_scope("org-ground-station", "mission-ground-station")

    ground_station =
      GroundStation.new(%{
        mission_id: "mission-ground-station",
        ground_station_id: "dss-14",
        display_name: "Goldstone DSS-14",
        provider: "DSN",
        region: "goldstone",
        metadata: %{"antenna_diameter_m" => 70}
      })

    assert {:ok, persisted} =
             GroundStationStore.persist_ground_station(
               "org-ground-station",
               ground_station
             )

    assert persisted.organization_id == "org-ground-station"
    assert persisted.lifecycle_state == :active
    assert persisted.metadata["antenna_diameter_m"] == 70

    assert {:ok, fetched} =
             GroundStationStore.fetch_ground_station(
               "org-ground-station",
               "mission-ground-station",
               "dss-14"
             )

    assert fetched.display_name == "Goldstone DSS-14"

    assert {:ok, updated} =
             GroundStationStore.update_ground_station(
               "org-ground-station",
               "mission-ground-station",
               "dss-14",
               %{
                 display_name: "Goldstone DSS-14 Prime",
                 provider: "DSN",
                 region: "california",
                 metadata: %{"antenna_diameter_m" => 70, "network" => "deep-space"}
               }
             )

    assert updated.display_name == "Goldstone DSS-14 Prime"
    assert updated.region == "california"
    assert updated.metadata["network"] == "deep-space"

    assert [listed] =
             GroundStationStore.list_ground_stations(
               "org-ground-station",
               "mission-ground-station"
             )

    assert listed.ground_station_id == "dss-14"
    assert listed.display_name == "Goldstone DSS-14 Prime"

    assert {:ok, archived} =
             GroundStationStore.archive_ground_station(
               "org-ground-station",
               "mission-ground-station",
               "dss-14",
               %{"reason" => "retired"}
             )

    assert archived.lifecycle_state == :archived
    assert archived.metadata["reason"] == "retired"

    assert [] =
             GroundStationStore.list_ground_stations(
               "org-ground-station",
               "mission-ground-station"
             )

    assert {:error, :ground_station_not_found} =
             GroundStationStore.fetch_ground_station(
               "org-ground-station",
               "mission-ground-station",
               "dss-14"
             )
  end

  test "refuses station IDs, codes and provider refs that another active station resolves" do
    org = "org-station-claims"
    mission = "mission-station-claims"
    persist_mission_scope(org, mission)

    holder = station(mission, "kiruna", "Kiruna", "KRN", %{"provider_station_ref" => "ESR"})
    assert {:ok, _} = GroundStationStore.persist_ground_station(org, holder)

    for {candidate, path} <- [
          {station(mission, "ESR", "Duplicate ID", nil, %{}), "ground_station_id"},
          {station(mission, "esrange", "Duplicate code", "ESR", %{}), "code"},
          {station(mission, "tromso", "Duplicate ref", nil, %{"provider_station_ref" => "KRN"}),
           "metadata.provider_station_ref"}
        ] do
      assert {:error,
              [
                %{
                  path: ^path,
                  code: :ground_station_ref_used_by_station,
                  details: %{ground_station_id: "kiruna", ground_station_name: "Kiruna"}
                }
              ]} = GroundStationStore.persist_ground_station(org, candidate)
    end

    other = station(mission, "svalbard", "Svalbard", nil, %{})
    assert {:ok, _} = GroundStationStore.persist_ground_station(org, other)

    assert {:error, [%{path: "metadata.provider_station_ref"}]} =
             GroundStationStore.update_ground_station(org, mission, "svalbard", %{
               metadata: %{"provider_station_ref" => "kiruna"}
             })

    assert {:ok, %{metadata: %{}}} =
             GroundStationStore.fetch_ground_station(org, mission, "svalbard")

    assert {:ok, %{code: "KRN"}} =
             GroundStationStore.update_ground_station(org, mission, "kiruna", %{
               metadata: %{"provider_station_ref" => "KRN"}
             })

    other_mission = "mission-station-claims-other"
    persist_mission_scope(org, other_mission)

    assert {:ok, _} =
             GroundStationStore.persist_ground_station(org, %{holder | mission_id: other_mission})

    assert {:ok, _} = GroundStationStore.archive_ground_station(org, mission, "kiruna")

    assert {:ok, %{code: "KRN"}} =
             GroundStationStore.update_ground_station(org, mission, "svalbard", %{code: "KRN"})
  end

  test "only the effective string metadata code claims an alias" do
    org = "org-metadata-claims"
    mission = "mission-metadata-claims"
    persist_mission_scope(org, mission)

    assert {:ok, _} =
             GroundStationStore.persist_ground_station(
               org,
               station(mission, "kiruna", "Kiruna", nil, %{
                 "code" => "KRN",
                 "provider_station_ref" => ["ESR"]
               })
             )

    assert {:error, [%{path: "code", code: :ground_station_ref_used_by_station}]} =
             GroundStationStore.persist_ground_station(
               org,
               station(mission, "esrange", "Esrange", "KRN", %{})
             )

    assert {:ok, _} =
             GroundStationStore.persist_ground_station(
               org,
               station(mission, "esrange", "Esrange", "ESR", %{"code" => "IGNORED"})
             )

    assert {:ok, _} =
             GroundStationStore.persist_ground_station(
               org,
               station(mission, "tromso", "Tromso", "IGNORED", %{})
             )

    assert {:error, [%{path: "metadata.code", code: :ground_station_ref_used_by_station}]} =
             GroundStationStore.persist_ground_station(
               org,
               station(mission, "svalbard", "Svalbard", nil, %{"code" => "ESR"})
             )
  end

  defp station(mission, id, name, code, metadata) do
    GroundStation.new(%{
      mission_id: mission,
      ground_station_id: id,
      display_name: name,
      code: code,
      metadata: metadata
    })
  end
end
