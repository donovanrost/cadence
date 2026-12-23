defmodule Cadence.Workspace.Readiness.QueueCache do
  @moduledoc """
  The readiness findings the operator's queue shows, kept per mission (R49a, QA-2315).

  `Readiness.evaluate/2` is 15 to 25 statements, several of them the size of the fleet, and every
  load of the queue asked for it. The queue's setup issues change when the mission's setup does, so
  `Readiness.QueueSource` reads the findings through this cache instead:

    * **Single-flight.** One evaluation per mission at a time: a process that misses while another
      is evaluating waits for that answer. The evaluation runs in the caller (its own database
      connection and sandbox), never in this process.
    * **Invalidated by the events the readiness screen follows**: the read updates
      `configuration_changed`, `spacecraft_configuration_changed`, `stations_changed`,
      `providers_changed` and `activations_changed`, and the runtime invalidations
      `catalog_revision_changed`, `data_source_binding_changed` and `source_health_changed`. The
      cache subscribes to a mission when it first caches it. An evaluation that was running when
      an event arrived is returned to those waiting for it, not kept.
    * **A TTL backstop** (`config :cadence_workspace, readiness_queue_ttl_s`, 30 s), because source
      health is classified against a time window and an event can be missed. A setup finding
      thus appears or clears at most that late when no event announces the change.

  Only the findings are kept (a few small maps), never the tiles. `GET /readiness` does not use
  this: it calls `Readiness.mission/2` and is always authoritative.
  """

  use GenServer

  alias Cadence.Platform.ScopedReadUpdates
  alias Cadence.Workspace.Dashboards.RuntimeInvalidation
  alias Cadence.Workspace.Dashboards.RuntimeInvalidation.Event
  alias Cadence.Workspace.Readiness

  @read_updates ~w(configuration_changed spacecraft_configuration_changed stations_changed
                   providers_changed activations_changed)a
  @runtime_boundaries ~w(catalog_revision_changed data_source_binding_changed
                         source_health_changed)a
  @default_ttl_s 30
  @wait_ms 30_000

  @type key :: {organization_id :: binary(), mission_id :: binary()}

  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @doc "The readiness findings of the mission: from the cache, or one evaluation shared by everyone asking."
  @spec findings(binary(), binary()) :: [map()]
  def findings(organization_id, mission_id) do
    fetch({organization_id, mission_id}, fn ->
      Readiness.evaluate(organization_id, mission_id).findings
    end)
  end

  @doc """
  The value cached for `key`, else `loader.()` (kept for the TTL). Options `:ttl_s` and `:now_ms`
  (the monotonic clock, in ms) are for a caller that needs to say what time it is.
  Without a running cache, the loader runs every time.
  """
  @spec fetch(key(), (-> value), keyword()) :: value when value: term()
  def fetch({_organization_id, _mission_id} = key, loader, opts \\ [])
      when is_function(loader, 0) do
    now = Keyword.get_lazy(opts, :now_ms, fn -> System.monotonic_time(:millisecond) end)

    if :ets.whereis(__MODULE__) == :undefined do
      loader.()
    else
      case lookup(key, now) do
        {:hit, value} -> value
        :miss -> load(key, loader, now, opts)
      end
    end
  end

  defp lookup(key, now) do
    case :ets.lookup(__MODULE__, key) do
      [{^key, value, expires_at}] when now < expires_at -> {:hit, value}
      _missing_or_expired -> :miss
    end
  end

  defp load(key, loader, now, opts) do
    case claim(key) do
      :load ->
        try do
          value = loader.()
          :ok = GenServer.call(__MODULE__, {:done, key, value, now + ttl_ms(opts)})
          value
        catch
          kind, reason ->
            GenServer.call(__MODULE__, {:abort, key})
            :erlang.raise(kind, reason, __STACKTRACE__)
        end

      {:value, value} ->
        value

      :retry ->
        fetch(key, loader, opts)

      :unavailable ->
        loader.()
    end
  end

  defp claim(key) do
    GenServer.call(__MODULE__, {:claim, key, self()}, @wait_ms)
  catch
    :exit, _reason -> :unavailable
  end

  defp ttl_ms(opts) do
    ttl_s =
      Keyword.get_lazy(opts, :ttl_s, fn ->
        Application.get_env(:cadence_workspace, :readiness_queue_ttl_s, @default_ttl_s)
      end)

    ttl_s * 1_000
  end

  @impl true
  def init(_opts) do
    :ets.new(__MODULE__, [:named_table, :protected, :set, read_concurrency: true])
    {:ok, %{flights: %{}, subscribed: MapSet.new()}}
  end

  @impl true
  def handle_call({:claim, key, pid}, from, state) do
    state = subscribe(state, key)

    case Map.fetch(state.flights, key) do
      {:ok, flight} ->
        {:noreply, put_in(state.flights[key], %{flight | waiters: [from | flight.waiters]})}

      :error ->
        monitor = Process.monitor(pid)
        flight = %{loader: pid, monitor: monitor, waiters: [], stale: false}
        {:reply, :load, put_in(state.flights[key], flight)}
    end
  end

  def handle_call({:done, key, value, expires_at}, _from, state) do
    {flight, state} = pop_flight(state, key)
    if !flight.stale, do: :ets.insert(__MODULE__, {key, value, expires_at})
    Enum.each(flight.waiters, &GenServer.reply(&1, {:value, value}))
    {:reply, :ok, state}
  end

  def handle_call({:abort, key}, _from, state) do
    {:reply, :ok, release(state, key)}
  end

  @impl true
  def handle_info({event, organization_id, mission_id}, state) when event in @read_updates,
    do: {:noreply, invalidate(state, organization_id, mission_id)}

  def handle_info({:dashboard_runtime_invalidated, %Event{boundary: boundary} = event}, state)
      when boundary in @runtime_boundaries do
    {:noreply, invalidate(state, event.filters[:organization_id], event.filters[:mission_id])}
  end

  # A loader that died without answering leaves its waiters to load for themselves.
  def handle_info({:DOWN, monitor, :process, _pid, _reason}, state) do
    case Enum.find(state.flights, fn {_key, flight} -> flight.monitor == monitor end) do
      {key, _flight} -> {:noreply, release(state, key)}
      nil -> {:noreply, state}
    end
  end

  def handle_info(_other, state), do: {:noreply, state}

  defp pop_flight(state, key) do
    {flight, flights} = Map.pop!(state.flights, key)
    Process.demonitor(flight.monitor, [:flush])
    {flight, %{state | flights: flights}}
  end

  defp release(state, key) do
    case Map.has_key?(state.flights, key) do
      true ->
        {flight, state} = pop_flight(state, key)
        Enum.each(flight.waiters, &GenServer.reply(&1, :retry))
        state

      false ->
        state
    end
  end

  # `nil` for the organization or the mission means every one.
  defp invalidate(state, organization_id, mission_id) do
    :ets.match_delete(__MODULE__, {{organization_id || :_, mission_id || :_}, :_, :_})

    flights =
      Map.new(state.flights, fn {{org, mission} = key, flight} ->
        hit? = organization_id in [nil, org] and mission_id in [nil, mission]
        {key, if(hit?, do: %{flight | stale: true}, else: flight)}
      end)

    %{state | flights: flights}
  end

  defp subscribe(state, {organization_id, mission_id} = key) do
    if MapSet.member?(state.subscribed, key) do
      state
    else
      Enum.each(@read_updates, &ScopedReadUpdates.subscribe(&1, organization_id, mission_id))
      RuntimeInvalidation.subscribe(%{organization_id: organization_id, mission_id: mission_id})
      %{state | subscribed: MapSet.put(state.subscribed, key)}
    end
  end
end
