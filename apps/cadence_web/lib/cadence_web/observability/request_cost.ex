defmodule CadenceWeb.Observability.RequestCost do
  @moduledoc """
  Measures the HTTP request up to response headers. Queries issued by a Task
  count towards the first request in its `$callers` chain.
  """

  import Plug.Conn

  alias Cadence.Platform.Observability, as: PlatformObservability
  alias CadenceWeb.Observability.Area

  require Logger
  require OpenTelemetry.Tracer

  @key {__MODULE__, :scope}
  @query_event [:cadence, :repo, :query]
  @channel_event [:cadence, :channel, :cost]
  @mode Application.compile_env(:cadence_web, :request_cost, false)

  # A statement that runs more than this many times in one request is "repeated". Requests do
  # legitimately run the same statement two or three times (a scope lookup, an authorization
  # re-check, a lookup before and after a write). An N+1 repeats once per row, so it passes 3 as
  # soon as a list has 4 rows; 3 keeps the signal quiet on healthy requests. DEC-P2-2.
  @repeat_after 3
  # Distinct statements kept per request or join; the rest only count in `statements_dropped`.
  # A measuring block (tests, the scaling helper) keeps all of them.
  @request_statement_cap 128
  @reported_statements 5

  # Cost split by the area whose data the statements read (QA F3b, DEC-F3b-1): one slot pair per
  # area (database time in native units, rows), plus `unknown`.
  @areas PlatformObservability.area_names() ++
           [PlatformObservability.unknown_area()]
  @area_slot @areas |> Enum.with_index() |> Map.new()

  @queries 1
  @db_time 2
  @queue_time 3
  @rows 4
  @distinct 5
  @dropped 6

  def setup do
    case :telemetry.attach(
           __MODULE__,
           @query_event,
           &__MODULE__.handle_event/4,
           nil
         ) do
      :ok -> :ok
      {:error, :already_exists} -> :ok
    end
  end

  defmacro __before_compile__(_env) do
    quote do
      defoverridable call: 2

      def call(conn, opts) do
        # Register on the original conn so Phoenix's error renderer sees the callback too.
        unquote(__MODULE__).measure(conn, @request_cost, fn conn -> super(conn, opts) end)
      end
    end
  end

  def measure(conn, mode, dispatch) do
    scope = new_scope(@request_statement_cap)
    previous = Process.put(@key, scope)
    started_at = System.monotonic_time()

    conn =
      register_before_send(conn, fn conn ->
        cost = cost(scope, started_at)
        set_span_attributes(cost)
        report(conn, with_statements(cost, scope, mode), mode)
      end)

    try do
      dispatch.(conn)
    after
      restore(previous)
      :ets.delete(scope.table)
    end
  end

  @doc """
  Runs `fun` and returns `{result, cost}` with the queries it made (and its Tasks' queries).

  `cost` is `%{queries, rows, db_ms, queue_ms, wall_ms, repeated, by_area, statements}`, where `statements`
  is the full histogram `%{normalised_sql => times_run}` (transaction control left out). For tests
  and the scaling helper: no HTTP, no headers. Needs the handler attached (`setup/0`, which the
  test and dev environments do at boot).
  """
  @spec measure_block((-> result)) :: {result, map()} when result: term()
  def measure_block(fun) when is_function(fun, 0) do
    scope = new_scope(:infinity)
    previous = Process.put(@key, scope)
    started_at = System.monotonic_time()

    try do
      result = fun.()

      {result,
       cost(scope, started_at)
       |> Map.put(:statements, histogram(scope))
       |> Map.put(:statement_rows, statement_rows(scope))}
    after
      restore(previous)
      :ets.delete(scope.table)
    end
  end

  @doc """
  Measures one channel step: a join (`:join`), the first snapshot a subscription pushes
  (`:snapshot`), a later read that follows a change (`:push`) or the work done for a client's message (`:set`). `name` is a fixed word for the channel or snapshot ("mission", "fleet", "view");
  `module` is the channel module, whose namespace gives the span's `cadence.area`.

  Returns what `fun` returns. The cost goes on a `cadence.channel.<event>` span and out as
  `[:cadence, :channel, :cost]` telemetry, and in development into the log. Where request cost is
  off (every environment but dev and test) it only calls `fun`.
  """
  @spec channel(:join | :snapshot | :push | :set, String.t(), module(), (-> result)) :: result
        when result: term()
  def channel(event, name, module, fun)
      when event in [:join, :snapshot, :push, :set] and is_function(fun, 0) do
    if @mode do
      OpenTelemetry.Tracer.with_span "cadence.channel.#{event}" do
        {result, cost} = measure_block(fun)
        report_channel(event, name, module, Map.delete(cost, :statements), cost.statements)
        result
      end
    else
      fun.()
    end
  end

  @doc "The span attributes of a cost map (names are DEC-P2-1)."
  @spec span_attributes(map()) :: [{String.t(), term()}]
  def span_attributes(cost) do
    [
      {"cadence.db.queries", cost.queries},
      {"cadence.db.ms", cost.db_ms},
      {"cadence.db.rows", cost.rows},
      {"cadence.db.repeated", cost.repeated}
    ] ++ area_attributes(Map.get(cost, :by_area, %{}))
  end

  # `cadence.db.ms.<area>` and `cadence.db.rows.<area>` for each area a statement read (DEC-F3b-1).
  defp area_attributes(by_area) do
    Enum.flat_map(by_area, fn {area, %{db_ms: db_ms, rows: rows}} ->
      [{"cadence.db.ms." <> area, db_ms}, {"cadence.db.rows." <> area, rows}]
    end)
  end

  @doc "Turns an SQL text into the key statements are counted under."
  @spec normalise(binary()) :: binary()
  def normalise(sql) do
    sql
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
    |> String.replace(~r/\$\d+(?:, ?\$\d+)+/, "$*")
  end

  @doc false
  def handle_event(@query_event, measurements, metadata, _config) do
    scope = Process.get(@key) || caller_scope(Process.get(:"$callers", []))

    if scope do
      counters = scope.counters
      db_time = (measurements[:query_time] || 0) + (measurements[:decode_time] || 0)

      :atomics.add(counters, @queries, 1)
      :atomics.add(counters, @db_time, db_time)
      :atomics.add(counters, @queue_time, measurements[:queue_time] || 0)
      :atomics.add(counters, @rows, rows(metadata[:result]))
      count_statement(scope, metadata[:query], rows(metadata[:result]))
      count_area(scope.areas, metadata[:query], db_time, rows(metadata[:result]))
    end
  end

  defp count_area(areas, query, db_time, rows) do
    slot = Map.fetch!(@area_slot, PlatformObservability.area_of_statement(query)) * 2 + 1
    :atomics.add(areas, slot, db_time)
    :atomics.add(areas, slot + 1, rows)
  end

  defp rows({:ok, %{num_rows: rows}}) when is_integer(rows), do: rows
  defp rows(_result), do: 0

  defp count_statement(scope, query, rows) when is_binary(query) do
    statement = normalise(query)

    if not transaction_control?(statement), do: put_statement(scope, statement, rows)
  end

  defp count_statement(_scope, _query, _rows), do: :ok

  defp transaction_control?(statement) when byte_size(statement) > 40, do: false

  defp transaction_control?(statement) do
    case String.downcase(statement) do
      "begin" <> _ -> true
      "commit" <> _ -> true
      "rollback" <> _ -> true
      "savepoint" <> _ -> true
      "release savepoint" <> _ -> true
      _other -> false
    end
  end

  defp put_statement(%{counters: counters, table: table, cap: cap}, statement, rows) do
    if cap != :infinity and :atomics.get(counters, @distinct) >= cap and
         not :ets.member(table, statement) do
      :atomics.add(counters, @dropped, 1)
    else
      if hd(:ets.update_counter(table, statement, [{2, 1}, {3, rows}], {statement, 0, 0})) == 1,
        do: :atomics.add(counters, @distinct, 1)
    end
  rescue
    # A Task finished after its request, whose table is gone.
    ArgumentError -> :ok
  end

  defp new_scope(cap) do
    %{
      counters: :atomics.new(6, signed: false),
      areas: :atomics.new(length(@areas) * 2, signed: false),
      table: :ets.new(__MODULE__, [:set, :public, write_concurrency: true]),
      cap: cap
    }
  end

  defp restore(nil), do: Process.delete(@key)
  defp restore(previous), do: Process.put(@key, previous)

  defp cost(%{counters: counters, areas: areas} = scope, started_at) do
    histogram = histogram(scope)

    %{
      queries: :atomics.get(counters, @queries),
      db_ms: milliseconds(:atomics.get(counters, @db_time)),
      queue_ms: milliseconds(:atomics.get(counters, @queue_time)),
      wall_ms: milliseconds(System.monotonic_time() - started_at),
      rows: :atomics.get(counters, @rows),
      repeated: repeated(histogram),
      repeated_statements: repeated_statements(histogram),
      statements_dropped: :atomics.get(counters, @dropped),
      by_area: by_area(areas)
    }
  end

  # `%{area => %{db_ms, rows}}` for the areas a statement read.
  defp by_area(areas) do
    @area_slot
    |> Enum.map(fn {area, index} ->
      slot = index * 2 + 1
      {area, :atomics.get(areas, slot), :atomics.get(areas, slot + 1)}
    end)
    |> Enum.filter(fn {_area, native, rows} -> native > 0 or rows > 0 end)
    |> Map.new(fn {area, native, rows} -> {area, %{db_ms: milliseconds(native), rows: rows}} end)
  end

  # `%{statement => rows returned}`, the statement-level view of the rows measure.
  defp statement_rows(%{table: table}) do
    table |> :ets.tab2list() |> Map.new(fn {statement, _times, rows} -> {statement, rows} end)
  rescue
    ArgumentError -> %{}
  end

  defp histogram(%{table: table}) do
    table |> :ets.tab2list() |> Map.new(fn {statement, times, _rows} -> {statement, times} end)
  rescue
    ArgumentError -> %{}
  end

  # Executions of the statements that ran more than `@repeat_after` times.
  defp repeated(histogram) do
    for {_statement, times} <- histogram,
        times > @repeat_after,
        reduce: 0,
        do: (sum -> sum + times)
  end

  defp repeated_statements(histogram) do
    histogram
    |> Enum.filter(fn {_statement, times} -> times > @repeat_after end)
    |> Enum.sort_by(fn {_statement, times} -> -times end)
    |> Enum.take(@reported_statements)
    |> Enum.map(fn {statement, times} ->
      %{times: times, sql: String.slice(statement, 0, 240)}
    end)
  end

  defp caller_scope(callers) do
    Enum.find_value(callers, fn caller ->
      case Process.info(caller, {:dictionary, @key}) do
        {{:dictionary, @key}, %{counters: _} = scope} -> scope
        _ -> nil
      end
    end)
  end

  defp set_span_attributes(cost) do
    OpenTelemetry.Tracer.set_attributes(span_attributes(cost))
  end

  defp report_channel(event, name, module, cost, statements) do
    repeated =
      cost.repeated_statements

    :telemetry.execute(
      @channel_event,
      Map.take(cost, [:queries, :db_ms, :queue_ms, :wall_ms, :rows, :repeated]),
      %{
        event: event,
        name: name,
        statements: statements,
        statement_rows: Map.get(cost, :statement_rows, %{})
      }
    )

    OpenTelemetry.Tracer.set_attributes(
      span_attributes(cost) ++
        [
          {"cadence.channel.event", Atom.to_string(event)},
          {"cadence.channel.name", name},
          {"cadence.area", Area.of_module(module)}
        ]
    )

    if @mode == :dev do
      Logger.info(
        cost
        |> Map.delete(:repeated_statements)
        |> Map.merge(%{event: event, name: name, repeated_statements: repeated}),
        cadence_event: :channel_cost
      )
    end
  end

  # In test the request keeps its statement histogram, so the scaling helper can say which
  # statements grew; dev logs and headers carry the counts only.
  defp with_statements(cost, scope, :test),
    do:
      cost
      |> Map.put(:statements, histogram(scope))
      |> Map.put(:statement_rows, statement_rows(scope))

  defp with_statements(cost, _scope, _mode), do: cost

  defp report(conn, cost, :test), do: put_private(conn, :cadence_request_cost, cost)

  defp report(conn, cost, :dev) do
    Logger.info(
      Map.merge(cost, %{method: conn.method, route: route_pattern(conn), status: conn.status}),
      cadence_event: :request_cost
    )

    put_resp_header(
      conn,
      "x-cadence-db",
      "queries=#{cost.queries}; db_ms=#{cost.db_ms}; " <>
        "queue_ms=#{cost.queue_ms}; wall_ms=#{cost.wall_ms}; " <>
        "rows=#{cost.rows}; repeated=#{cost.repeated}"
    )
  end

  defp route_pattern(conn) do
    case Phoenix.Router.route_info(CadenceWeb.Router, conn.method, conn.path_info, conn.host) do
      %{route: pattern} -> pattern
      :error -> nil
    end
  end

  defp milliseconds(native) do
    System.convert_time_unit(native, :native, :microsecond) / 1_000
  end
end
