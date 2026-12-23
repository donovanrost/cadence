defmodule CadenceWeb.Scaling.AlarmEpisodeCraftScalingTest do
  @moduledoc """
  R97 (QA-5003): `GET /alarm-episodes` carries each episode's craft with name, SCID, plane and
  contact facts, so the console reads no fleet page for them. Five episodes on five craft of a
  mission of 12 vs 40: the page costs the same statements and rows, and the plane is on the wire.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Alarms.Episodes
  alias CadenceWeb.ScalingWorlds

  @limit 5

  setup_all do
    %{fleet: Scaling.worlds(&world/1, sizes: {12, 40})}
  end

  defp world(n) do
    world = ScalingWorlds.mission(spacecraft: n)

    world.spacecraft
    |> Enum.take(@limit)
    |> Enum.each(fn craft ->
      at = DateTime.utc_now()

      {:ok, _} =
        Episodes.observe(Repo, %{
          source: "catalog_monitoring",
          organization_id: world.org.organization_id,
          mission_id: world.mission.mission_id,
          spacecraft_id: craft.spacecraft_id,
          subject_key: "VBAT/#{craft.spacecraft_id}",
          parameter_ref: "VBAT",
          point_name: "VBAT",
          level: :critical,
          source_state: "critical",
          value: 23.1,
          observed_at: at,
          evaluated_at: at,
          ref: "ref-#{craft.spacecraft_id}"
        })
    end)

    world
  end

  test "GET /alarm-episodes names each craft with plane and contact without a fleet read", ctx do
    Scaling.assert_scales(
      ctx.fleet,
      [endpoint: "GET /alarm-episodes [limit=#{@limit}]", class: :constant],
      fn world ->
        conn = get(world.conn, world.base <> "/alarm-episodes?limit=#{@limit}")
        assert conn.status == 200
        episodes = json_response(conn, 200)["data"]["episodes"]
        assert length(episodes) == @limit

        for %{"spacecraft" => craft} <- episodes do
          assert %{"name" => name, "scid" => _, "plane" => _, "in_contact" => _} = craft
          assert is_binary(name)
        end

        conn
      end
    )
  end
end
