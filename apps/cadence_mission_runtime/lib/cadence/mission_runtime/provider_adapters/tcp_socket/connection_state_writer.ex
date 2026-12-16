defmodule Cadence.MissionRuntime.ProviderAdapters.TCPSocket.ConnectionStateWriter do
  @moduledoc false

  use GenServer

  alias Cadence.MissionRuntime.Engine.Contracts.ObservableOperationalEvents
  alias Cadence.MissionRuntime.ProviderAdapters.TCPSocket.ConnectionStateQueue, as: Queue
  alias Cadence.Platform.OperationalEvents

  @retry_ms 500
  @flush_timeout_ms 5_000

  def start_link(opts) do
    name = Keyword.fetch!(opts, :name)
    GenServer.start_link(__MODULE__, name, name: name)
  end

  @spec drop_event() :: [atom()]
  defdelegate drop_event(), to: Queue

  @spec submit(map(), atom()) :: :ok | :dropped
  def submit(attrs, writer \\ __MODULE__), do: Queue.submit(attrs, writer)

  @doc "Flush the transport's terminal slot after its receiver has stopped."
  def flush(scope, writer \\ __MODULE__) do
    GenServer.call(writer, {:flush, Queue.resource(scope)}, @flush_timeout_ms)
  catch
    :exit, _reason -> :deferred
  end

  @impl true
  def init(table) do
    {owner, pending, resume_key} = Queue.connect(table)
    state = %{table: table, owner: owner, pending: pending, cursor: Queue.initial_cursor()}
    {:ok, state, {:continue, resume_key}}
  end

  @impl true
  def handle_continue(resume_key, state) do
    result = if resume_key, do: write(state, resume_key), else: :ok
    schedule_drain(result)
    {:noreply, state}
  end

  @impl true
  def handle_info(:drain, state) do
    first = Queue.initial_cursor()

    case Queue.pending_key(state.table, state.cursor) || Queue.pending_key(state.table, first) do
      nil ->
        Queue.drained(state.table, state.pending)
        {:noreply, %{state | cursor: first}}

      key ->
        state |> write(key) |> schedule_drain()
        {:noreply, %{state | cursor: key}}
    end
  end

  @impl true
  def handle_call({:flush, resource}, _from, state) do
    [terminal, ordinary] = Queue.keys(resource)
    result = with :ok <- write(state, terminal), do: write(state, ordinary)
    {:reply, result, state}
  end

  defp schedule_drain(:ok), do: send(self(), :drain)
  defp schedule_drain(:deferred), do: Process.send_after(self(), :drain, @retry_ms)

  defp write(state, key) do
    case Queue.checkout(state.owner, key) do
      nil ->
        :ok

      %{attrs: attrs, omissions: {coalesced, full, failed}} ->
        result = persist(with_omissions(attrs, coalesced, full, failed))
        Queue.complete(state.owner, result)
    end
  end

  defp with_omissions(attrs, 0, 0, 0), do: attrs

  defp with_omissions(attrs, coalesced, full, failed) do
    omitted =
      %{"coalesced" => coalesced, "queue_full" => full, "write_failed" => failed}
      |> Map.reject(fn {_reason, count} -> count == 0 end)

    Map.update(attrs, :metadata, %{"omitted" => omitted}, &Map.put(&1, "omitted", omitted))
  end

  defp persist(attrs) do
    case attrs
         |> ObservableOperationalEvents.from_operational_observable_state_snapshot()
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
end
