defmodule Cadence.Commanding.Queue.OpenRequestsCountsPlanTest do
  @moduledoc """
  R158 (QA-MS3f01): the open-counts statement (`OpenRequests.counts/4`, read by `GET /counts` on
  every screen) takes the requests of the window and the live ones, then reads each one. It joined
  those ids to `command_requests` as a hash join, and Postgres, estimating hundreds of ids, read
  the mission's every request to build the other side (23,440 rows, 2,173 pages on the aged
  restore; 164 ms cold, 1,008 ms when R156's machine was loaded). It probes the request of each id
  by key, so the rows it examines on `command_requests` do not grow with the settled history.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Commanding.Queue.OpenRequests
  alias Cadence.GroupStageFixtures, as: Stages
  alias Cadence.Platform.Repo

  setup do
    c = Stages.scope!()
    group = Stages.group!(c, 2)

    # One live request and one recent settled one.
    Stages.member!(c, group, 0, 0, %{lifecycle: :queued, entry: :pending})

    Stages.member!(c, group, 1, 0, %{
      lifecycle: :released,
      verification: :satisfied,
      entry: :released,
      attempt: {:released, :satisfied}
    })

    c
  end

  # `n` settled requests `age` old, copies of the settled one (each at a position of its own in the group).
  defp settle_more!(c, n, offset, age \\ "20 days") do
    Repo.query!(
      """
      INSERT INTO commanding.command_requests
      SELECT (jsonb_populate_record(NULL::commanding.command_requests, to_jsonb(r) ||
               jsonb_build_object('command_request_id', r.command_request_id || '-old-' || g.n || '-' || $3::text,
                                  'group_position', g.n + $4::int,
                                  'requested_at', (now() AT TIME ZONE 'utc') - $5::text::interval))).*
      FROM commanding.command_requests r, generate_series(1, $2::int) AS g(n)
      WHERE r.organization_id = $1 AND r.lifecycle_state = 'released'
        AND r.command_request_id NOT LIKE '%-old-%'
      """,
      [c.org, n, Integer.to_string(System.unique_integer([:positive])), offset, age]
    )

    Repo.query!("ANALYZE commanding.command_requests")
  end

  defp statement(c) do
    ref = make_ref()
    parent = self()
    id = "open-counts-plan-#{inspect(ref)}"
    now = DateTime.utc_now()

    :telemetry.attach(
      id,
      [:cadence, :repo, :query],
      fn _event, _measure, meta, _ -> send(parent, {ref, meta[:query], meta[:params]}) end,
      nil
    )

    try do
      OpenRequests.counts(c.org, c.mission, now, DateTime.add(now, -86_400))
    after
      :telemetry.detach(id)
    end

    receive do
      {^ref, sql, params} -> {sql, params}
    after
      0 -> flunk("no statement captured")
    end
  end

  defp request_rows_examined(c) do
    {sql, params} = statement(c)
    %{rows: rows} = Repo.query!("EXPLAIN (ANALYZE, FORMAT JSON) " <> sql, params)
    [%{"Plan" => plan}] = rows |> hd() |> hd()

    plan
    |> scans()
    |> Enum.filter(fn {relation, _rows} -> relation == "command_requests" end)
    |> Enum.map(&elem(&1, 1))
    |> Enum.sum()
  end

  # Rows each scan node examined: the ones it returned and the ones its filters threw away.
  defp scans(%{"Relation Name" => relation} = node) do
    examined =
      (node["Actual Rows"] + Map.get(node, "Rows Removed by Filter", 0) +
         Map.get(node, "Rows Removed by Index Recheck", 0)) * node["Actual Loops"]

    [{relation, examined} | children(node)]
  end

  defp scans(node), do: children(node)
  defp children(node), do: node |> Map.get("Plans", []) |> Enum.flat_map(&scans/1)

  test "the counts examine the requests of the window and the live ones, not the history", c do
    # The last day's requests: 150 of them, what the window of the counts reads.
    settle_more!(c, 150, 0, "1 hour")
    settle_more!(c, 20, 1_000)
    small = request_rows_examined(c)
    settle_more!(c, 2_000, 10_000)
    large = request_rows_examined(c)

    # A small table may be scanned whole, so the large world is not compared for equality: it
    # must not examine more than the small one did (the window's requests, probed by key).
    assert large <= small + 10, "request rows examined: #{small} at 20 settled, #{large} at 2,020"
  end
end
