defmodule CadenceWeb.Scaling do
  @moduledoc """
  The scaling harness (P1 section 5, DEC-P1-1): does an endpoint's cost stay the same when the
  thing it could grow with gets ten times bigger?

  A test builds two worlds with one recipe (`worlds/2`, once per module, see
  `CadenceWeb.ScalingCase`), then calls `assert_scales/3` per endpoint:

      Scaling.assert_scales(worlds, [endpoint: "GET /counts", class: :constant], fn world ->
        get(world.conn, world.base <> "/counts")
      end)

  The function receives a world and returns the request's `Plug.Conn` (cost read from the request),
  or a cost map (`block/1` for a function call, `channel/3` for a channel step). Any set-up the
  request needs (a fresh group to decide on) happens inside the function before the measured
  call, because the cost is the request's own.

  ## The rule (every size is measured the same way)

  One discarded warm-up, then two measured runs; the cost at a size is the larger of the two, and
  `unstable` is reported when the two runs differ.

  | class | statements | rows returned |
  | --- | --- | --- |
  | `:constant` (default) | exactly equal | `rows(N2) - rows(N1) <= 8` |
  | `:page` (a list called with `limit:`) | exactly equal; page 2 costs what page 1 costs | as `:constant` |
  | `:output` (one row per spacecraft by design; a reviewed list) | exactly equal | `<= ceil(rows(N1) * N2 / N1) + 8` |

  A page's rows include the fixed reads (session, scope), so "rows within the limit" is checked as
  growth: a page of `limit` rows at `N2 > limit` may add at most 8 rows over the same page at `N1`.

  ## Known findings (DEC-ORCH-4)

  `known_findings/0` is the registry, keyed `{endpoint, quantity}` with the `QA-n` ids. An endpoint
  in it must fail; if it passes, the test fails until the entry is removed, so the list only
  shrinks. Nothing here is a skip.
  """

  import ExUnit.Assertions

  alias CadenceWeb.Observability.RequestCost

  @rows_allowance 8
  @default_sizes {4, 40}

  # {endpoint, quantity} => the findings (AUDIT.md) that explain the failure. Endpoint is "<METHOD> <path under the mission>" with
  # the `action` for a write ("POST /command-groups/:id/decision"), a channel join ("JOIN mission:*"),
  # or a snapshot ("SNAPSHOT fleet").
  @known_findings %{}

  @type cost :: %{
          queries: non_neg_integer(),
          rows: non_neg_integer(),
          statements: map(),
          statement_rows: map()
        }

  @doc """
  The first listen port of a world of `n` things (spacecraft, transports): `20_000 + n * 1_000`.
  A listen port is one mission's, so worlds of different sizes take ranges that never overlap, and
  the base is deterministic. A world uses `base + 1` up to `base + 999`, and the highest base the
  guard allows (`n` = 45) keeps every port under 65_535.
  """
  @spec listen_port_base(pos_integer()) :: pos_integer()
  def listen_port_base(n) when is_integer(n) and n in 1..45, do: 20_000 + n * 1_000

  @doc "The registered known findings: `%{{endpoint, quantity} => [\"QA-n\"]}`."
  @spec known_findings() :: %{{String.t(), atom()} => [String.t()]}
  def known_findings, do: @known_findings

  @doc """
  Builds the two worlds with the same `build` function (`build.(n)`), in the calling process (the
  module's shared sandbox owner, `CadenceWeb.ScalingCase`). Returns `%{sizes: {n1, n2}, small:
  world, large: world}`.
  """
  @spec worlds((pos_integer() -> world), keyword()) :: %{
          sizes: {pos_integer(), pos_integer()},
          small: world,
          large: world
        }
        when world: term()
  def worlds(build, opts \\ []) when is_function(build, 1) do
    {n1, n2} = Keyword.get(opts, :sizes, @default_sizes)
    %{sizes: {n1, n2}, small: build.(n1), large: build.(n2)}
  end

  @doc "Measures a function call (no HTTP): the cost map of everything it and its Tasks queried."
  @spec block((-> term())) :: cost()
  def block(fun) do
    {_result, cost} = RequestCost.measure_block(fun)
    cost
  end

  @doc """
  Measures one channel step through the `[:cadence, :channel, :cost]` event (the channel process,
  not the caller, makes the queries). `fun` joins or subscribes; the event with `event` and
  `name` that arrives while it runs is the cost.
  """
  @spec channel(:join | :snapshot, String.t(), (-> term())) :: cost()
  def channel(event, name, fun) do
    me = self()
    ref = make_ref()
    handler = {__MODULE__, ref}

    :telemetry.attach(
      handler,
      [:cadence, :channel, :cost],
      fn _event, measurements, metadata, _config ->
        if metadata.event == event and metadata.name == name,
          do:
            send(
              me,
              {ref, Map.merge(measurements, Map.take(metadata, [:statements, :statement_rows]))}
            )
      end,
      nil
    )

    try do
      fun.()

      receive do
        {^ref, cost} -> cost
      after
        5_000 -> flunk("no #{event} cost event for channel step #{name}")
      end
    after
      :telemetry.detach(handler)
    end
  end

  @doc """
  Measures what open channels read because of a change they are not about (R48b): `fun` makes the
  change (a write, a publish) and returns once the change has been announced; every
  `[:cadence, :channel, :cost]` step (`:push` or `:snapshot`) the channels in `pids` report
  afterwards is summed into one cost map. A channel that ignores the change reports nothing, so
  an unrelated channel adds 0.

  The collection ends when every channel has handled what is in its mailbox
  (`:sys.get_state/1`) and no step has been reported for `quiet_ms` (a read starts within the
  channel's own throttle, which the tests set to 0), checked again until a round adds nothing.
  """
  @spec channels([pid()], (-> term()), non_neg_integer()) :: cost()
  def channels(pids, fun, quiet_ms \\ 250) do
    me = self()
    ref = make_ref()
    handler = {__MODULE__, ref}
    watched = MapSet.new(pids)

    :telemetry.attach(
      handler,
      [:cadence, :channel, :cost],
      fn _event, measurements, metadata, _config ->
        if metadata.event in [:push, :snapshot] and MapSet.member?(watched, self()),
          do: send(me, {ref, measurements})
      end,
      nil
    )

    try do
      fun.()

      settle_channels(pids, ref, quiet_ms, %{
        queries: 0,
        rows: 0,
        statements: %{},
        statement_rows: %{}
      })
    after
      :telemetry.detach(handler)
    end
  end

  # A channel that is reading answers `:sys.get_state/1` only when it has finished, so the
  # channels are never closed in the middle of a read (the reads of many channels queue on the
  # test's one connection and can outlast the quiet period).
  defp settle_channels(pids, ref, quiet_ms, cost) do
    Enum.each(pids, &:sys.get_state/1)

    case sum_steps(ref, quiet_ms, cost) do
      ^cost -> cost
      more -> settle_channels(pids, ref, quiet_ms, more)
    end
  end

  defp sum_steps(ref, quiet_ms, cost) do
    receive do
      {^ref, step} ->
        sum_steps(ref, quiet_ms, %{
          cost
          | queries: cost.queries + step.queries,
            rows: cost.rows + step.rows
        })
    after
      quiet_ms -> cost
    end
  end

  @doc """
  Measures calls instead of statements: runs `fun` while counting the telemetry events named in
  `events` whose metadata `keep?` accepts, and returns a cost map whose `queries` is
  `weigh.(count of the first event)`. `fun` is the whole write; when it returns, the measurement
  also waits (up to 500 ms) for one event of the last name in `events` if the code under test
  emits one (a coalescing flush), so a delayed flush is counted. The count is of calls, so
  `rows` is 0 and the harness's equality rule applies to the calls alone.
  """
  @spec counted([[atom()]], (map() -> boolean()), (-> term()), (non_neg_integer() -> integer())) ::
          cost()
  def counted([count_event, settle_event], keep?, fun, weigh) do
    me = self()
    ref = make_ref()
    handler = {__MODULE__, ref}

    :telemetry.attach_many(
      handler,
      [count_event, settle_event],
      fn event, _measurements, metadata, _config ->
        if keep?.(metadata), do: send(me, {ref, event})
      end,
      nil
    )

    try do
      fun.()
      settle(ref, settle_event)
      count = drain(ref, count_event, 0)
      %{queries: weigh.(count), rows: 0, statements: %{}, statement_rows: %{}}
    after
      :telemetry.detach(handler)
    end
  end

  defp settle(ref, settle_event) do
    receive do
      {^ref, ^settle_event} -> :ok
    after
      500 -> :ok
    end
  end

  defp drain(ref, count_event, count) do
    receive do
      {^ref, ^count_event} -> drain(ref, count_event, count + 1)
      {^ref, _other} -> drain(ref, count_event, count)
    after
      0 -> count
    end
  end

  @doc """
  Measures `run` against both worlds and checks the rule. Options: `:endpoint` (required, the
  label), `:quantity` (default `:spacecraft`), `:class` (default `:constant`), `:limit` (the page
  size, with `:page`), `:page2` (a function like `run` that fetches page 2, with `:page`).

  Returns `:ok`, or `{:error, report}` listing both sizes and the statements that differ.
  """
  @spec check(map(), keyword(), (term() -> Plug.Conn.t() | cost())) :: :ok | {:error, String.t()}
  def check(%{sizes: {n1, n2}} = worlds, opts, run) do
    class = Keyword.get(opts, :class, :constant)
    small = measure(worlds.small, run)
    large = measure(worlds.large, run)
    page2 = if class == :page, do: measure_page2(worlds.large, opts, run)

    problems =
      statement_problems(small, large) ++
        row_problems(class, small, large, {n1, n2}) ++ page2_problems(page2, large)

    case problems do
      [] -> :ok
      _ -> {:error, report(opts, {n1, n2}, small, large, problems)}
    end
  end

  @doc """
  `check/3` with the known-finding rule: an endpoint in the registry must fail (and the failure
  names its `QA-n`); one that passes while registered fails the test, until the entry is removed.
  """
  @spec assert_scales(map(), keyword(), (term() -> Plug.Conn.t() | cost())) :: :ok
  def assert_scales(worlds, opts, run), do: assert_scales(worlds, opts, run, @known_findings)

  @doc """
  `assert_scales/3` against the given registry instead of the product's (the rule's own test
  injects one, so it never depends on a live entry).
  """
  @spec assert_scales(map(), keyword(), (term() -> Plug.Conn.t() | cost()), map()) :: :ok
  def assert_scales(worlds, opts, run, known_findings) do
    key = {Keyword.fetch!(opts, :endpoint), Keyword.get(opts, :quantity, :spacecraft)}

    case {check(worlds, opts, run), Map.fetch(known_findings, key)} do
      {:ok, :error} ->
        :ok

      {{:error, _report}, {:ok, _id}} ->
        :ok

      {{:error, report}, :error} ->
        flunk(report)

      {:ok, {:ok, id}} ->
        flunk("#{inspect(key)} now scales; remove its known finding #{Enum.join(id, ", ")}")
    end
  end

  defp measure(world, run) do
    _warm_up = cost_of(run.(world))
    first = cost_of(run.(world))
    second = cost_of(run.(world))
    best = Enum.max_by([first, second], &{&1.queries, &1.rows})
    Map.put(best, :unstable, {first.queries, first.rows} != {second.queries, second.rows})
  end

  defp measure_page2(world, opts, run) do
    page2 = Keyword.fetch!(opts, :page2)
    _ = run.(world)
    cost_of(page2.(world))
  end

  defp cost_of(%Plug.Conn{private: %{cadence_request_cost: %{statement_rows: _} = cost}}),
    do: cost

  defp cost_of(%{queries: _, rows: _, statements: _, statement_rows: _} = cost), do: cost

  defp statement_problems(%{queries: same}, %{queries: same}), do: []

  defp statement_problems(small, large),
    do: ["statements: #{small.queries} at N1, #{large.queries} at N2 (must be equal)"]

  defp row_problems(:output, small, large, {n1, n2}) do
    allowed = ceil(small.rows * n2 / n1) + @rows_allowance

    if large.rows <= allowed,
      do: [],
      else: ["rows: #{small.rows} at N1, #{large.rows} at N2 (output allows #{allowed})"]
  end

  defp row_problems(_constant_or_page, small, large, _sizes) do
    if large.rows - small.rows <= @rows_allowance,
      do: [],
      else: [
        "rows: #{small.rows} at N1, #{large.rows} at N2 (growth must be within #{@rows_allowance})"
      ]
  end

  defp page2_problems(nil, _large), do: []

  defp page2_problems(page2, large) do
    if page2.queries == large.queries,
      do: [],
      else: ["page 2 ran #{page2.queries} statements, page 1 ran #{large.queries}"]
  end

  defp report(opts, {n1, n2}, small, large, problems) do
    endpoint = Keyword.fetch!(opts, :endpoint)
    quantity = Keyword.get(opts, :quantity, :spacecraft)

    """
    #{endpoint} does not scale with #{quantity} (#{Keyword.get(opts, :class, :constant)}): N1=#{n1}, N2=#{n2}
      #{Enum.join(problems, "\n  ")}
      N1: #{summary(small)}
      N2: #{summary(large)}
    #{differing_statements(small, large)}
    """
  end

  defp summary(cost) do
    "#{cost.queries} statements, #{cost.rows} rows" <>
      if(cost.unstable, do: ", unstable", else: "")
  end

  # Statements whose run count or rows returned differ between the sizes; biggest growth first.
  defp differing_statements(small, large) do
    rows =
      for sql <- Enum.uniq(Map.keys(small.statements) ++ Map.keys(large.statements)),
          {a, b} = {stat(small, sql), stat(large, sql)},
          a != b do
        {elem(b, 1) - elem(a, 1) + elem(b, 0) - elem(a, 0),
         "  #{pad(a)} -> #{pad(b)}  #{String.slice(sql, 0, 160)}"}
      end

    case rows |> Enum.sort_by(&elem(&1, 0), :desc) |> Enum.take(12) do
      [] ->
        "  (the statements and their rows are the same)"

      top ->
        "  statements that differ (N1 -> N2, as runs/rows):\n" <>
          Enum.map_join(top, "\n", &elem(&1, 1))
    end
  end

  defp stat(cost, sql),
    do: {Map.get(cost.statements, sql, 0), Map.get(cost.statement_rows, sql, 0)}

  defp pad({runs, rows}), do: String.pad_leading("#{runs}/#{rows}", 7)
end
