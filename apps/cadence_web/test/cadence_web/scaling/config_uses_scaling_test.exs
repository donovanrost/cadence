defmodule CadenceWeb.Scaling.ConfigUsesScalingTest do
  @moduledoc """
  QA-14301 (R143): what still uses a transport or a ground station (the ground network's and
  contacts' `uses`) is asked of the rules and transports that name them, and the names are read
  for the spacecraft those uses show, not for the whole fleet. The mission has 4 or 40 spacecraft,
  each with a routing rule over a transport the question does not name; the rows read stay the
  same.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Fleet.ActivationParticipants
  alias Cadence.GroundNetwork.Comms.Contracts.{RoutingRule, Transport}
  alias Cadence.GroundNetwork.Comms.{RoutingRuleStore, Transports}
  alias Cadence.GroundNetwork.GroundStations.Contracts.GroundStation
  alias Cadence.GroundNetwork.GroundStations.GroundStationStore
  alias CadenceWeb.ScalingWorlds

  setup_all do
    %{
      worlds:
        Scaling.worlds(fn n -> ScalingWorlds.mission(spacecraft: n) |> seed(n) end,
          sizes: {4, 40}
        )
    }
  end

  for subject <- [:transport, :ground_station] do
    test "the uses of two #{subject}s read no more of a larger fleet", %{worlds: worlds} do
      Scaling.assert_scales(
        worlds,
        [endpoint: "uses of #{unquote(subject)}s", quantity: :spacecraft],
        fn world ->
          Scaling.block(fn ->
            ActivationParticipants.uses(
              world.org.organization_id,
              world.mission.mission_id,
              {unquote(subject), world.ids[unquote(subject)]}
            )
          end)
        end
      )
    end
  end

  test "a transport every spacecraft routes over counts them all and names three", %{
    worlds: worlds
  } do
    world = worlds.large
    org = world.org.organization_id
    mission = world.mission.mission_id
    [carrier_id] = world.carrier

    uses = ActivationParticipants.uses(org, mission, {:transport, [carrier_id]})

    assert %{routes: %{count: 40, items: items}} = uses[carrier_id]
    assert length(items) == 3
    assert Enum.all?(items, &is_binary(&1.spacecraft.name))
  end

  defp seed(world, n) do
    org = world.org.organization_id
    mission = world.mission.mission_id
    base = Scaling.listen_port_base(n)

    {:ok, _station} =
      GroundStationStore.persist_ground_station(
        org,
        GroundStation.new(%{
          ground_station_id: "station-seed",
          mission_id: mission,
          display_name: "Seeded station",
          code: "SEED"
        })
      )

    # Two transports at the station, and a carrier every spacecraft routes over.
    [first, second, carrier] =
      for i <- 1..3 do
        transport =
          Transport.new(%{
            transport_id: "transport-seed-#{i}",
            mission_id: mission,
            display_name: "Seeded #{i}",
            origin: :direct,
            transport_kind: :tcp_socket,
            direction_capability: :inbound,
            ground_station_id: if(i < 3, do: "station-seed"),
            configuration: listen(base + i)
          })

        {:ok, persisted} = Transports.persist_transport(org, transport)
        persisted
      end

    for craft <- world.spacecraft do
      rule =
        RoutingRule.new(%{
          routing_rule_id: "rule-#{craft.spacecraft_id}",
          mission_id: mission,
          spacecraft_id: craft.spacecraft_id,
          display_name: "Telemetry",
          purpose_label: "Telemetry",
          direction: :inbound,
          transport_id: carrier.transport_id,
          transport_version: carrier.version,
          role: :primary
        })

      {:ok, _} = RoutingRuleStore.create_routing_rule(org, rule)
    end

    world = Map.put(world, :carrier, [carrier.transport_id])

    Map.put(world, :ids, %{
      transport: [first.transport_id, second.transport_id],
      ground_station: ["station-seed"]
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
