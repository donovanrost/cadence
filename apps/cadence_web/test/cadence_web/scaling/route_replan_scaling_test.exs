defmodule CadenceWeb.Scaling.RouteReplanScalingTest do
  @moduledoc """
  QA-15501 (R155): a transport create or delete re-plans the routes of the spacecraft whose
  profile can reach it, not of the whole mission. The mission has 4 or 40 spacecraft, all pinned
  to a profile that routes over another station, with their routes flying; the set is two
  transport creates (and then two deletes) at a station no profile names. `finalize/3` is the
  re-plan itself; the preview's `outcome` (the mission's readiness, QA-14601) is not part of it.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType
  alias Cadence.Fleet.SpacecraftTypes.SpacecraftTypeStore
  alias Cadence.GroundNetwork.Comms.ConfigKinds.SpacecraftRoutes
  alias Cadence.GroundNetwork.Comms.Contracts.Transport
  alias Cadence.GroundNetwork.Comms.RouteMaterializer
  alias Cadence.GroundNetwork.Comms.Transports
  alias Cadence.GroundNetwork.GroundStations.Contracts.GroundStation
  alias Cadence.GroundNetwork.GroundStations.GroundStationStore
  alias CadenceWeb.ScalingWorlds

  @ops 2

  setup_all do
    %{
      worlds:
        Scaling.worlds(fn n -> ScalingWorlds.mission(spacecraft: n) |> seed(n) end,
          sizes: {4, 40}
        )
    }
  end

  for shape <- [:create, :delete] do
    test "the re-plan of two transport #{shape}s reads no unrelated craft", %{worlds: worlds} do
      Scaling.assert_scales(
        worlds,
        [endpoint: "route re-plan of transport #{unquote(shape)}s", quantity: :spacecraft],
        fn world ->
          Scaling.block(fn ->
            assert {:ok, [], []} =
                     SpacecraftRoutes.finalize(
                       world.org.organization_id,
                       world.mission.mission_id,
                       entries(world, unquote(shape))
                     )
          end)
        end
      )
    end
  end

  # What the pipeline hands `finalize/3`: the ops' entries, here transports at the free station.
  defp entries(_world, :create) do
    for i <- 1..@ops,
        do: %{
          kind: "transport",
          entity_id: "transport-new-#{i}",
          op: :create,
          previous: nil,
          proposed: %{"ground_station_id" => "station-free", "display_name" => "New #{i}"}
        }
  end

  defp entries(world, :delete) do
    for id <- world.transport_ids,
        do: %{
          kind: "transport",
          entity_id: id,
          op: :delete,
          previous: %{"ground_station_id" => "station-free"},
          proposed: nil
        }
  end

  defp seed(world, n) do
    org = world.org.organization_id
    mission = world.mission.mission_id
    base = Scaling.listen_port_base(n)

    for {id, code} <- [{"station-routed", "RTD"}, {"station-free", "FRE"}] do
      {:ok, _} =
        GroundStationStore.persist_ground_station(
          org,
          GroundStation.new(%{
            ground_station_id: id,
            mission_id: mission,
            display_name: "Station #{code}",
            code: code
          })
        )
    end

    {:ok, _} =
      Transports.persist_transport(
        org,
        transport(mission, "transport-routed", "station-routed", base)
      )

    # Two transports at the station no profile names: the ones the set deletes.
    ids =
      for i <- 1..@ops do
        id = "transport-free-#{i}"

        {:ok, _} =
          Transports.persist_transport(org, transport(mission, id, "station-free", base + i))

        id
      end

    {:ok, profile} =
      SpacecraftTypeStore.persist_spacecraft_type(
        org,
        SpacecraftType.new(%{
          mission_id: mission,
          display_name: "Routed profile",
          downlink_protocol: :tm,
          uplink_protocol: :tc,
          packet_protocol: :space_packet,
          frame_parameters: %{
            "frame_size" => 1024,
            "secondary_header_length" => 0,
            "ocf_length" => 0
          },
          applications: %{"telemetry_decom" => %{}},
          routing_rules: [
            %{
              "id" => "ttc",
              "label" => "TT&C",
              "name_template" => "{station} · {spacecraft}",
              "enabled" => true,
              "stations" => [%{"ground_station_id" => "station-routed", "transport_id" => nil}],
              "legs" => [%{"direction" => "downlink", "role" => "primary"}]
            }
          ]
        })
      )

    :ok =
      Spacecraft.put_pins(
        org,
        mission,
        for craft <- world.spacecraft do
          %{
            spacecraft_id: craft.spacecraft_id,
            spacecraft_type_id: profile.spacecraft_type_id,
            spacecraft_type_version: profile.version,
            metadata: craft.metadata || %{}
          }
        end
      )

    # The craft already fly their routes: what a re-plan finds to change is what it writes.
    {:ok, [_ | _]} =
      RouteMaterializer.materialize(org, mission, Enum.map(world.spacecraft, & &1.spacecraft_id))

    Map.put(world, :transport_ids, ids)
  end

  defp transport(mission, id, station, port) do
    Transport.new(%{
      transport_id: id,
      mission_id: mission,
      display_name: "Seeded #{id}",
      origin: :direct,
      transport_kind: :tcp_socket,
      direction_capability: :inbound,
      ground_station_id: station,
      configuration: listen(port)
    })
  end

  defp listen(port) do
    %{
      "mode" => "listen",
      "direction_capability" => "inbound",
      "host" => "127.0.0.1",
      "port" => port,
      "framing_mode" => "fixed_size",
      "frame_size" => 64,
      "expected_peer_addresses" => ["127.0.0.1/32"]
    }
  end
end
