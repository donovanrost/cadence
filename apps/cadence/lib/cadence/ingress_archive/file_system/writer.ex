# credo:disable-for-this-file Credo.Check.Refactor.Nesting
defmodule Cadence.IngressArchive.FileSystem.Writer do
  @moduledoc false

  use GenServer

  require Logger

  alias Cadence.Ingress.RawEvidence
  alias Cadence.IngressArchive.FileSystem
  alias Cadence.Persistence.OrganizationScope
  alias Cadence.Platform.SegmentArchive.Segment

  @default_flush_interval_ms 250
  @default_flush_count 100

  def child_spec(opts) when is_list(opts) do
    %{
      id: Keyword.get(opts, :child_id, process_name(opts)),
      start: {__MODULE__, :start_link, [opts]}
    }
  end

  def start_link(opts) when is_list(opts) do
    GenServer.start_link(__MODULE__, opts, name: process_name(opts))
  end

  @spec enqueue(RawEvidence.t()) :: :ok | {:error, term()}
  def enqueue(%RawEvidence{} = raw_evidence), do: enqueue(__MODULE__, raw_evidence)

  @spec enqueue(GenServer.server(), RawEvidence.t()) :: :ok | {:error, term()}
  def enqueue(server, %RawEvidence{} = raw_evidence) do
    GenServer.call(server, {:enqueue, raw_evidence})
  end

  @spec enqueue_many([RawEvidence.t()]) :: :ok | {:error, term()}
  def enqueue_many(raw_evidences) when is_list(raw_evidences),
    do: enqueue_many(__MODULE__, raw_evidences)

  @spec enqueue_many(GenServer.server(), [RawEvidence.t()]) :: :ok | {:error, term()}
  def enqueue_many(server, raw_evidences) when is_list(raw_evidences) do
    GenServer.call(server, {:enqueue_many, raw_evidences})
  end

  @spec flush(binary() | nil) :: :ok | {:error, term()}
  def flush(mission_id \\ nil), do: flush(__MODULE__, mission_id)

  @spec flush(GenServer.server(), binary() | nil) :: :ok | {:error, term()}
  def flush(server, mission_id) do
    GenServer.call(server, {:flush, mission_id}, :infinity)
  end

  @spec stats(binary()) :: map()
  def stats(mission_id) when is_binary(mission_id), do: stats(__MODULE__, mission_id)

  @spec stats(GenServer.server(), binary()) :: map()
  def stats(server, mission_id) when is_binary(mission_id) do
    GenServer.call(server, {:stats, mission_id})
  end

  @spec reset_stats(binary()) :: :ok
  def reset_stats(mission_id) when is_binary(mission_id),
    do: reset_stats(__MODULE__, mission_id)

  @spec reset_stats(GenServer.server(), binary()) :: :ok
  def reset_stats(server, mission_id) when is_binary(mission_id) do
    GenServer.call(server, {:reset_stats, mission_id})
  end

  @spec reset() :: :ok
  def reset, do: reset(__MODULE__)

  @spec reset(GenServer.server()) :: :ok
  def reset(server) do
    GenServer.call(server, :reset, :infinity)
  end

  @spec process_name(keyword()) :: GenServer.server()
  def process_name(opts) when is_list(opts) do
    Keyword.get(opts, :name, __MODULE__)
  end

  @impl true
  def init(opts) do
    base_path = Keyword.fetch!(opts, :base_path)
    flush_interval_ms = Keyword.get(opts, :flush_interval_ms, @default_flush_interval_ms)
    flush_count = Keyword.get(opts, :flush_count, @default_flush_count)

    {:ok,
     %{
       base_path: base_path,
       backend_opts: opts,
       flush_interval_ms: flush_interval_ms,
       flush_count: flush_count,
       buffers: %{},
       buffer_sizes: %{},
       timer_refs: %{},
       buffer_started_at_ms: %{},
       attempts: %{},
       metrics: %{}
     }}
  end

  @impl true
  def handle_call({:enqueue, %RawEvidence{} = raw_evidence}, _from, state) do
    state = normalize_state(state)
    {:reply, :ok, enqueue_raw_evidences(state, [raw_evidence])}
  end

  def handle_call({:enqueue_many, raw_evidences}, _from, state) when is_list(raw_evidences) do
    state = normalize_state(state)

    case Enum.all?(raw_evidences, &match?(%RawEvidence{}, &1)) do
      true ->
        {:reply, :ok, enqueue_raw_evidences(state, raw_evidences)}

      false ->
        {:reply, {:error, :invalid_raw_evidence_batch}, state}
    end
  end

  def handle_call({:flush, nil}, _from, state) do
    state = normalize_state(state)

    case flush_all_missions(state) do
      {:ok, next_state} ->
        {:reply, :ok, next_state}

      {:error, mission_id, reason, next_state} ->
        {:reply, {:error, reason},
         reschedule_flush(next_state, mission_id, next_state.flush_interval_ms)}
    end
  end

  def handle_call({:flush, mission_id}, _from, state) when is_binary(mission_id) do
    state = normalize_state(state)

    case flush_mission(state, mission_id) do
      {:ok, next_state} ->
        {:reply, :ok, next_state}

      {:error, reason, next_state} ->
        {:reply, {:error, reason},
         reschedule_flush(next_state, mission_id, next_state.flush_interval_ms)}
    end
  end

  def handle_call({:stats, mission_id}, _from, state) when is_binary(mission_id) do
    state = normalize_state(state)
    {:reply, build_stats(state, mission_id), state}
  end

  def handle_call({:reset_stats, mission_id}, _from, state) when is_binary(mission_id) do
    state = normalize_state(state)
    {:reply, :ok, put_in(state.metrics[mission_id], zero_metrics())}
  end

  def handle_call(:reset, _from, state) do
    state = normalize_state(state)
    _ = File.rm_rf(state.base_path)

    Enum.each(state.timer_refs, fn {_mission_id, {timer_ref, _flush_ref}} ->
      _ = Process.cancel_timer(timer_ref)
    end)

    {:reply, :ok,
     %{
       state
       | buffers: %{},
         buffer_sizes: %{},
         timer_refs: %{},
         buffer_started_at_ms: %{},
         attempts: %{},
         metrics: %{}
     }}
  end

  defp flush_all_missions(state) do
    Enum.reduce_while(Map.keys(state.buffers), {:ok, state}, fn mission_id, {:ok, acc_state} ->
      flush_mission_entry(acc_state, mission_id)
    end)
  end

  defp flush_mission_entry(acc_state, mission_id) do
    case flush_mission(acc_state, mission_id) do
      {:ok, next_state} -> {:cont, {:ok, next_state}}
      {:error, reason, next_state} -> {:halt, {:error, mission_id, reason, next_state}}
    end
  end

  @impl true
  def handle_info({:flush_mission, mission_id, timer_ref}, state) do
    state = normalize_state(state)

    state =
      case Map.get(state.timer_refs, mission_id) do
        {_process_timer_ref, ^timer_ref} ->
          update_in(state.timer_refs, &Map.delete(&1, mission_id))

        _other ->
          state
      end

    case flush_mission(state, mission_id) do
      {:ok, next_state} ->
        {:noreply, next_state}

      {:error, reason, next_state} ->
        Logger.error("ingress archive flush failed for #{mission_id}: #{inspect(reason)}")

        {:noreply, reschedule_flush(next_state, mission_id, next_state.flush_interval_ms)}
    end
  end

  defp maybe_schedule_flush(state, mission_id) do
    if Map.has_key?(state.timer_refs, mission_id) do
      state
    else
      schedule_flush(state, mission_id, state.flush_interval_ms)
    end
  end

  defp reschedule_flush(state, mission_id, delay_ms)
       when is_integer(delay_ms) and delay_ms >= 0 do
    state
    |> cancel_flush_timer(mission_id)
    |> schedule_flush(mission_id, delay_ms)
  end

  defp schedule_flush(state, mission_id, delay_ms) when is_integer(delay_ms) and delay_ms >= 0 do
    flush_ref = make_ref()
    timer_ref = Process.send_after(self(), {:flush_mission, mission_id, flush_ref}, delay_ms)
    put_in(state.timer_refs[mission_id], {timer_ref, flush_ref})
  end

  defp flush_mission(state, mission_id) do
    case Map.get(state.buffers, mission_id) do
      nil ->
        {:ok, cancel_flush_timer(state, mission_id)}

      queue ->
        state = cancel_flush_timer(state, mission_id)
        raw_evidences = :queue.to_list(queue)
        {segment_id, state} = segment_for_attempt(state, mission_id, raw_evidences)
        organization_id = OrganizationScope.organization_id_for_mission(mission_id)
        flush_started_us = System.monotonic_time(:microsecond)
        backend_opts = state.backend_opts

        with {:ok, object_key, segment_size_bytes} <-
               FileSystem.store_segment_object(segment_id, raw_evidences,
                 base_path: state.base_path
               ),
             :ok <-
               FileSystem.persist_segment(
                 segment_id,
                 raw_evidences,
                 Keyword.merge(backend_opts,
                   object_key: object_key,
                   organization_id: organization_id
                 )
               ) do
          flush_duration_us = System.monotonic_time(:microsecond) - flush_started_us

          completed_at = DateTime.utc_now()

          next_state =
            state
            |> update_in([:buffers], &Map.delete(&1, mission_id))
            |> update_in([:buffer_sizes], &Map.delete(&1, mission_id))
            |> update_in([:buffer_started_at_ms], &Map.delete(&1, mission_id))
            |> Map.update(:attempts, %{}, &Map.delete(&1, mission_id))
            |> update_in([:metrics, mission_id], fn metrics ->
              metrics
              |> ensure_metrics()
              |> Map.update!(:flush_count, &(&1 + 1))
              |> Map.update!(:flushed_count, &(&1 + length(raw_evidences)))
              |> Map.update!(:segment_count, &(&1 + 1))
              |> Map.update!(:flushed_bytes_total, &(&1 + segment_size_bytes))
              |> Map.update!(:flush_total_us, &(&1 + flush_duration_us))
              |> Map.put(:last_completed_at, completed_at)
              |> Map.put(:last_flush_error, nil)
            end)

          {:ok, next_state}
        else
          {:error, reason} ->
            next_state =
              update_in(state.metrics[mission_id], fn metrics ->
                metrics
                |> ensure_metrics()
                |> Map.update!(:flush_failure_count, &(&1 + 1))
                |> Map.put(:last_flush_error, inspect(reason))
              end)

            {:error, reason, next_state}
        end
    end
  end

  # A failed flush retries under the segment id it used, so the object it stored is rewritten (an
  # identical `write_new` is a no-op), not orphaned beside a second one. More evidence may have
  # been buffered since; that batch is another payload, so its id is fresh and the failed
  # attempt's object (never indexed) is removed.
  defp segment_for_attempt(state, mission_id, raw_evidences) do
    count = length(raw_evidences)
    attempts = Map.get(state, :attempts, %{})

    {segment_id, attempts} =
      case Map.get(attempts, mission_id) do
        {segment_id, ^count} ->
          {segment_id, attempts}

        previous ->
          with {stale_id, _count} <- previous, do: remove_attempt(state, raw_evidences, stale_id)
          segment_id = FileSystem.new_segment_id()
          {segment_id, Map.put(attempts, mission_id, {segment_id, count})}
      end

    {segment_id, Map.put(state, :attempts, attempts)}
  end

  defp remove_attempt(state, [first | _rest], segment_id) do
    key = Segment.object_key(first.mission_id, first.receipt_time, segment_id)
    _ = Segment.remove(state.base_path, key)
    :ok
  end

  defp cancel_flush_timer(state, mission_id) do
    case Map.pop(state.timer_refs, mission_id) do
      {nil, _timer_refs} ->
        state

      {{timer_ref, _flush_ref}, timer_refs} ->
        _ = Process.cancel_timer(timer_ref)
        %{state | timer_refs: timer_refs}
    end
  end

  defp maybe_mark_buffer_started(state, mission_id, buffered_size, enqueue_ms)
       when is_integer(buffered_size) do
    if buffered_size == 0 do
      put_in(state.buffer_started_at_ms[mission_id], enqueue_ms)
    else
      state
    end
  end

  defp build_stats(state, mission_id) do
    metrics = ensure_metrics(Map.get(state.metrics, mission_id))
    queue_depth = Map.get(state.buffer_sizes, mission_id, 0)

    oldest_buffered_age_ms =
      case Map.get(state.buffer_started_at_ms, mission_id) do
        nil -> 0
        started_at_ms -> max(System.monotonic_time(:millisecond) - started_at_ms, 0)
      end

    %{
      queue_depth: queue_depth,
      processing?: Map.has_key?(state.timer_refs, mission_id),
      backpressured?: false,
      oldest_buffered_age_ms: oldest_buffered_age_ms,
      flush_count: metrics.flush_count,
      flush_failure_count: metrics.flush_failure_count,
      last_error: metrics.last_flush_error,
      last_flush_error: metrics.last_flush_error,
      last_completed_at: metrics.last_completed_at,
      flushed_count: metrics.flushed_count,
      segment_count: metrics.segment_count,
      flush_total_us: metrics.flush_total_us,
      avg_flush_us: average(metrics.flush_total_us, metrics.flush_count),
      flushed_bytes_total: metrics.flushed_bytes_total,
      avg_segment_bytes: average(metrics.flushed_bytes_total, metrics.segment_count)
    }
  end

  defp ensure_metrics(nil), do: zero_metrics()
  defp ensure_metrics(metrics), do: Map.merge(zero_metrics(), metrics)

  defp normalize_state(state) do
    buffers =
      state
      |> Map.get(:buffers, %{})
      |> Enum.into(%{}, fn {mission_id, buffer} -> {mission_id, normalize_buffer(buffer)} end)

    buffer_sizes =
      case Map.get(state, :buffer_sizes) do
        nil ->
          build_buffer_sizes(buffers)

        buffer_sizes ->
          Enum.reduce(buffers, buffer_sizes, fn {mission_id, buffer}, acc ->
            Map.put_new(acc, mission_id, buffer_length(buffer))
          end)
      end

    state
    |> Map.put(:buffers, buffers)
    |> Map.put(:buffer_sizes, buffer_sizes)
    |> Map.put_new(:backend_opts, base_path: state.base_path)
  end

  defp normalize_buffer(buffer) when is_list(buffer), do: :queue.from_list(buffer)

  defp normalize_buffer({front, rear} = queue) when is_list(front) and is_list(rear), do: queue

  defp build_buffer_sizes(buffers) do
    Enum.into(buffers, %{}, fn {mission_id, buffer} -> {mission_id, buffer_length(buffer)} end)
  end

  defp buffer_length(buffer) when is_list(buffer), do: length(buffer)

  defp buffer_length({front, rear}) when is_list(front) and is_list(rear),
    do: :queue.len({front, rear})

  defp enqueue_raw_evidences(state, []), do: state

  defp enqueue_raw_evidences(state, raw_evidences) do
    enqueue_ms = System.monotonic_time(:millisecond)

    raw_evidences
    |> Enum.group_by(& &1.mission_id)
    |> Enum.reduce(state, fn {mission_id, mission_raw_evidences}, acc ->
      buffered_queue = Map.get(acc.buffers, mission_id, :queue.new())
      buffered_size = Map.get(acc.buffer_sizes, mission_id, 0)
      next_queue = queue_join(buffered_queue, mission_raw_evidences)
      next_size = buffered_size + length(mission_raw_evidences)

      next_state =
        acc
        |> put_in([:buffers, mission_id], next_queue)
        |> put_in([:buffer_sizes, mission_id], next_size)
        |> maybe_mark_buffer_started(mission_id, buffered_size, enqueue_ms)
        |> maybe_schedule_flush(mission_id)

      if next_size >= next_state.flush_count do
        reschedule_flush(next_state, mission_id, 0)
      else
        next_state
      end
    end)
  end

  defp queue_join(queue, []), do: queue

  defp queue_join(queue, raw_evidences) do
    :queue.join(queue, :queue.from_list(raw_evidences))
  end

  defp zero_metrics do
    %{
      flush_count: 0,
      flush_failure_count: 0,
      last_flush_error: nil,
      last_completed_at: nil,
      flushed_count: 0,
      segment_count: 0,
      flush_total_us: 0,
      flushed_bytes_total: 0
    }
  end

  defp average(_total, 0), do: 0.0
  defp average(total, count), do: total / count
end
