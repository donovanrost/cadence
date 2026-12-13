defmodule Cadence.Platform.SegmentArchive.Contracts.Metrics do
  @moduledoc """
  The flush counters a segment writer keeps, and the stats map built from them. A writer reports
  its own gauges (queue depth, timer, backpressure); the formulas live here.
  """

  @type t :: %{
          flush_count: non_neg_integer(),
          flush_failure_count: non_neg_integer(),
          last_flush_error: binary() | nil,
          last_completed_at: DateTime.t() | nil,
          flushed_count: non_neg_integer(),
          batches_flushed: non_neg_integer(),
          segment_count: non_neg_integer(),
          flush_total_us: non_neg_integer(),
          flushed_bytes_total: non_neg_integer()
        }

  @type gauges :: %{
          queue_depth: non_neg_integer(),
          processing?: boolean(),
          backpressured?: boolean(),
          oldest_buffered_age_ms: non_neg_integer()
        }

  @spec new() :: t()
  def new do
    %{
      flush_count: 0,
      flush_failure_count: 0,
      last_flush_error: nil,
      last_completed_at: nil,
      flushed_count: 0,
      batches_flushed: 0,
      segment_count: 0,
      flush_total_us: 0,
      flushed_bytes_total: 0
    }
  end

  @doc "Fills in counters a metrics map from an older shape lacks."
  @spec ensure(t() | nil) :: t()
  def ensure(nil), do: new()
  def ensure(metrics), do: Map.merge(new(), metrics)

  @spec flushed(
          t(),
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer(),
          DateTime.t()
        ) ::
          t()
  def flushed(metrics, count, batches, size_bytes, duration_us, %DateTime{} = completed_at) do
    metrics
    |> ensure()
    |> Map.update!(:flush_count, &(&1 + 1))
    |> Map.update!(:flushed_count, &(&1 + count))
    |> Map.update!(:batches_flushed, &(&1 + batches))
    |> Map.update!(:segment_count, &(&1 + 1))
    |> Map.update!(:flushed_bytes_total, &(&1 + size_bytes))
    |> Map.update!(:flush_total_us, &(&1 + duration_us))
    |> Map.put(:last_completed_at, completed_at)
    |> Map.put(:last_flush_error, nil)
  end

  @spec failed(t(), term()) :: t()
  def failed(metrics, reason) do
    metrics
    |> ensure()
    |> Map.update!(:flush_failure_count, &(&1 + 1))
    |> Map.put(:last_flush_error, inspect(reason))
  end

  @doc "The stats map. `batches?: true` adds the group-commit keys."
  @spec stats(t(), gauges(), keyword()) :: map()
  def stats(metrics, gauges, opts \\ []) do
    metrics = ensure(metrics)

    base = %{
      queue_depth: gauges.queue_depth,
      processing?: gauges.processing?,
      backpressured?: gauges.backpressured?,
      oldest_buffered_age_ms: gauges.oldest_buffered_age_ms,
      flush_count: metrics.flush_count,
      flush_failure_count: metrics.flush_failure_count,
      last_error: metrics.last_flush_error,
      last_flush_error: metrics.last_flush_error,
      last_completed_at: metrics.last_completed_at,
      flushed_count: metrics.flushed_count,
      segment_count: metrics.segment_count,
      flush_total_us: metrics.flush_total_us,
      avg_flush_us: ratio(metrics.flush_total_us, metrics.flush_count),
      flushed_bytes_total: metrics.flushed_bytes_total,
      avg_segment_bytes: ratio(metrics.flushed_bytes_total, metrics.segment_count)
    }

    if Keyword.get(opts, :batches?, false) do
      Map.merge(base, %{
        batches_flushed: metrics.batches_flushed,
        avg_batches_per_flush: ratio(metrics.batches_flushed, metrics.flush_count)
      })
    else
      base
    end
  end

  @doc "One stats map from several partitions' (record's `merge_stats`)."
  @spec merge([map(), ...]) :: map()
  def merge([one]), do: one

  def merge(many) do
    sum = fn field -> many |> Enum.map(& &1[field]) |> Enum.sum() end
    flushes = sum.(:flush_count)
    segments = sum.(:segment_count)

    many
    |> hd()
    |> Map.merge(%{
      queue_depth: sum.(:queue_depth),
      processing?: Enum.any?(many, & &1.processing?),
      backpressured?: Enum.any?(many, & &1.backpressured?),
      oldest_buffered_age_ms: many |> Enum.map(& &1.oldest_buffered_age_ms) |> Enum.max(),
      flush_count: flushes,
      flush_failure_count: sum.(:flush_failure_count),
      flushed_count: sum.(:flushed_count),
      batches_flushed: sum.(:batches_flushed),
      avg_batches_per_flush: ratio(sum.(:batches_flushed), flushes),
      segment_count: segments,
      flush_total_us: sum.(:flush_total_us),
      avg_flush_us: ratio(sum.(:flush_total_us), flushes),
      flushed_bytes_total: sum.(:flushed_bytes_total),
      avg_segment_bytes: ratio(sum.(:flushed_bytes_total), segments)
    })
  end

  defp ratio(_total, 0), do: 0.0
  defp ratio(total, count), do: total / count
end
