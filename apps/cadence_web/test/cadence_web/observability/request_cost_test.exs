defmodule CadenceWeb.Observability.RequestCostTest do
  use ExUnit.Case, async: true

  import Plug.Conn
  import Plug.Test

  require OpenTelemetry.Tracer
  require Record

  alias CadenceWeb.Observability.RequestCost

  Record.defrecordp(
    :span,
    Record.extract(:span, from_lib: "opentelemetry/include/otel_span.hrl")
  )

  @query_event [:cadence, :repo, :query]

  test "counts native query, decode and queue times from the request and nested tasks" do
    conn =
      RequestCost.measure(conn(:get, "/health/ready"), :test, fn conn ->
        query(query_time: 1_000, decode_time: 500, queue_time: 250)

        Task.async(fn ->
          Task.async(fn -> query(query_time: 2_000, queue_time: 750) end) |> Task.await()
        end)
        |> Task.await()

        # Work without a callers chain does not belong to the request.
        parent = self()

        spawn(fn ->
          query(query_time: 3_000)
          send(parent, :query_finished)
        end)

        assert_receive :query_finished
        send_resp(conn, 200, "")
      end)

    assert %{queries: 2, db_ms: 3.5, queue_ms: 1.0, wall_ms: wall_ms} =
             conn.private.cadence_request_cost

    assert wall_ms >= 0
    assert get_resp_header(conn, "x-cadence-db") == []

    query(query_time: 4_000)

    fresh_conn = RequestCost.measure(conn(:get, "/health/ready"), :test, &send_resp(&1, 200, ""))
    assert %{queries: 0, db_ms: +0.0, queue_ms: +0.0} = fresh_conn.private.cadence_request_cost
  end

  test "includes metrics in a development response header" do
    conn =
      RequestCost.measure(conn(:get, "/api/v1/missions/example"), :dev, fn conn ->
        query(query_time: 1_000, queue_time: 500)
        send_resp(conn, 200, "")
      end)

    assert ["queries=1; db_ms=1.0; queue_ms=0.5; wall_ms=" <> _] =
             get_resp_header(conn, "x-cadence-db")

    assert [header] = get_resp_header(conn, "x-cadence-db")
    assert header =~ ~r/; rows=0; repeated=0$/
  end

  test "sums rows returned, from the request and from nested tasks" do
    conn =
      RequestCost.measure(conn(:get, "/api/v1/x"), :test, fn conn ->
        query(rows: 3)
        Task.async(fn -> query(rows: 10) end) |> Task.await()
        # Results without a row count: an error, a nil, a result with no `num_rows`.
        query(result: {:error, :boom})
        query(result: {:ok, nil})
        query(result: {:ok, %{num_rows: nil}})
        send_resp(conn, 200, "")
      end)

    assert %{queries: 5, rows: 13} = conn.private.cadence_request_cost

    {_, header} =
      RequestCost.measure(conn(:get, "/api/v1/x"), :dev, fn conn ->
        query(rows: 7)
        send_resp(conn, 200, "")
      end)
      |> Map.fetch!(:resp_headers)
      |> List.keyfind("x-cadence-db", 0)

    assert header =~ "rows=7; repeated=0"
  end

  describe "repeated statements" do
    test "count only the statements that run more than the threshold, however they are spaced" do
      conn =
        RequestCost.measure(conn(:get, "/api/v1/x"), :test, fn conn ->
          # Four runs of one statement, written with different whitespace and parameter counts.
          query(query: "SELECT a FROM t WHERE id = $1")
          query(query: "SELECT  a\n  FROM t\tWHERE id = $1 ")
          Task.async(fn -> query(query: " SELECT a FROM t WHERE id = $1") end) |> Task.await()
          query(query: "SELECT a FROM t WHERE id = $1")
          # Exactly three runs is not repeated.
          for _ <- 1..3, do: query(query: "SELECT b FROM u")
          # Transaction control is not a statement worth counting.
          for _ <- 1..5, do: query(query: "begin")
          send_resp(conn, 200, "")
        end)

      cost = conn.private.cadence_request_cost
      assert cost.queries == 12
      assert cost.repeated == 4

      assert [%{times: 4, sql: "SELECT a FROM t WHERE id = $1"}] = cost.repeated_statements
    end

    test "measure_block returns the full histogram, normalised, for the block only" do
      query(query: "SELECT outside")

      {result, cost} =
        RequestCost.measure_block(fn ->
          query(query: "SELECT 1 WHERE x IN ($1, $2, $3)", rows: 2)
          query(query: "SELECT 1 WHERE x IN ($1,$2)")
          Task.async(fn -> query(query: "SELECT 2", rows: 1) end) |> Task.await()
          :done
        end)

      assert result == :done
      assert %{queries: 3, rows: 3} = cost
      assert cost.statements == %{"SELECT 1 WHERE x IN ($*)" => 2, "SELECT 2" => 1}
      assert cost.repeated == 0
    end

    test "measure_block nests and restores the enclosing measurement" do
      {_, outer} =
        RequestCost.measure_block(fn ->
          query(query: "SELECT outer")

          {_, inner} = RequestCost.measure_block(fn -> query(query: "SELECT inner") end)
          assert inner.statements == %{"SELECT inner" => 1}

          query(query: "SELECT outer")
        end)

      assert outer.statements == %{"SELECT outer" => 2}
    end

    test "a request keeps a bounded number of distinct statements, a block keeps them all" do
      conn =
        RequestCost.measure(conn(:get, "/api/v1/x"), :test, fn conn ->
          for n <- 1..200, do: query(query: "SELECT #{n}")
          send_resp(conn, 200, "")
        end)

      assert %{queries: 200, statements_dropped: 72} = conn.private.cadence_request_cost

      {_, cost} =
        RequestCost.measure_block(fn -> for n <- 1..200, do: query(query: "SELECT #{n}") end)

      assert map_size(cost.statements) == 200
    end
  end

  describe "channels" do
    setup do
      ref = make_ref()
      test = self()

      :telemetry.attach(
        {__MODULE__, ref},
        [:cadence, :channel, :cost],
        fn _event, measurements, metadata, _ -> send(test, {ref, measurements, metadata}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach({__MODULE__, ref}) end)
      %{ref: ref}
    end

    test "a join and a first snapshot are measured like a request", %{ref: ref} do
      assert {:ok, :joined} =
               RequestCost.channel(
                 :join,
                 "mission",
                 CadenceWeb.Console.Workspace.MissionChannel,
                 fn ->
                   query(rows: 4, query_time: 1_000)
                   Task.async(fn -> query(rows: 1, query: "SELECT c") end) |> Task.await()
                   {:ok, :joined}
                 end
               )

      assert_receive {^ref, %{queries: 2, rows: 5, repeated: 0, db_ms: db_ms}, meta}
      assert db_ms > 0
      assert %{event: :join, name: "mission", statements: %{"SELECT c" => 1}} = meta

      assert :snap =
               RequestCost.channel(
                 :snapshot,
                 "fleet",
                 CadenceWeb.Console.Workspace.MissionChannel,
                 fn -> :snap end
               )

      assert_receive {^ref, %{queries: 0, rows: 0}, %{event: :snapshot, name: "fleet"}}
    end
  end

  describe "span attributes" do
    test "the request's span carries the measures under cadence.db.*" do
      :otel_simple_processor.set_exporter(:otel_exporter_pid, self())
      name = "request-cost-#{System.unique_integer([:positive])}"

      OpenTelemetry.Tracer.with_span name do
        RequestCost.measure(conn(:get, "/api/v1/x"), :test, fn conn ->
          for _ <- 1..4, do: query(query: "SELECT a", rows: 2, query_time: 2_000)
          send_resp(conn, 200, "")
        end)
      end

      assert %{
               "cadence.db.queries" => 4,
               "cadence.db.ms" => 8.0,
               "cadence.db.rows" => 8,
               "cadence.db.repeated" => 4
             } = span_attributes(name)
    end

    test "database time and rows are split by the area whose schema the statement reads" do
      :otel_simple_processor.set_exporter(:otel_exporter_pid, self())

      {_result, cost} =
        RequestCost.measure_block(fn ->
          query(query: ~s|SELECT 1 FROM "fleet"."spacecraft" AS s0|, rows: 3, query_time: 2_000)
          query(query: ~s|SELECT 1 FROM "fleet"."types" AS s0|, rows: 1, query_time: 1_000)
          query(query: ~s|SELECT 1 FROM "telemetry"."alarms" AS a0|, rows: 5, query_time: 4_000)
          query(query: "SELECT 1", rows: 1, query_time: 1_000)
        end)

      assert %{
               "fleet" => %{db_ms: 3.0, rows: 4},
               "telemetry" => %{db_ms: 4.0, rows: 5},
               "unknown" => %{db_ms: 1.0, rows: 1}
             } == cost.by_area

      assert {"cadence.db.ms.fleet", 3.0} in RequestCost.span_attributes(cost)
      assert {"cadence.db.rows.telemetry", 5} in RequestCost.span_attributes(cost)
    end

    test "a channel step is its own span" do
      :otel_simple_processor.set_exporter(:otel_exporter_pid, self())

      RequestCost.channel(:join, "mission", CadenceWeb.Console.Workspace.MissionChannel, fn ->
        query(rows: 6)
      end)

      assert %{
               "cadence.db.queries" => 1,
               "cadence.db.rows" => 6,
               "cadence.channel.event" => "join",
               "cadence.channel.name" => "mission",
               "cadence.area" => "workspace"
             } = span_attributes("cadence.channel.join")
    end
  end

  test "the handler costs microseconds per query" do
    events = 20_000

    metadata = %{
      query: "SELECT a, b FROM t WHERE id = $1 AND x = $2",
      result: {:ok, %{num_rows: 1}}
    }

    measurements = %{query_time: 1, decode_time: 1, queue_time: 1}

    run = fn ->
      for _ <- 1..events, do: RequestCost.handle_event(@query_event, measurements, metadata, nil)
    end

    {idle_us, _} = :timer.tc(run)
    {measuring_us, {_, cost}} = :timer.tc(fn -> RequestCost.measure_block(run) end)
    measuring_us_per_query = measuring_us / events

    IO.puts(
      "request-cost handler: #{Float.round(measuring_us_per_query, 2)} us/query measuring, " <>
        "#{Float.round(idle_us / events, 2)} us/query when no request is measuring"
    )

    assert cost.queries == events
    assert measuring_us_per_query < 100
  end

  test "measures the endpoint's unmatched route response" do
    conn =
      :get
      |> conn("/unmatched-request-cost-test")
      |> CadenceWeb.Endpoint.call(CadenceWeb.Endpoint.init([]))

    assert conn.status == 404
    assert %{queries: 0, db_ms: +0.0, queue_ms: +0.0} = conn.private.cadence_request_cost
  end

  defp span_attributes(name) do
    assert_receive {:span, span(name: ^name, attributes: attributes)}, 1_000
    :otel_attributes.map(attributes)
  end

  defp query(options) do
    {meta, measurements} = Keyword.split(options, [:query, :rows, :result])

    result =
      Keyword.get_lazy(meta, :result, fn ->
        if rows = meta[:rows], do: {:ok, %{num_rows: rows}}, else: {:ok, nil}
      end)

    measurements =
      Map.new(measurements, fn {key, us} ->
        {key, System.convert_time_unit(us, :microsecond, :native)}
      end)

    total_time = measurements |> Map.values() |> Enum.sum()

    :telemetry.execute(@query_event, Map.put(measurements, :total_time, total_time), %{
      query: Keyword.get(meta, :query, "SELECT 1"),
      repo: Cadence.Platform.Repo,
      result: result,
      source: nil,
      type: :ecto_sql_query
    })
  end
end
