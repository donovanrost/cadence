defmodule Cadence.ProviderAdapters.TCPSocket.ConnectionStateWriter do
  @moduledoc false

  use GenServer

  alias Cadence.OperationalEvents
  alias Cadence.OperationalEvents.Event

  @max_pending 256
  @retry_ms 500
  @flush_timeout_ms 5_000
  @drop_event [:cadence, :provider_adapters, :tcp_socket, :connection_state_dropped]

  # The ordered table has separate slots for terminal and ordinary observations.
  # Ordinary slots have a node-wide limit. Each transport has one protected
  # terminal slot, which ordinary observations cannot overwrite.
  @admission 0
  @terminal 1
  @ordinary 2
  @omissions 3
  @slots 1
  @draining 2

  def start_link(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    limit = Keyword.get(opts, :max_pending, @max_pending)
    GenServer.start_link(__MODULE__, {name, limit}, name: name)
  end

  @spec drop_event() :: [atom()]
  def drop_event, do: @drop_event

  @spec submit(map(), atom()) :: :ok | :dropped
  def submit(attrs, writer \\ __MODULE__) do
    case :ets.lookup(writer, @admission) do
      [{@admission, pid, pending, limit}] ->
        kind = if attrs.connection_state == :disconnected, do: @terminal, else: @ordinary

        with :ok <- queue(writer, {kind, resource(attrs)}, attrs, pending, limit),
             do: wake(pid, pending)

      [] ->
        drop(:writer_unavailable)
    end
  rescue
    ArgumentError -> drop(:writer_unavailable)
  end

  @doc "Flush the transport's terminal slot after its receiver has stopped."
  def flush(scope, writer \\ __MODULE__) do
    GenServer.call(writer, {:flush, resource(scope)}, @flush_timeout_ms)
  catch
    :exit, _reason -> :deferred
  end

  @impl true
  def init({name, limit}) when is_integer(limit) and limit > 0 do
    pending = :atomics.new(2, signed: false)
    :ets.new(name, [:named_table, :public, :ordered_set, read_concurrency: true])
    :ets.insert(name, {@admission, self(), pending, limit})
    {:ok, %{table: name, pending: pending, limit: limit, cursor: @admission}}
  end

  @impl true
  def handle_info(:drain, state) do
    case pending_key(state.table, state.cursor) || pending_key(state.table, @admission) do
      nil ->
        :atomics.put(state.pending, @draining, 0)
        # A producer that found the writer busy just before the reset left its row in ETS.
        if pending_key(state.table, @admission), do: wake(self(), state.pending)
        {:noreply, %{state | cursor: @admission}}

      key ->
        case write(state, key) do
          :ok -> send(self(), :drain)
          :deferred -> Process.send_after(self(), :drain, @retry_ms)
        end

        {:noreply, %{state | cursor: key}}
    end
  end

  @impl true
  def handle_call({:flush, resource}, _from, state) do
    result =
      with :ok <- write(state, {@terminal, resource}),
           do: write(state, {@ordinary, resource})

    {:reply, result, state}
  end

  defp pending_key(table, cursor) do
    case :ets.next(table, cursor) do
      {kind, _resource} = key when kind in [@terminal, @ordinary] -> key
      _empty -> nil
    end
  end

  defp wake(pid, pending) do
    if :atomics.exchange(pending, @draining, 1) == 0, do: send(pid, :drain)
    :ok
  end

  defp queue(table, key, attrs, pending, limit) do
    case :ets.lookup(table, key) do
      [{^key, token, current, previous_count}] ->
        latest = latest_snapshot(current, attrs)

        if replace(table, key, token, latest, previous_count + 1) do
          drop(:coalesced)
          :ok
        else
          queue(table, key, attrs, pending, limit)
        end

      [] ->
        insert(table, key, attrs, pending, limit)
    end
  end

  defp replace(table, key, token, attrs, coalesced) do
    replacement = {key, make_ref(), attrs, coalesced}
    :ets.select_replace(table, [{{key, token, :_, :_}, [], [{:const, replacement}]}]) == 1
  end

  defp insert(table, {kind, resource} = key, attrs, pending, limit) do
    if reserve(kind, pending, limit) do
      if :ets.insert_new(table, {key, make_ref(), attrs, 0}) do
        :ok
      else
        release(kind, pending)
        queue(table, key, attrs, pending, limit)
      end
    else
      record_omissions(table, resource, 0, 1, 0)
      drop(:queue_full)
    end
  end

  defp reserve(@terminal, _pending, _limit), do: true

  defp reserve(@ordinary, pending, limit) do
    if :atomics.add_get(pending, @slots, 1) <= limit do
      true
    else
      release(@ordinary, pending)
      false
    end
  end

  defp release(@terminal, _pending), do: :ok
  defp release(@ordinary, pending), do: :atomics.sub(pending, @slots, 1)

  defp write(state, {kind, resource} = key) do
    case :ets.take(state.table, key) do
      [{^key, _token, attrs, coalesced}] ->
        {prior_coalesced, full, failed} = take_omissions(state.table, resource)
        coalesced = prior_coalesced + coalesced + take_coalesced(state.table, other_slot(key))

        result = persist(with_omissions(attrs, coalesced, full, failed))

        release(kind, state.pending)
        finish_write(result, state, key, attrs, {coalesced, full, failed})

      [] ->
        :ok
    end
  end

  defp other_slot({@terminal, resource}), do: {@ordinary, resource}
  defp other_slot({@ordinary, resource}), do: {@terminal, resource}

  defp take_coalesced(table, key) do
    case :ets.lookup(table, key) do
      [{^key, token, attrs, count}] when count > 0 ->
        if replace(table, key, token, attrs, 0), do: count, else: take_coalesced(table, key)

      _empty ->
        0
    end
  end

  defp finish_write(:ok, _state, _key, _attrs, _omissions), do: :ok

  defp finish_write(:error, state, {@terminal, resource} = key, attrs, {coalesced, full, failed}) do
    record_omissions(state.table, resource, coalesced, full, failed)
    queue(state.table, key, attrs, state.pending, state.limit)
    :deferred
  end

  defp finish_write(:error, state, {@ordinary, resource}, _attrs, {coalesced, full, failed}) do
    record_omissions(state.table, resource, coalesced, full, failed + 1)
    drop(:write_failed)
    :ok
  end

  defp take_omissions(table, resource) do
    case :ets.take(table, {@omissions, resource}) do
      [{_key, coalesced, full, failed}] -> {coalesced, full, failed}
      [] -> {0, 0, 0}
    end
  end

  defp record_omissions(_table, _resource, 0, 0, 0), do: :ok

  defp record_omissions(table, resource, coalesced, full, failed) do
    key = {@omissions, resource}
    :ets.update_counter(table, key, [{2, coalesced}, {3, full}, {4, failed}], {key, 0, 0, 0})
  end

  defp with_omissions(attrs, 0, 0, 0), do: attrs

  defp with_omissions(attrs, coalesced, full, failed) do
    omitted =
      %{"coalesced" => coalesced, "queue_full" => full, "write_failed" => failed}
      |> Map.reject(fn {_reason, count} -> count == 0 end)

    Map.update(attrs, :metadata, %{"omitted" => omitted}, &Map.put(&1, "omitted", omitted))
  end

  defp latest_snapshot(current, incoming) do
    if DateTime.compare(current.observed_at, incoming.observed_at) == :gt,
      do: current,
      else: incoming
  end

  defp resource(attrs), do: {attrs.organization_id, attrs.mission_id, attrs.transport_id}

  defp persist(attrs) do
    case attrs
         |> Event.from_operational_observable_state_snapshot()
         |> OperationalEvents.persist_event() do
      {:ok, _event} -> :ok
      {:error, _reason} -> :error
    end
  rescue
    _error in [DBConnection.ConnectionError, DBConnection.OwnershipError, Postgrex.Error] ->
      :error
  catch
    :exit, _reason -> :error
  end

  defp drop(reason) do
    :telemetry.execute(@drop_event, %{count: 1}, %{reason: reason})
    :dropped
  end
end
