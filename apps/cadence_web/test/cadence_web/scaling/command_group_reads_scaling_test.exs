defmodule CadenceWeb.Scaling.CommandGroupReadsScalingTest do
  @moduledoc """
  The reads of one command group and its channel (AU1): the group, its targets, events, preflight,
  verifier series, encodings and briefs, and joining `command_group:*` with its first snapshot.
  Scales with the fleet (4 vs 40 spacecraft, 3 targets fixed) and with the group's members (3 vs 15
  targets in a fleet of 15). Each world holds one created group, made in `setup_all` (the flow's own
  cost is `CommandGroupScalingTest`'s).

  A group's reads are one row per member by design, so for the members
  quantity they are `:output`; every other read is `:constant`.
  """
  use CadenceWeb.ScalingCase, async: false

  import Phoenix.ChannelTest, except: [connect: 2, connect: 3, push: 3]
  require Phoenix.ChannelTest

  alias CadenceWeb.{ConsoleSocket, ScalingCommandWorlds, ScalingWorlds}

  @per_member ~w(group targets events preflight verifier-series encodings briefs)

  setup_all do
    %{
      fleet: Scaling.worlds(&with_group(ScalingWorlds.command_group(&1, 3))),
      members: Scaling.worlds(&with_group(ScalingWorlds.command_group(15, &1)), sizes: {3, 15}),
      # The same group after its GO: queued, so the Commands list carries its progress.
      queued:
        Scaling.worlds(&(ScalingWorlds.command_group(15, &1) |> with_group() |> go()),
          sizes: {3, 15}
        ),
      groups: Scaling.worlds(&ScalingCommandWorlds.groups/1, sizes: {4, 40}),
      expired: Scaling.worlds(&ScalingCommandWorlds.expired_groups/1, sizes: {2, 20})
    }
  end

  defp with_group(world) do
    digest =
      world.requester
      |> post(world.base <> "/command-groups/preflight", world.body)
      |> json_response(200)
      |> get_in(["data", "digest"])

    body = Map.merge(world.body, %{"preflight_digest" => digest, "acknowledged_holds" => []})
    created = world.requester |> post(world.base <> "/command-groups", body) |> json_response(201)
    Map.put(world, :group_id, created["data"]["id"])
  end

  defp go(world) do
    shown =
      world.approver
      |> get("#{world.base}/command-groups/#{world.group_id}")
      |> json_response(200)

    decision = %{"kind" => "go", "expected_review" => shown["data"]["review_token"]}

    conn =
      post(world.approver, "#{world.base}/command-groups/#{world.group_id}/decision", decision)

    assert %{"data" => %{"state" => "queued"}} = json_response(conn, 200)
    world
  end

  for {quantity, key} <- [spacecraft: :fleet, members: :members],
      {name, suffix} <- [
        {"group", ""},
        {"targets", "/targets"},
        {"events", "/events"},
        {"preflight", "/preflight"},
        {"verifier-series", "/verifier-series"},
        {"encodings", "/encodings"},
        {"briefs", "/briefs"}
      ] do
    class = if quantity == :members and name in @per_member, do: :output, else: :constant

    test "GET /command-groups/:id#{suffix} scales with #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(key)],
        [
          endpoint: "GET /command-groups/:command_group_id#{unquote(suffix)}",
          quantity: unquote(quantity),
          class: unquote(class)
        ],
        fn world ->
          conn =
            get(
              world.requester,
              "#{world.base}/command-groups/#{world.group_id}#{unquote(suffix)}"
            )

          assert conn.status == 200, "answered #{conn.status}"
          conn
        end
      )
    end
  end

  # The Commands list carries each queued group's progress: counted in SQL, so the statements are
  # the page's whatever the members (R38, QA-2207). The rows of a fixed page of groups must not
  # grow with the members: the uplink block describes the group's first target only (R55, QA-3801).
  test "GET /command-groups scales with members", ctx do
    Scaling.assert_scales(
      ctx.queued,
      [endpoint: "GET /command-groups", quantity: :members, class: :constant],
      fn world ->
        conn = get(world.requester, "#{world.base}/command-groups")
        assert conn.status == 200, "answered #{conn.status}"
        assert [%{"progress" => progress}] = json_response(conn, 200)["data"]["groups"]
        assert Enum.sum(Map.values(progress)) == length(world.body["targets"])
        conn
      end
    )
  end

  # The phone's "Your GO" asks for the requests awaiting the viewer that target one spacecraft, by
  # SCID (R117, QA-MS302): one list read, the same statements for 4 and 40 spacecraft. SC-1 (SCID 1)
  # is a target of the one group, so the read finds it.
  test "GET /command-groups?awaiting_me=true&target=scid:N scales with the fleet", ctx do
    Scaling.assert_scales(
      ctx.fleet,
      [
        endpoint: "GET /command-groups [awaiting_me, target=scid:N]",
        quantity: :spacecraft,
        class: :constant
      ],
      fn world ->
        conn =
          get(
            world.approver,
            "#{world.base}/command-groups?awaiting_me=true&target=scid:1&limit=100"
          )

        assert conn.status == 200, "answered #{conn.status}"
        assert [%{"id" => id}] = json_response(conn, 200)["data"]["groups"]
        assert id == world.group_id
        conn
      end
    )
  end

  # The phone's "Your GO" in one read (R124, QA-11701): the oldest request awaiting the viewer on one
  # spacecraft with its re-check and HOLDs, by SCID. The same statements for 4 and 40 spacecraft.
  test "GET /command-groups/awaiting-go scales with the fleet", ctx do
    Scaling.assert_scales(
      ctx.fleet,
      [
        endpoint: "GET /command-groups/awaiting-go [target=scid:N]",
        quantity: :spacecraft,
        class: :constant
      ],
      fn world ->
        conn = get(world.approver, "#{world.base}/command-groups/awaiting-go?target=scid:1")

        assert conn.status == 200, "answered #{conn.status}"

        assert %{"group" => %{"id" => id}, "review" => %{"checks" => _}} =
                 json_response(conn, 200)["data"]

        assert id == world.group_id
        conn
      end
    )
  end

  # Contacts asks which groups wait on a pass (R80, QA-5501): the groups with a member still queued,
  # read with no member progress, so 3 members cost what 15 do.
  test "GET /command-groups/waiting scales with members", ctx do
    Scaling.assert_scales(
      ctx.queued,
      [endpoint: "GET /command-groups/waiting", quantity: :members, class: :constant],
      fn world ->
        conn = get(world.requester, "#{world.base}/command-groups/waiting")
        assert conn.status == 200, "answered #{conn.status}"
        body = json_response(conn, 200)
        assert body["meta"] == %{"groups" => 1, "more" => false}
        assert is_list(body["data"]["passes"])
        conn
      end
    )
  end

  # Investigate's Passes tab counts the queued groups on each of one spacecraft's passes (R107,
  # QA-8001): read from the spacecraft's lanes, with no member progress, so 3 members cost what 15 do.
  test "GET /spacecraft/:id/passes scales with members", ctx do
    Scaling.assert_scales(
      ctx.queued,
      [endpoint: "GET /spacecraft/:spacecraft_id/passes", quantity: :members, class: :constant],
      fn world ->
        [%{"spacecraft_id" => craft} | _rest] = world.body["targets"]
        conn = get(world.requester, "#{world.base}/spacecraft/#{craft}/passes")
        assert conn.status == 200, "answered #{conn.status}"
        assert is_map(json_response(conn, 200)["data"]["queued"])
        conn
      end
    )
  end

  # The tab of a released group: the unfinished groups are read from the open requests, not the
  # members, so a tab's page and counts cost the same for 3 targets as for 15.
  test "GET /command-groups?tab=queued scales with members", ctx do
    Scaling.assert_scales(
      ctx.queued,
      [endpoint: "GET /command-groups [tab=queued]", quantity: :members, class: :constant],
      fn world ->
        conn = get(world.requester, "#{world.base}/command-groups?tab=queued")
        assert conn.status == 200, "answered #{conn.status}"
        body = json_response(conn, 200)
        assert [%{"progress" => _}] = body["data"]["groups"]
        assert body["meta"]["counts"]["queued"] == 1
        conn
      end
    )
  end

  # The tab of the Commands list and its counts (R55): a page of 1 group and the server's counts,
  # whatever the mission holds. The counts are said, so they are checked against what was seeded.
  test "the Commands tabs scale with the groups, and count them all", ctx do
    for {tab, held} <- [pending: :odd, closed: :even] do
      Scaling.assert_scales(
        ctx.groups,
        [
          endpoint: "GET /command-groups [tab=#{tab}, limit=1]",
          quantity: :groups,
          class: :constant
        ],
        fn world ->
          conn = get(world.conn, "#{world.base}/command-groups?tab=#{tab}&limit=1")
          assert conn.status == 200, "answered #{conn.status}"
          body = json_response(conn, 200)
          assert length(body["data"]["groups"]) == 1
          assert body["meta"]["next_cursor"]

          half = if held == :odd, do: div(world.count + 1, 2), else: div(world.count, 2)
          assert body["meta"]["counts"][to_string(tab)] == half
          conn
        end
      )
    end
  end

  # The expired groups of the last day are read with their events in one statement each, not a
  # group per event (R81, QA-2209).
  test "GET /action-queue scales with expired groups", ctx do
    Scaling.assert_scales(
      ctx.expired,
      [endpoint: "GET /action-queue [expired groups]", quantity: :groups, class: :output],
      fn world ->
        conn = get(world.conn, world.base <> "/action-queue")
        assert conn.status == 200, "answered #{conn.status}"
        conn
      end
    )
  end

  # A page of a group's targets or events is read in SQL, so what it costs is the page asked for:
  # the same statements and rows for 3 members as for 15 (R38, QA-2205).
  for {name, suffix} <- [{"targets", "/targets?limit=3"}, {"events", "/events?limit=3"}] do
    test "GET /command-groups/:id/#{name} of a page of 3 does not scale with members", ctx do
      Scaling.assert_scales(
        ctx.members,
        [
          endpoint: "GET /command-groups/:command_group_id/#{unquote(name)} [limit=3]",
          quantity: :members,
          class: :constant
        ],
        fn world ->
          conn =
            get(
              world.requester,
              "#{world.base}/command-groups/#{world.group_id}#{unquote(suffix)}"
            )

          assert conn.status == 200, "answered #{conn.status}"
          conn
        end
      )
    end
  end

  defp connect!(world) do
    {:ok, socket} =
      Phoenix.ChannelTest.connect(ConsoleSocket, %{},
        connect_info: %{session: %{"user_session_token" => world.token}}
      )

    socket
  end

  defp join_group(world, event, name) do
    socket = connect!(world)
    topic = "command_group:#{world.mission.mission_id}:#{world.group_id}"

    cost =
      Scaling.channel(event, name, fn ->
        {:ok, _reply, joined} = subscribe_and_join(socket, topic, %{})
        send(self(), {:joined, joined})
      end)

    assert_received {:joined, joined}
    Process.unlink(joined.channel_pid)
    leave(joined)
    cost
  end

  for {quantity, key} <- [spacecraft: :fleet, members: :members],
      {event, name, endpoint} <- [
        {:join, "command_group", "JOIN command_group:*"},
        {:snapshot, "group", "SNAPSHOT group"}
      ] do
    test "#{endpoint} scales with #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(key)],
        [
          endpoint: unquote(endpoint),
          quantity: unquote(quantity),
          class: if(unquote(quantity) == :members, do: :output, else: :constant)
        ],
        &join_group(&1, unquote(event), unquote(name))
      )
    end
  end
end
