defmodule CadenceWeb.Scaling.ChannelChangeScalingTest do
  @moduledoc """
  R48b: what open channels read when something changes that they are not about. Each case opens
  2 or 20 channels that are unrelated to the change, makes the change, and sums what the channels
  read (`Scaling.channels/3`): it must not depend on the number of unrelated channels.

  - `CHANGE commanding command_group:*` (QA-2206): the group channels of another group.
  - `CHANGE configuration mission:*` (QA-2317): mission channels on a configuration change.
  - `CHANGE commanding cancel command_group:*` (QA-6401): the group channels of another group when
    a request is canceled by hand.
  - `CHANGE commanding expiry command_group:*` (QA-4803): the group channels of another group when
    the expiry sweep ends a group's members.

  The telemetry write (`WRITE telemetry spacecraft:*`, QA-2112) is in `write_path_scaling_test.exs`,
  next to the write path it drives.

  Throttles are set to 0 so a channel that reads, reads at once; the collector then waits for a
  quiet period (`Scaling.channels/3`).
  """
  use CadenceWeb.ScalingCase, async: false

  import Phoenix.ChannelTest, except: [connect: 2, connect: 3, push: 3]
  require Phoenix.ChannelTest

  import Ecto.Query

  alias Cadence.Commanding.Queue.CommandRequestRow
  alias Cadence.Commanding.Queue.Release
  alias Cadence.Platform.{Repo, ScopedReadUpdates}
  alias CadenceWeb.{ConsoleSocket, ScalingWorlds}

  setup_all do
    put_env(:group_refresh_ms, 0)
    put_env(:spacecraft_throttle_ms, 0)

    sizes = {2, 20}

    %{
      groups:
        Scaling.worlds(
          fn n ->
            world = ScalingWorlds.command_group(2, 2)
            world |> Map.put(:channels, n) |> Map.put(:group_ids, create_groups(world))
          end,
          sizes: sizes
        ),
      missions:
        Scaling.worlds(&Map.put(ScalingWorlds.mission(spacecraft: 1), :channels, &1),
          sizes: sizes
        )
    }
  end

  defp put_env(key, value) do
    previous = Application.fetch_env(:cadence_web, key)
    Application.put_env(:cadence_web, key, value)

    ExUnit.Callbacks.on_exit(fn ->
      case previous do
        {:ok, old} -> Application.put_env(:cadence_web, key, old)
        :error -> Application.delete_env(:cadence_web, key)
      end
    end)
  end

  # One group per body, each over its own target, so neither holds the other's.
  defp create_groups(world), do: Enum.map(world.bodies, &create_group(world, &1))

  defp create_group(world, body) do
    digest =
      world.requester
      |> post(world.base <> "/command-groups/preflight", body)
      |> json_response(200)
      |> get_in(["data", "digest"])

    world.requester
    |> post(world.base <> "/command-groups", Map.put(body, "preflight_digest", digest))
    |> json_response(201)
    |> get_in(["data", "id"])
  end

  defp join_all(world, topic, count) do
    for _n <- 1..count do
      {:ok, _reply, socket} =
        Phoenix.ChannelTest.connect(ConsoleSocket, %{},
          connect_info: %{session: %{"user_session_token" => world.token}}
        )
        |> then(fn {:ok, socket} -> subscribe_and_join(socket, topic, %{}) end)

      socket
    end
  end

  # The channels are linked to the test process; unlink so closing them does not take it down.
  defp leave_all(sockets) do
    Enum.each(sockets, fn socket ->
      Process.unlink(socket.channel_pid)
      leave(socket)
    end)
  end

  defp group_change(world) do
    [changed, other] = world.group_ids
    prefix = "command_group:#{world.mission.mission_id}:"

    # `world.channels` channels on the other group; their first view is not part of the change.
    sockets = join_all(world, prefix <> other, world.channels)
    for _socket <- sockets, do: assert_push("group", %{seq: 1}, 5_000)
    watching = Enum.map(sockets, & &1.channel_pid)

    cost =
      Scaling.channels(watching, fn ->
        ScopedReadUpdates.publish(
          :commanding_changed,
          world.org.organization_id,
          world.mission.mission_id,
          {:group, changed}
        )
      end)

    leave_all(sockets)
    cost
  end

  # The expiry sweep ends the changed group's members; the channels watch the other group. The
  # sweep ends a member once, so every run puts the changed group's members back in the queue.
  defp expiry_change(world) do
    [changed, other] = world.group_ids
    prefix = "command_group:#{world.mission.mission_id}:"

    sockets = join_all(world, prefix <> other, world.channels)
    for _socket <- sockets, do: assert_push("group", %{seq: 1}, 5_000)
    watching = Enum.map(sockets, & &1.channel_pid)

    past = DateTime.add(DateTime.utc_now(), -60)
    expire_group(changed, past)

    cost = Scaling.channels(watching, fn -> Release.expire_due_requests() end)

    leave_all(sockets)
    cost
  end

  defp expire_group(group_id, at) do
    requests = from(r in CommandRequestRow, where: r.command_group_id == ^group_id)
    Repo.update_all(requests, set: [lifecycle_state: "approval_pending", expires_at: at])
  end

  # QA-6401: canceling a request of the changed group names that group; the channels watch the
  # other. Every run puts the member back in the queue, which a cancel ends.
  defp cancel_change(world) do
    [changed, other] = world.group_ids
    prefix = "command_group:#{world.mission.mission_id}:"

    sockets = join_all(world, prefix <> other, world.channels)
    for _socket <- sockets, do: assert_push("group", %{seq: 1}, 5_000)
    watching = Enum.map(sockets, & &1.channel_pid)

    request_id =
      Repo.one!(
        from(r in CommandRequestRow,
          where: r.command_group_id == ^changed,
          select: r.command_request_id,
          limit: 1
        )
      )

    expire_group(changed, nil)

    cost =
      Scaling.channels(watching, fn ->
        world.requester
        |> post("#{world.base}/command-requests/#{request_id}/cancel", %{"reason" => "Not now"})
        |> json_response(200)
      end)

    leave_all(sockets)
    cost
  end

  defp configuration_change(world) do
    sockets = join_all(world, "mission:" <> world.mission.mission_id, world.channels)

    cost =
      Scaling.channels(Enum.map(sockets, & &1.channel_pid), fn ->
        ScopedReadUpdates.publish(
          :configuration_changed,
          world.org.organization_id,
          world.mission.mission_id
        )
      end)

    leave_all(sockets)
    cost
  end

  # QA-2317: the configuration is read by whoever asks for it, not by every socket.
  test "a mission join and a configuration change read no configuration", ctx do
    world = ctx.missions.small
    topic = "mission:" <> world.mission.mission_id

    {joined, join_cost} = join_with_cost(world, topic)

    assert configuration_statements(join_cost) == []

    change_cost =
      Scaling.channels([joined.channel_pid], fn ->
        ScopedReadUpdates.publish(
          :configuration_changed,
          world.org.organization_id,
          world.mission.mission_id
        )
      end)

    assert change_cost.queries == 0
    leave_all([joined])
  end

  defp join_with_cost(world, topic) do
    me = self()

    cost =
      Scaling.channel(:join, "mission", fn ->
        [joined] = join_all(world, topic, 1)
        send(me, {:joined, joined})
      end)

    assert_received {:joined, joined}
    {joined, cost}
  end

  defp configuration_statements(%{statements: statements}),
    do: statements |> Map.keys() |> Enum.filter(&(&1 =~ ~r/mission_config/))

  test "CHANGE commanding command_group:* scales with unrelated channels", ctx do
    Scaling.assert_scales(
      ctx.groups,
      [endpoint: "CHANGE commanding command_group:*", quantity: :channels],
      &group_change/1
    )
  end

  test "CHANGE configuration mission:* scales with channels", ctx do
    Scaling.assert_scales(
      ctx.missions,
      [endpoint: "CHANGE configuration mission:*", quantity: :channels],
      &configuration_change/1
    )
  end

  test "CHANGE commanding expiry command_group:* scales with unrelated channels", ctx do
    Scaling.assert_scales(
      ctx.groups,
      [endpoint: "CHANGE commanding expiry command_group:*", quantity: :channels],
      &expiry_change/1
    )
  end

  test "CHANGE commanding cancel command_group:* scales with unrelated channels", ctx do
    Scaling.assert_scales(
      ctx.groups,
      [endpoint: "CHANGE commanding cancel command_group:*", quantity: :channels],
      &cancel_change/1
    )
  end
end
