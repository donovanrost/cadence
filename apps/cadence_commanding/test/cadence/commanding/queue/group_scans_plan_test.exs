defmodule Cadence.Commanding.Queue.GroupScansPlanTest do
  @moduledoc """
  QA-2208 and QA-2209: the plan of the two group reads that had no index for their predicate.

    * The Commands list (`CommandGroupViews.Search.page/4`) orders a mission's groups newest first
      and takes a page. With an index on `(organization_id, mission_id, requested_at, id)` the plan
      stops after the page; without one it reads every group of the mission and sorts them.
    * The `expired_group` attention source reads a mission's `expired` events of the last 7 days.
      With an index on `(organization_id, mission_id, kind, at)` the plan reads the expired events
      only; without one it reads (and discards) every event of the group.

  The proof is EXPLAIN (ANALYZE) of the statements captured from the real calls, in the test's
  transaction, over many groups and events of one mission and a few of another. No time is
  measured: the plan's actual rows are what is asserted.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Commanding.CommandGroupViews.Search
  alias Cadence.Commanding.Queue.Groups.ExpiryAcknowledgement
  alias Cadence.Platform.Repo

  @org "org-plan"
  @mission "mission-plan"
  @groups 2_000
  @page 25
  @events 4_000
  @expired 12

  setup do
    Repo.query!(
      """
      INSERT INTO commanding.command_groups
        (command_group_id, organization_id, mission_id, state, title, requested_by_document,
         targets_document, commands_document, requested_at, resolved_at, member_count, inserted_at, updated_at)
      SELECT 'g-' || n, $1::text, CASE WHEN n % 20 = 0 THEN 'other' ELSE $2::text END,
             CASE WHEN n % 2 = 0 THEN 'queued' ELSE 'approval_pending' END, 'Group ' || n, '{}'::jsonb,
             '{"value": []}'::jsonb, '{"value": []}'::jsonb,
             now()::timestamp - make_interval(secs => n::float8), now()::timestamp, 1,
             now()::timestamp, now()::timestamp
      FROM generate_series(1, $3) AS n
      """,
      [@org, @mission, @groups]
    )

    Repo.query!(
      """
      INSERT INTO commanding.command_group_events
        (event_id, command_group_id, organization_id, mission_id, kind, at, payload_document)
      SELECT 'e-' || n, 'g-' || (n % $4 + 1), $1::text, $2::text,
             CASE WHEN n <= $5 THEN 'expired' ELSE (ARRAY['submitted','approved','note','completed'])[n % 4 + 1] END,
             now()::timestamp - make_interval(secs => (n * 10)::float8), '{}'::jsonb
      FROM generate_series(1, $3) AS n
      """,
      [@org, @mission, @events, @groups, @expired]
    )

    Repo.query!("ANALYZE commanding.command_groups")
    Repo.query!("ANALYZE commanding.command_group_events")
    Repo.query!("SET LOCAL enable_seqscan = off")
    :ok
  end

  defp capture(fun, table) do
    me = self()
    ref = make_ref()
    handler = {__MODULE__, ref}

    :telemetry.attach(
      handler,
      [:cadence, :repo, :query],
      fn _event, _measurements, meta, _config ->
        if meta.query =~ ~s(FROM "commanding"."#{table}") and meta.query =~ "ORDER BY",
          do: send(me, {ref, {meta.query, meta.params}})
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler)
    end

    drain(ref, [])
  end

  defp drain(ref, acc) do
    receive do
      {^ref, statement} -> drain(ref, [statement | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp nodes(%{"Plans" => children} = node), do: [node | Enum.flat_map(children, &nodes/1)]
  defp nodes(node), do: [node]

  # The rows the scans of `table` produced and threw away.
  defp touched(statements, table) do
    statements
    |> Enum.flat_map(fn {sql, params} ->
      [[[%{"Plan" => root}]]] = Repo.query!("EXPLAIN (ANALYZE, FORMAT JSON) " <> sql, params).rows
      nodes(root)
    end)
    |> Enum.filter(&(&1["Relation Name"] == table and &1["Node Type"] =~ "Scan"))
    |> Enum.map(
      &((&1["Actual Rows"] + Map.get(&1, "Rows Removed by Filter", 0)) * &1["Actual Loops"])
    )
    |> Enum.sum()
  end

  test "the Commands list reads about a page of groups, not the mission's groups" do
    statements =
      capture(
        fn -> {:ok, _page} = Search.page(@org, @mission, "u1", limit: @page) end,
        "command_groups"
      )

    assert statements != []
    assert touched(statements, "command_groups") <= @page * 4
  end

  test "the expired source reads the expired events of the mission, not every event" do
    statements =
      capture(fn -> ExpiryAcknowledgement.events(@org, @mission) end, "command_group_events")

    assert statements != []
    assert touched(statements, "command_group_events") <= @expired * 4
  end
end
