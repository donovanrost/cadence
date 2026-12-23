defmodule CadenceWeb.Scaling.ChannelScalingTest do
  @moduledoc """
  Joining `mission:<id>` and the first `fleet` snapshot a console asks for with `fleet:subscribe`,
  at two fleet sizes and two history lengths. The channel process makes the queries, so the cost
  is read from the `[:cadence, :channel, :cost]` event (`Scaling.channel/3`).

  The snapshot is the per-socket part only (the command counts); the fleet itself is read once
  per mission by the mission's `FleetSource`, not charged to a socket. It is `:output` for the
  fleet (a row per spacecraft by design) and `:constant` for history.
  """
  use CadenceWeb.ScalingCase, async: false

  import Phoenix.ChannelTest, except: [connect: 2, connect: 3, push: 3]
  require Phoenix.ChannelTest

  alias CadenceWeb.ConsoleSocket
  alias CadenceWeb.ScalingWorlds

  @snapshot_ms 2_000

  setup_all do
    %{
      fleet: Scaling.worlds(&ScalingWorlds.mission(spacecraft: &1)),
      history: Scaling.worlds(&ScalingWorlds.mission(spacecraft: 4, history: &1))
    }
  end

  defp connect!(world) do
    {:ok, socket} =
      Phoenix.ChannelTest.connect(ConsoleSocket, %{},
        connect_info: %{session: %{"user_session_token" => world.token}}
      )

    socket
  end

  defp topic(world), do: "mission:" <> world.mission.mission_id

  defp join(world) do
    socket = connect!(world)

    cost =
      Scaling.channel(:join, "mission", fn ->
        {:ok, _reply, joined} = subscribe_and_join(socket, topic(world), %{})
        send(self(), {:joined, joined})
      end)

    assert_received {:joined, joined}
    leave!(joined)
    cost
  end

  defp snapshot(world) do
    {:ok, _reply, joined} = subscribe_and_join(connect!(world), topic(world), %{})

    cost =
      Scaling.channel(:snapshot, "fleet", fn ->
        ref = Phoenix.ChannelTest.push(joined, "fleet:subscribe", %{})
        assert_reply(ref, :ok, %{})
        assert_push("fleet", %{full: true}, @snapshot_ms)
      end)

    leave!(joined)
    cost
  end

  # QA-6402: a selection change replies without reading the point catalog.
  defp set_points(world) do
    [craft | _] = world.spacecraft
    topic = "spacecraft:#{world.mission.mission_id}:#{craft.spacecraft_id}"
    {:ok, _reply, joined} = subscribe_and_join(connect!(world), topic, %{})
    ids = for n <- 1..200, do: "HK.point#{n}"

    cost =
      Scaling.channel(:set, "points", fn ->
        ref = Phoenix.ChannelTest.push(joined, "points:set", %{"point_ids" => ids})
        assert_reply(ref, :ok, %{})
      end)

    leave!(joined)
    cost
  end

  # The channel is linked to the test process; unlink so closing it does not take the test down.
  #
  # A channel reads after it replies (the spacecraft channel's `:push` after a join or a
  # `points:set`), and every process of the module shares the one sandbox connection. Closing a
  # channel in the middle of that read kills a process that holds the connection, which takes the
  # connection down for the rest of the module (BUG-R105-2). The synchronous `:sys.get_state` is
  # answered after the messages the channel already has, so the read is over before it closes.
  defp leave!(socket) do
    :sys.get_state(socket.channel_pid)
    Process.unlink(socket.channel_pid)
    leave(socket)
  end

  for {quantity, key} <- [spacecraft: :fleet, history: :history] do
    test "JOIN mission:* scales with #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(key)],
        [endpoint: "JOIN mission:*", quantity: unquote(quantity)],
        &join/1
      )
    end

    test "SNAPSHOT fleet scales with #{quantity}", ctx do
      class = if unquote(quantity) == :spacecraft, do: :output, else: :constant

      Scaling.assert_scales(
        ctx[unquote(key)],
        [endpoint: "SNAPSHOT fleet", quantity: unquote(quantity), class: class],
        &snapshot/1
      )
    end
  end

  test "SET spacecraft points:set reads no point catalog", ctx do
    Scaling.assert_scales(
      ctx.fleet,
      [endpoint: "SET spacecraft points", quantity: :spacecraft, class: :constant],
      &set_points/1
    )

    # Zero statements at the large world, not only a flat count.
    assert set_points(ctx.fleet.large).queries == 0
  end
end
