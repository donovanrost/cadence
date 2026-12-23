defmodule CadenceWeb.Scaling.ContactReadsScalingTest do
  @moduledoc """
  R40 (QA-2212 to QA-2215, QA-2217): the Contacts reads of the next hours do not grow with the
  fleet or with the mission's age. A world is three booked passes in the next hour and `fleet`
  spacecraft (4 vs 40), or the same with `history` flown passes behind it (4 vs 40): bookings that
  ended days ago, realized contacts settled by a replay, and pass results of an earlier provider.

  The page reads (`/passes`, `/passes/:id`, `/pass-review*`) and the queue's Contacts sources
  (settlement, start and release, and the missed-pass and station source) are measured. The
  action queue as a whole is `AttentionScalingTest`'s, with the other areas' sources.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Attention.Issues
  alias Cadence.Attention.Issues.Contracts.Query
  alias CadenceWeb.Observability.RequestCost
  alias CadenceWeb.ScalingWorlds

  alias Cadence.Contacts.{
    ContactSettlementAttention,
    ContactStartAttention,
    ContactStations.QueueSource,
    PassReleaseAttention,
    PassReview
  }

  setup_all do
    %{
      spacecraft: Scaling.worlds(&ScalingWorlds.pass_world(&1, 0)),
      history: Scaling.worlds(&ScalingWorlds.pass_world(4, &1)),
      attention_spacecraft: Scaling.worlds(&ScalingWorlds.attention_pass_world(&1, 0, 2)),
      attention_history: Scaling.worlds(&ScalingWorlds.attention_pass_world(4, &1, 2)),
      review: Scaling.worlds(&ScalingWorlds.review_world/1),
      listener: Scaling.worlds(&ScalingWorlds.listener_world/1, sizes: {12, 40})
    }
  end

  describe "attention=open (R84)" do
    for quantity <- [:spacecraft, :history] do
      test "GET /passes?attention=open is the open items' cost whatever the #{quantity}", ctx do
        Scaling.assert_scales(
          ctx[:"attention_#{unquote(quantity)}"],
          [endpoint: "GET /passes?attention=open", quantity: unquote(quantity)],
          fn world ->
            conn = get(world.conn, "#{world.base}/passes?#{window()}&attention=open&limit=5")
            assert conn.status == 200
            assert length(json_response(conn, 200)["data"]["passes"]) == 2
            conn
          end
        )
      end

      test "Issues.pass_keys follows the open items, not the #{quantity}", ctx do
        Scaling.assert_scales(
          ctx[:"attention_#{unquote(quantity)}"],
          [endpoint: "Issues.pass_keys", quantity: unquote(quantity)],
          fn world ->
            Scaling.block(fn ->
              {:ok, keys} = Issues.pass_keys(world.scope, world.mission.mission_id)
              assert length(keys.reservation_ids) == 2
            end)
          end
        )
      end
    end
  end

  defp window do
    now = DateTime.utc_now()

    "from=#{DateTime.to_iso8601(DateTime.add(now, -3_600))}&to=#{DateTime.to_iso8601(DateTime.add(now, 7_200))}"
  end

  defp review_window do
    now = DateTime.utc_now()

    "from=#{DateTime.to_iso8601(DateTime.add(now, -86_400))}&to=#{DateTime.to_iso8601(DateTime.add(now, 3_600))}"
  end

  for quantity <- [:spacecraft, :history] do
    test "GET /passes is the page's cost whatever the #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "GET /passes", quantity: unquote(quantity)],
        fn world ->
          conn = get(world.conn, "#{world.base}/passes?#{window()}")
          assert conn.status == 200
          assert length(json_response(conn, 200)["data"]["passes"]) == 3
          conn
        end
      )
    end

    test "GET /passes/:id is one pass's cost whatever the #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "GET /passes/:id", quantity: unquote(quantity)],
        fn world ->
          conn = get(world.conn, "#{world.base}/passes/#{hd(world.pass_ids)}")
          assert conn.status == 200
          conn
        end
      )
    end

    for {name, path} <- [
          {"GET /pass-review", "/pass-review"},
          {"GET /pass-review/daily", "/pass-review/daily"},
          {"GET /pass-review/rows", "/pass-review/rows"}
        ] do
      test "#{name} scales with #{quantity}", ctx do
        Scaling.assert_scales(
          ctx[unquote(quantity)],
          [endpoint: unquote(name), quantity: unquote(quantity)],
          fn world ->
            conn = get(world.conn, "#{world.base}#{unquote(path)}?#{review_window()}")
            assert conn.status == 200
            conn
          end
        )
      end
    end

    test "the Contacts attention sources read their markers, whatever the #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "Contacts attention sources", quantity: unquote(quantity)],
        fn world ->
          org = world.org.organization_id
          mission = world.mission.mission_id
          since = DateTime.add(DateTime.utc_now(), -60)

          Scaling.block(fn ->
            for source <- [
                  ContactSettlementAttention,
                  ContactStartAttention,
                  PassReleaseAttention
                ] do
              source.items(org, mission)
              source.counts(org, mission)
              source.resolved_since(org, mission, since)
            end
          end)
        end
      )
    end

    test "the missed-pass and station source follows the problem, not the #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "Contacts queue source", quantity: unquote(quantity)],
        fn world ->
          query = Query.new(world.scope, world.mission.mission_id, DateTime.utc_now())
          Scaling.block(fn -> QueueSource.issues(query) end)
        end
      )
    end

    test "Issues.for_passes is the page's cost whatever the #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "Issues.for_passes", quantity: unquote(quantity)],
        fn world ->
          passes = for id <- world.pass_ids, do: %{id: id, scheduled_contact_id: nil}

          Scaling.block(fn ->
            Issues.for_passes(world.scope, world.mission.mission_id, passes)
          end)
        end
      )
    end
  end

  describe "pass review rows page by keyset (R83, QA-4002)" do
    defp page(world, cursor) do
      filters = %{limit: 5, cursor: cursor}
      from = DateTime.add(DateTime.utc_now(), -86_400)
      to = DateTime.add(DateTime.utc_now(), 3_600)

      {result, cost} =
        RequestCost.measure_block(fn ->
          PassReview.rows(world.scope, world.mission.mission_id, from, to, filters)
        end)

      {:ok, page} = result
      {page, cost}
    end

    test "page 3 reads no skipped rows and counts nothing", %{review: %{large: world}} do
      {one, first} = page(world, nil)
      {two, _} = page(world, one.next_cursor)
      {three, third} = page(world, two.next_cursor)

      statements = Map.keys(third.statements)
      refute Enum.any?(statements, &(&1 =~ ~r/offset/i)), inspect(statements)
      refute Enum.any?(statements, &(&1 =~ ~r/count\(/i)), inspect(statements)
      assert first.queries > third.queries

      ids = for p <- [one, two, three], row <- p.rows, do: row.id
      assert length(ids) == 15
      assert ids == Enum.uniq(ids)
      assert three.total == one.total
      assert three.disputable == one.disputable
    end
  end

  describe "the holder of a listener is found by binding (R83, QA-4001)" do
    test "a listener_in_use failure reads the holder, whatever the completed contacts", ctx do
      Scaling.assert_scales(
        ctx.listener,
        [endpoint: "ContactStartAttention.items", quantity: :history],
        fn world ->
          Scaling.block(fn ->
            [item] =
              ContactStartAttention.items(world.org.organization_id, world.mission.mission_id)

            assert item.holder
          end)
        end
      )
    end
  end
end
