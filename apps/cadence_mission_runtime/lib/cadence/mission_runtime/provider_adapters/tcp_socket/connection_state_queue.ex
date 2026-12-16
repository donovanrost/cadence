defmodule Cadence.MissionRuntime.ProviderAdapters.TCPSocket.ConnectionStateQueue do
  @moduledoc false

  use GenServer

  @max_pending 256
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
    name = Keyword.fetch!(opts, :name)
    limit = Keyword.get(opts, :max_pending, @max_pending)
    GenServer.start_link(__MODULE__, {name, limit})
  end

  def drop_event, do: @drop_event

  def submit(attrs, writer) do
    with [{@admission, pid, pending, limit}] <- :ets.lookup(writer, @admission),
         true <- Process.alive?(pid),
         kind = if(attrs.connection_state == :disconnected, do: @terminal, else: @ordinary),
         :ok <- queue(writer, {kind, resource(attrs)}, attrs, pending, limit) do
      # A producer may finish enqueueing after a replacement writer has started.
      # Wake that writer instead of the one that admitted the submission.
      wake_writer(writer)
    else
      :dropped -> :dropped
      _unavailable -> drop(:writer_unavailable)
    end
  rescue
    ArgumentError -> drop(:writer_unavailable)
  end

  defp wake_writer(table) do
    case :ets.lookup(table, @admission) do
      [{@admission, pid, pending, _limit}] -> wake(pid, pending)
      [] -> :ok
    end
  end

  def connect(table), do: GenServer.call(:ets.info(table, :owner), :connect)
  def checkout(owner, key), do: GenServer.call(owner, {:checkout, key})
  def complete(owner, result), do: GenServer.call(owner, {:complete, result})

  def initial_cursor, do: @admission
  def resource(attrs), do: {attrs.organization_id, attrs.mission_id, attrs.transport_id}
  def keys(resource), do: [{@terminal, resource}, {@ordinary, resource}]

  @impl true
  def init({table, limit}) when is_integer(limit) and limit > 0 do
    pending = :atomics.new(2, signed: false)
    :ets.new(table, [:named_table, :public, :ordered_set, read_concurrency: true])
    {:ok, %{table: table, pending: pending, limit: limit, in_flight: nil}}
  end

  @impl true
  def handle_call(:connect, {pid, _tag}, state) do
    :atomics.put(state.pending, @draining, 1)
    :ets.insert(state.table, {@admission, pid, state.pending, state.limit})
    resume_key = state.in_flight && state.in_flight.key
    {:reply, {self(), state.pending, resume_key}, state}
  end

  def handle_call({:checkout, key}, _from, %{in_flight: %{key: key} = work} = state),
    do: {:reply, work, state}

  def handle_call({:checkout, {_, resource} = key}, _from, %{in_flight: nil} = state) do
    case :ets.take(state.table, key) do
      [{^key, _token, attrs, coalesced}] ->
        {prior, full, failed} = take_omissions(state.table, resource)
        count = prior + coalesced + take_coalesced(state.table, other_slot(key))
        work = %{key: key, attrs: attrs, omissions: {count, full, failed}}

        # Keep the checked-out row and its slot reservation until the writer reports back.
        {:reply, work, %{state | in_flight: work}}

      [] ->
        {:reply, nil, state}
    end
  end

  def handle_call({:complete, result}, _from, %{in_flight: work} = state) do
    %{key: {kind, _} = key, attrs: attrs, omissions: omissions} = work
    release(kind, state.pending)
    reply = finish_write(result, state, key, attrs, omissions)
    {:reply, reply, %{state | in_flight: nil}}
  end

  def drained(table, pending) do
    :atomics.put(pending, @draining, 0)
    # A producer that found the writer busy just before the reset left its row in ETS.
    if pending_key(table, @admission), do: wake(self(), pending)
  end

  def pending_key(table, cursor) do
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

  defp latest_snapshot(current, incoming) do
    if DateTime.compare(current.observed_at, incoming.observed_at) == :gt,
      do: current,
      else: incoming
  end

  defp drop(reason) do
    :telemetry.execute(@drop_event, %{count: 1}, %{reason: reason})
    :dropped
  end
end
