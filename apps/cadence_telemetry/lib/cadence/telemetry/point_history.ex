defmodule Cadence.Telemetry.PointHistory do
  @moduledoc """
  History of one telemetry point over a window, as fixed-width min/max/last/mean buckets.

  A numeric window is answered by the store's own aggregate (QuestDB: `SAMPLE BY` on the generation
  clock, `timestamp_floor` on the receipt clock), so the cost does not grow with the samples in the
  window and nothing is cut. The answer says how it was made, `resolution`:

    * `:raw`: the window holds at most `HistoryStore.max_samples/0` samples, so every sample is in
      a bucket and the buckets are only the chart's width;
    * `:bucketed`: the window holds more than that. The buckets are aggregates of samples the read
      never returned; the console says "Bucketed: 1 point per 30 s".

  A store that cannot aggregate (the in-memory one) is read raw, newest first with the store's cap,
  and `truncated` says the window held more (the oldest are dropped, because a chart must show the
  current value at its right edge). Boolean and text points are value changes, not buckets
  (`PointHistory.States`) and have the same cap and the same `truncated`.
  Only numeric values are bucketed. Callers authorize first.
  """

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Telemetry.PointHistory.States
  alias Cadence.Telemetry.TelemetryViews, as: TelemetryReads

  alias Cadence.Telemetry.Storage.HistoryStore

  @type bucket :: %{
          t: DateTime.t(),
          t_end: DateTime.t(),
          min: number(),
          max: number(),
          last: number(),
          mean: number(),
          count: pos_integer()
        }

  @max_spacecraft 50

  @spec load(binary(), binary(), binary(), map()) :: {:ok, map()} | {:error, term()}
  def load(
        organization_id,
        mission_id,
        point_id,
        %{from: from, to: to, max_points: max_points} = q
      ) do
    width_ms = bucket_width_ms(from, to, max_points)

    if q[:kind] in [:boolean, :text] do
      States.load(organization_id, mission_id, point_id, q)
    else
      case aggregate(organization_id, mission_id, point_id, window_opts(q, width_ms), q) do
        {:ok, buckets} ->
          {:ok, result(width_ms, Enum.flat_map(buckets, &native_bucket/1), false)}

        {:error, {:unsupported_history_capability, _backend, _capability}} ->
          fallback(organization_id, mission_id, point_id, q, width_ms)

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  @doc """
  The same window for several spacecraft (at most #{@max_spacecraft}) in one store statement:
  `{:ok, %{bucket_width_ms, series: [%{spacecraft_id, buckets, resolution}]}}`, one series per
  requested spacecraft in request order (empty when it has no samples). What a panel of sisters
  reads instead of a request per row (QA-2411). A store that cannot aggregate is read per spacecraft.
  """
  @spec load_many(binary(), binary(), binary(), [binary()], map()) ::
          {:ok, map()} | {:error, term()}
  def load_many(
        organization_id,
        mission_id,
        point_id,
        spacecraft_ids,
        %{max_points: max_points} = q
      )
      when is_list(spacecraft_ids) and length(spacecraft_ids) <= @max_spacecraft do
    width_ms = bucket_width_ms(q.from, q.to, max_points)
    ids = Enum.uniq(spacecraft_ids)
    opts = window_opts(q, width_ms) |> Keyword.merge(spacecraft_id: nil, spacecraft_ids: ids)

    case aggregate(organization_id, mission_id, point_id, opts, q) do
      {:ok, buckets} ->
        by_craft = Enum.group_by(buckets, & &1.spacecraft_id)

        {:ok,
         %{
           bucket_width_ms: width_ms,
           series:
             Enum.map(ids, fn id ->
               native = Enum.flat_map(Map.get(by_craft, id, []), &native_bucket/1)
               %{spacecraft_id: id, buckets: native, resolution: resolution(native)}
             end)
         }}

      {:error, {:unsupported_history_capability, _backend, _capability}} ->
        each_spacecraft(organization_id, mission_id, point_id, ids, q, width_ms)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp each_spacecraft(organization_id, mission_id, point_id, ids, q, width_ms) do
    Enum.reduce_while(ids, {:ok, []}, fn id, {:ok, series} ->
      case load(organization_id, mission_id, point_id, Map.put(q, :spacecraft_id, id)) do
        {:ok, history} ->
          {:cont,
           {:ok,
            [
              %{spacecraft_id: id, buckets: history.buckets, resolution: history.resolution}
              | series
            ]}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, series} -> {:ok, %{bucket_width_ms: width_ms, series: Enum.reverse(series)}}
      error -> error
    end
  end

  # The store options of the window on the chosen clock. The receipt axis (#695) filters and buckets
  # by the receipt column; the default is the generation clock, the store's designated timestamp.
  defp window_opts(%{time_axis: :receipt_time, from: from, to: to} = q, width_ms) do
    [
      spacecraft_id: q[:spacecraft_id],
      from_receipt_time: from,
      to_receipt_time: to,
      time_axis: :receipt_time,
      bucket_width_ms: width_ms
    ]
  end

  defp window_opts(%{from: from, to: to} = q, width_ms) do
    [
      spacecraft_id: q[:spacecraft_id],
      from_observed_at: from,
      to_observed_at: to,
      bucket_width_ms: width_ms
    ]
  end

  defp aggregate(organization_id, mission_id, point_id, opts, q) do
    case TelemetryReads.decimated_sample_history_result(
           organization_id,
           mission_id,
           point_id,
           store_opts(opts, q)
         ) do
      {:ok, %{buckets: buckets}} -> {:ok, buckets}
      {:error, reason} -> {:error, reason}
    end
  end

  # A caller (a test, a replay) may name the history store the read goes to.
  defp store_opts(opts, %{history_store_policy: policy}) when not is_nil(policy),
    do: Keyword.put(opts, :history_store_policy, policy)

  defp store_opts(opts, _q), do: opts

  # A store that cannot aggregate: the newest samples up to the store's cap, bucketed here.
  # `truncated` is true when the window held more (the read asks for one more than the cap).
  defp fallback(organization_id, mission_id, point_id, %{from: from} = q, width_ms) do
    cap = q[:raw_sample_limit] || HistoryStore.max_samples()
    axis = q[:time_axis] || :generation_time

    opts =
      case axis do
        :receipt_time -> [from_receipt_time: from, to_receipt_time: q.to]
        _generation -> [time_axis: :generation_time, from_observed_at: from, to_observed_at: q.to]
      end

    samples =
      TelemetryReads.sample_history(
        organization_id,
        mission_id,
        point_id,
        store_opts(
          [spacecraft_id: q[:spacecraft_id], limit: cap + 1, order: :desc] ++ opts,
          q
        )
      )

    buckets = samples |> Enum.take(cap) |> Enum.reverse() |> bucket_samples(from, width_ms, axis)
    {:ok, result(width_ms, buckets, length(samples) > cap)}
  end

  @doc """
  The most samples a window may hold to be answered raw: a window with more is bucketed by the store
  (or, on a store that cannot aggregate, marked truncated). One number for every reader of a window.
  """
  @spec sample_cap() :: pos_integer()
  def sample_cap, do: HistoryStore.max_samples()

  @doc "Bucket width (ms) that yields at most `max_points` buckets over the window."
  @spec bucket_width_ms(DateTime.t(), DateTime.t(), pos_integer()) :: pos_integer()
  def bucket_width_ms(from, to, max_points) do
    span_ms = max(DateTime.diff(to, from, :millisecond), 1)
    max(div(span_ms + max_points - 1, max_points), 1)
  end

  @doc """
  Buckets samples by generation time (receipt time when absent), numeric values
  only. Buckets sit on the same grid as QuestDB's `ALIGN TO CALENDAR`: multiples
  of the width from UTC midnight of the window's first day.
  """
  @spec bucket_samples(
          [Sample.t()],
          DateTime.t(),
          pos_integer(),
          :generation_time | :receipt_time
        ) ::
          [bucket()]
  def bucket_samples(samples, from, width_ms, axis \\ :generation_time) do
    origin =
      from
      |> DateTime.to_date()
      |> DateTime.new!(~T[00:00:00], "Etc/UTC")
      |> DateTime.to_unix(:millisecond)

    samples
    |> Enum.flat_map(fn %Sample{} = sample ->
      at =
        if axis == :receipt_time,
          do: sample.receipt_time,
          else: sample.generation_time || sample.receipt_time

      value = numeric(sample.engineering_value)

      if at && value do
        ms = DateTime.to_unix(at, :millisecond)
        [{div(ms - origin, width_ms), ms, value}]
      else
        []
      end
    end)
    |> Enum.group_by(&elem(&1, 0))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {index, rows} ->
      values = Enum.map(rows, &elem(&1, 2))
      {_index, _ms, last} = Enum.max_by(rows, &elem(&1, 1))
      start = DateTime.from_unix!(origin + index * width_ms, :millisecond)

      %{
        t: start,
        t_end: DateTime.add(start, width_ms, :millisecond),
        min: Enum.min(values),
        max: Enum.max(values),
        last: last,
        mean: Enum.sum(values) / length(values),
        count: length(values)
      }
    end)
  end

  defp native_bucket(%{bucket_start: %DateTime{} = start, sample_count: count} = bucket)
       when is_integer(count) and count > 0 do
    [
      %{
        t: start,
        t_end: bucket.bucket_end,
        min: bucket.min,
        max: bucket.max,
        last: Map.get(bucket, :last) || bucket.mean,
        mean: bucket.mean,
        count: count
      }
    ]
  end

  defp native_bucket(_empty), do: []

  # `:bucketed` when the buckets stand for more samples than one raw read can return.
  defp resolution(buckets) do
    if Enum.sum(Enum.map(buckets, & &1.count)) > HistoryStore.max_samples(),
      do: :bucketed,
      else: :raw
  end

  defp result(width_ms, buckets, truncated?) do
    %{
      bucket_width_ms: width_ms,
      buckets: buckets,
      truncated: truncated?,
      resolution: resolution(buckets)
    }
  end

  defp numeric(value) when is_number(value), do: value
  defp numeric(%Decimal{} = value), do: Decimal.to_float(value)
  defp numeric(true), do: 1
  defp numeric(false), do: 0
  defp numeric(_other), do: nil
end
