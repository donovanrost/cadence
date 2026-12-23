defmodule Cadence.Platform.ReadMemo do
  @moduledoc """
  A request-scoped snapshot for the reads of one attention load (U61, 11-16; R49a): the load wraps
  itself in `with_memo/1`, and a source keeps a read that others share (the fleet, the stations)
  with `fetch/2`, so a load's issues, resolutions and counts share one read. Nothing in a load
  writes.

  The memo is a public ETS table owned by the process that opened it, so it dies with that
  process and a crashed request leaks nothing. The opener's tasks join it: `handle/0` names it,
  `adopt/2` runs a function with it in another process (`Cadence.Attention.Issues.Run` does this
  for every source it fans out). Without that a task would not see the memo and each shared read
  would run once per task.

  `fetch/2` is single-flight: of several processes asking for one key at once, one loads and the
  rest wait for it. Only `{:ok, value}` results are kept; anything else is not cached, and the
  waiters then load for themselves. A loader that dies (or is killed on a timeout) releases its
  waiters the same way. Nested `with_memo/1` calls share the outer memo. Outside one, `fetch/2`
  just reads.

  The configuration apply path doesn't use it (step 4, 11-15: a fleet apply now passes the
  catalog, projection and plans it read explicitly; a process-dictionary memo inside the apply
  transaction was the root cause). Keep it to read-only loads like the attention one.
  """

  @key :cadence_read_memo
  # A waiter gives up on a loader that never answers and loads for itself.
  @wait_ms 30_000

  @opaque handle :: :ets.tid()

  @spec with_memo((-> result)) :: result when result: term()
  def with_memo(fun) when is_function(fun, 0) do
    case Process.get(@key) do
      nil ->
        table = :ets.new(:cadence_read_memo, [:set, :public, read_concurrency: true])
        Process.put(@key, table)

        try do
          fun.()
        after
          Process.delete(@key)
          :ets.delete(table)
        end

      _already_memoizing ->
        fun.()
    end
  end

  @doc "The memo of the calling process, or nil outside `with_memo/1`; pass it to `adopt/2`."
  @spec handle() :: handle() | nil
  def handle, do: Process.get(@key)

  @doc "Runs `fun` as a member of the memo `handle` names (plain `fun.()` for nil)."
  @spec adopt(handle() | nil, (-> result)) :: result when result: term()
  def adopt(nil, fun) when is_function(fun, 0), do: fun.()

  def adopt(handle, fun) when is_function(fun, 0) do
    previous = Process.put(@key, handle)

    try do
      fun.()
    after
      if previous, do: Process.put(@key, previous), else: Process.delete(@key)
    end
  end

  @doc "The memoized `{:ok, value}` for `key`, or `loader.()` (kept when it's `{:ok, _}`)."
  @spec fetch(term(), (-> result)) :: result when result: term()
  def fetch(key, loader) when is_function(loader, 0) do
    case Process.get(@key) do
      nil -> loader.()
      table -> fetch(table, key, loader)
    end
  end

  defp fetch(table, key, loader) do
    case :ets.lookup(table, {:value, key}) do
      [{_key, cached}] -> cached
      [] -> claim(table, key, loader)
    end
  end

  # The first process to insert the flight entry loads; the others wait for it.
  defp claim(table, key, loader) do
    if :ets.insert_new(table, {{:flight, key}, self()}) do
      load(table, key, loader)
    else
      case :ets.lookup(table, {:flight, key}) do
        [{_key, loader_pid}] -> wait(table, key, loader, loader_pid)
        [] -> fetch(table, key, loader)
      end
    end
  end

  defp load(table, key, loader) do
    result = loader.()
    with {:ok, _value} <- result, do: :ets.insert(table, {{:value, key}, result})
    result
  after
    :ets.delete(table, {:flight, key})
    release(table, key)
  end

  defp release(table, key) do
    for [pid] <- :ets.match(table, {{:waiter, key, :"$1"}, :_}),
        do: send(pid, {:read_memo_released, table, key})

    :ok
  end

  defp wait(table, key, loader, loader_pid) do
    monitor = Process.monitor(loader_pid)
    :ets.insert(table, {{:waiter, key, self()}, true})

    # Registered before this check, so a loader that finishes after it sees the waiter.
    if :ets.lookup(table, {:flight, key}) == [{{:flight, key}, loader_pid}] do
      receive do
        {:read_memo_released, ^table, ^key} -> :ok
        {:DOWN, ^monitor, :process, ^loader_pid, _reason} -> drop_flight(table, key, loader_pid)
      after
        @wait_ms -> drop_flight(table, key, loader_pid)
      end
    end

    Process.demonitor(monitor, [:flush])
    :ets.delete(table, {:waiter, key, self()})

    receive do
      {:read_memo_released, ^table, ^key} -> :ok
    after
      0 -> :ok
    end

    fetch(table, key, loader)
  end

  # A loader that died without releasing (killed on a timeout) leaves its flight entry behind.
  defp drop_flight(table, key, loader_pid),
    do: :ets.delete_object(table, {{:flight, key}, loader_pid})
end
