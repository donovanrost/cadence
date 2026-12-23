defmodule CadenceWeb.Scaling.ChannelSweepScalingTest do
  @moduledoc """
  The channels `ChannelScalingTest` leaves out (AU1): joining `spacecraft:*` with its first
  points snapshot, and joining `dashboard:*` with its first view snapshot (`view:subscribe`). Fleet
  size (4 vs 40) and history length (4 vs 40 command requests); the dashboard has 4 widgets.
  `command_group:*` is in `CommandGroupReadsScalingTest`, `mission:*` and the fleet snapshot in
  `ChannelScalingTest`.
  """
  use CadenceWeb.ScalingCase, async: false

  import Phoenix.ChannelTest, except: [connect: 2, connect: 3, push: 3]
  require Phoenix.ChannelTest

  alias Cadence.DataConnections.DataSources
  alias CadenceWeb.{ConsoleSocket, ScalingWorlds}

  @wait 3_000

  setup_all do
    previous = Application.get_env(:cadence_data_connections, :data_sources)
    Application.put_env(:cadence_data_connections, :data_sources, persisted?: true)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:cadence_data_connections, :data_sources, previous),
        else: Application.delete_env(:cadence_data_connections, :data_sources)
    end)

    DataSources.ensure_default_managed_sources!()

    %{
      spacecraft: Scaling.worlds(&world(spacecraft: &1)),
      history: Scaling.worlds(&world(spacecraft: 4, history: &1))
    }
  end

  defp world(opts) do
    world = opts |> ScalingWorlds.mission() |> Map.put(:widgets, 4)
    Map.put(world, :dashboard_id, ScalingWorlds.dashboard(world).dashboard_id)
  end

  defp connect!(world) do
    {:ok, socket} =
      Phoenix.ChannelTest.connect(ConsoleSocket, %{},
        connect_info: %{session: %{"user_session_token" => world.token}}
      )

    socket
  end

  defp leave!(socket) do
    Process.unlink(socket.channel_pid)
    leave(socket)
  end

  # Joining a spacecraft's channel sends itself the first push, which is the points snapshot.
  defp spacecraft(world, event, name) do
    topic = "spacecraft:#{world.mission.mission_id}:#{hd(world.spacecraft).spacecraft_id}"

    cost =
      Scaling.channel(event, name, fn ->
        {:ok, _reply, joined} = subscribe_and_join(connect!(world), topic, %{"point_ids" => []})
        send(self(), {:joined, joined})
      end)

    assert_received {:joined, joined}
    leave!(joined)
    cost
  end

  defp dashboard_topic(world), do: "dashboard:#{world.mission.mission_id}:#{world.dashboard_id}"

  defp dashboard_join(world) do
    cost =
      Scaling.channel(:join, "dashboard", fn ->
        {:ok, _reply, joined} = subscribe_and_join(connect!(world), dashboard_topic(world), %{})
        send(self(), {:joined, joined})
      end)

    assert_received {:joined, joined}
    leave!(joined)
    cost
  end

  defp dashboard_view(world) do
    {:ok, _reply, joined} = subscribe_and_join(connect!(world), dashboard_topic(world), %{})

    cost =
      Scaling.channel(:snapshot, "view", fn ->
        ref =
          Phoenix.ChannelTest.push(joined, "view:subscribe", %{
            "runtime" => %{"from" => "now-6h", "to" => "now"},
            "refresh_ms" => nil
          })

        assert_reply(ref, :ok, %{}, @wait)
        assert_push("view", %{full: true}, @wait)
      end)

    leave!(joined)
    cost
  end

  for {quantity, key} <- [spacecraft: :spacecraft, history: :history] do
    test "JOIN spacecraft:* scales with #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(key)],
        [endpoint: "JOIN spacecraft:*", quantity: unquote(quantity)],
        &spacecraft(&1, :join, "spacecraft")
      )
    end

    test "SNAPSHOT points scales with #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(key)],
        [endpoint: "SNAPSHOT points", quantity: unquote(quantity)],
        &spacecraft(&1, :snapshot, "points")
      )
    end

    test "JOIN dashboard:* scales with #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(key)],
        [endpoint: "JOIN dashboard:*", quantity: unquote(quantity)],
        &dashboard_join/1
      )
    end

    test "SNAPSHOT view scales with #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(key)],
        [endpoint: "SNAPSHOT view", quantity: unquote(quantity)],
        &dashboard_view/1
      )
    end
  end
end
