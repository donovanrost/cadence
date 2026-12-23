defmodule CadenceWeb.Scaling.ChangeSetOpsScalingTest do
  @moduledoc """
  QA-13001 (R134): previewing and staging a change set cost statements that do not grow with the
  number of ops of a kind (ground-station creates, override updates, spacecraft updates). Each
  kind validates and writes its consecutive ops together, so the references and rows are read and
  written once for the set, not once per op.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.CompositionFixtures
  alias Cadence.Fleet.Applications.TelemetryDecomFixtures, as: Fixtures
  alias Cadence.Fleet.ChangeSets.{ChangeRow, OpRow}
  alias Cadence.GroundNetwork.Comms.Contracts.Transport
  alias Cadence.GroundNetwork.Comms.Transports
  alias Cadence.GroundNetwork.GroundStations.Contracts.GroundStation
  alias Cadence.GroundNetwork.GroundStations.GroundStationStore
  alias Cadence.Models.MissionModels.Compositions
  alias Cadence.Platform.Repo
  alias CadenceWeb.ScalingWorlds

  @craft 40

  setup_all do
    %{
      ops: worlds(fn world, _n -> world end),
      stations: worlds(&seed_stations/2),
      transports: worlds(&seed_transports/2),
      pins: worlds(&seed_composition/2)
    }
  end

  # {kind, world, what it does}
  @kinds [
    {:station, :ops, "ground-station creates"},
    {:override, :ops, "spacecraft_override updates"},
    {:spacecraft, :ops, "spacecraft updates"},
    {:station_delete, :stations, "ground-station deletes"},
    {:transport_create, :transports, "transport creates"},
    {:transport_update, :transports, "transport updates"},
    {:transport_delete, :transports, "transport deletes"},
    {:override_pin, :pins, "spacecraft_override composition pins"}
  ]

  for {kind, set, label} <- @kinds do
    test "POST /config/stage of #{label} scales with ops", ctx do
      Scaling.assert_scales(
        Map.fetch!(ctx, unquote(set)),
        [endpoint: "POST /config/stage (#{unquote(kind)})", quantity: :ops, class: :output],
        fn world ->
          discard(world)
          stage(world, unquote(kind))
        end
      )
    end

    test "POST /config/change-sets/:id/preview of #{label} scales with ops", ctx do
      Scaling.assert_scales(
        Map.fetch!(ctx, unquote(set)),
        [
          endpoint: "POST /config/change-sets/:id/preview (#{unquote(kind)})",
          quantity: :ops,
          class: :output
        ],
        fn world ->
          # One staged set per world, built once (the stage is not what is measured here).
          set_id = staged(world, unquote(kind))

          conn = post(world.conn, world.base <> "/config/change-sets/#{set_id}/preview", %{})
          assert conn.status == 200, conn.resp_body
          checks = Jason.decode!(conn.resp_body)["data"]["checks"]
          assert Enum.all?(checks, &(&1["verdict"] == "go")), conn.resp_body
          conn
        end
      )
    end
  end

  defp worlds(seed) do
    Scaling.worlds(
      fn n ->
        ScalingWorlds.mission(spacecraft: @craft) |> seed.(n) |> Map.put(:ops, n)
      end,
      sizes: {4, 40}
    )
  end

  defp seed_stations(world, _n) do
    ids =
      for i <- 1..@craft do
        id = "station-seed-#{i}"

        {:ok, _} =
          GroundStationStore.persist_ground_station(
            world.org.organization_id,
            GroundStation.new(%{
              ground_station_id: id,
              mission_id: world.mission.mission_id,
              display_name: "Seeded #{i}",
              code: "SD#{i}"
            })
          )

        id
      end

    Map.put(world, :station_ids, ids)
  end

  defp seed_transports(world, n) do
    # A listen port is one mission's, so each world (4 or 40 ops) takes its own range.
    base = Scaling.listen_port_base(n)

    ids =
      for i <- 1..@craft do
        id = "transport-seed-#{i}"

        transport =
          Transport.new(%{
            transport_id: id,
            mission_id: world.mission.mission_id,
            display_name: "Seeded #{i}",
            origin: :direct,
            transport_kind: :tcp_socket,
            direction_capability: :inbound,
            configuration: listen(base + i)
          })

        {:ok, _} = Transports.persist_transport(world.org.organization_id, transport)
        id
      end

    world |> Map.put(:transport_ids, ids) |> Map.put(:port_base, base)
  end

  # An approved composition a craft's override can pin.
  defp seed_composition(world, _n) do
    org = world.org.organization_id
    mission = world.mission.mission_id
    revision = Fixtures.persist_imported_revision!(org, mission, revision_label: "Pin")
    CompositionFixtures.approve!(revision.mission_model_revision_id)

    {:ok, %{composition_id: composition}} =
      Compositions.for_revision(org, mission, revision.mission_model_revision_id)

    Map.put(world, :composition_id, composition)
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

  defp staged(world, kind) do
    case :persistent_term.get({__MODULE__, world.mission.mission_id}, nil) do
      {^kind, id} ->
        id

      _other ->
        discard(world)
        build_set(world, kind)
    end
  end

  defp build_set(world, kind) do
    set_id = stage(world, kind).resp_body |> Jason.decode!() |> get_in(["data", "change_set_id"])
    :persistent_term.put({__MODULE__, world.mission.mission_id}, {kind, set_id})
    set_id
  end

  defp discard(world) do
    mission = world.mission.mission_id
    :persistent_term.erase({__MODULE__, mission})
    Repo.delete_all(OpRow)
    Repo.delete_all(ChangeRow)
    Repo.query!("DELETE FROM fleet.mission_config_change_sets WHERE mission_id = $1", [mission])
    :ok
  end

  defp stage(world, kind) do
    conn =
      post(world.conn, world.base <> "/config/stage", %{
        "summary" => "Scaling",
        "ops" => ops(world, kind)
      })

    assert conn.status == 201, conn.resp_body
    conn
  end

  defp ops(world, :station) do
    for i <- 1..world.ops,
        do: %{
          "kind" => "ground_station",
          "action" => "create",
          "document" => %{
            "display_name" => "Station #{i}",
            "code" => "ST#{i}",
            "region" => "Arctic",
            "latitude_deg" => 60.0 + i / 100,
            "longitude_deg" => 10.0 + i / 100
          }
        }
  end

  defp ops(world, :override) do
    for craft <- Enum.take(world.spacecraft, world.ops) do
      %{
        "kind" => "spacecraft_override",
        "action" => "update",
        "entity_id" => craft.spacecraft_id,
        "changes" => [
          %{
            "path" => "routing/ttc/excluded_stations",
            "value" => %{"value" => [], "reason" => "Scaling measurement"}
          }
        ]
      }
    end
  end

  defp ops(world, :spacecraft) do
    for craft <- Enum.take(world.spacecraft, world.ops) do
      %{
        "kind" => "spacecraft",
        "action" => "update",
        "entity_id" => craft.spacecraft_id,
        "changes" => [%{"path" => "display_name", "value" => craft.display_name <> " T"}]
      }
    end
  end

  defp ops(world, :station_delete) do
    for id <- Enum.take(world.station_ids, world.ops),
        do: %{"kind" => "ground_station", "action" => "delete", "entity_id" => id}
  end

  defp ops(world, :transport_create) do
    for i <- 1..world.ops,
        do: %{
          "kind" => "transport",
          "action" => "create",
          "document" => %{
            "display_name" => "New #{i}",
            "configuration" => listen(world.port_base + 50 + i)
          }
        }
  end

  defp ops(world, :transport_update) do
    for id <- Enum.take(world.transport_ids, world.ops) do
      %{
        "kind" => "transport",
        "action" => "update",
        "entity_id" => id,
        "changes" => [%{"path" => "display_name", "value" => "Renamed " <> id}]
      }
    end
  end

  defp ops(world, :transport_delete) do
    for id <- Enum.take(world.transport_ids, world.ops),
        do: %{"kind" => "transport", "action" => "delete", "entity_id" => id}
  end

  defp ops(world, :override_pin) do
    for craft <- Enum.take(world.spacecraft, world.ops) do
      %{
        "kind" => "spacecraft_override",
        "action" => "update",
        "entity_id" => craft.spacecraft_id,
        "changes" => [
          %{
            "path" => "composition_id",
            "value" => %{"value" => world.composition_id, "reason" => "Scaling pin"}
          }
        ]
      }
    end
  end
end
