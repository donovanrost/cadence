defmodule CadenceWeb.Scaling.TransportPreviewScalingTest do
  @moduledoc """
  QA-MS3b03 (R139): the preview of a few transport ops reads the transports the set names, not
  every transport the mission has. The mission holds 4 or 40 transports and the set is two ops;
  the rows the preview reads stay the same. (The preview also reports the mission's readiness
  and what still uses a deleted transport; both once listed the whole mission, in full, up to
  four times.)
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Fleet.ChangeSets.{ChangeRow, OpRow}
  alias Cadence.GroundNetwork.Comms.Contracts.Transport
  alias Cadence.GroundNetwork.Comms.Transports
  alias Cadence.Platform.Repo
  alias CadenceWeb.ScalingWorlds

  @ops 2

  setup_all do
    %{
      worlds:
        Scaling.worlds(
          fn n -> ScalingWorlds.mission(spacecraft: 4) |> seed(n) end,
          sizes: {4, 40}
        )
    }
  end

  for shape <- [:update, :delete] do
    test "POST /config/change-sets/:id/preview of #{shape}s reads only the transports it names",
         %{worlds: worlds} do
      Scaling.assert_scales(
        worlds,
        [
          endpoint: "POST /config/change-sets/:id/preview (#{unquote(shape)})",
          quantity: :transports
        ],
        fn world ->
          set_id = staged(world, unquote(shape))
          conn = post(world.conn, world.base <> "/config/change-sets/#{set_id}/preview", %{})
          assert conn.status == 200, conn.resp_body
          conn
        end
      )
    end
  end

  defp seed(world, n) do
    base = Scaling.listen_port_base(n)

    ids =
      for i <- 1..n do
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

    Map.put(world, :transport_ids, ids)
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

  # One staged set per world and shape, built once (the stage is not what is measured here).
  defp staged(world, shape) do
    case :persistent_term.get({__MODULE__, world.mission.mission_id}, nil) do
      {^shape, id} ->
        id

      _other ->
        discard(world)
        id = build_set(world, shape)
        :persistent_term.put({__MODULE__, world.mission.mission_id}, {shape, id})
        id
    end
  end

  defp build_set(world, shape) do
    conn =
      post(world.conn, world.base <> "/config/stage", %{
        "summary" => "Scaling",
        "ops" => ops(world, shape)
      })

    assert conn.status == 201, conn.resp_body
    conn.resp_body |> Jason.decode!() |> get_in(["data", "change_set_id"])
  end

  defp discard(world) do
    mission = world.mission.mission_id
    :persistent_term.erase({__MODULE__, mission})
    Repo.delete_all(OpRow)
    Repo.delete_all(ChangeRow)
    Repo.query!("DELETE FROM fleet.mission_config_change_sets WHERE mission_id = $1", [mission])
    :ok
  end

  defp ops(world, :update) do
    for id <- Enum.take(world.transport_ids, @ops),
        do: %{
          "kind" => "transport",
          "action" => "update",
          "entity_id" => id,
          "changes" => [%{"path" => "display_name", "value" => "Renamed " <> id}]
        }
  end

  defp ops(world, :delete) do
    for id <- Enum.take(world.transport_ids, @ops),
        do: %{"kind" => "transport", "action" => "delete", "entity_id" => id}
  end
end
