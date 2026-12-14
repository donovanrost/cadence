defmodule Cadence.Platform.SegmentArchive.SupportTest do
  use ExUnit.Case, async: true

  alias Cadence.Platform.SegmentArchive

  alias Cadence.Platform.SegmentArchive.Contracts.{
    Identity,
    Metadata,
    Metrics,
    Timestamp
  }

  test "identity scopes a backend by instance" do
    assert Identity.scoped_backend("filesystem", nil) == "filesystem"

    assert Identity.scoped_backend("filesystem", "a/b") ==
             "filesystem:" <> Base.url_encode64("a/b", padding: false)
  end

  test "timestamps round-trip, reject junk, and normalise to UTC microseconds" do
    now = ~U[2026-11-25 12:00:00Z]
    assert now |> Timestamp.encode() |> Timestamp.decode!() == now
    assert Timestamp.encode(nil) == nil and Timestamp.decode!(nil) == nil
    assert_raise RuntimeError, fn -> Timestamp.decode!("nope") end
    assert %{microsecond: {0, 6}} = Timestamp.microsecond(now)
    assert Timestamp.microsecond(nil) == nil
  end

  test "metadata matching accepts string or original keys and nil metadata" do
    assert Metadata.match?(%{"a" => 1}, nil)
    assert Metadata.match?(%{"a" => 1}, %{a: 1})
    assert Metadata.match?(%{a: 1}, %{a: 1})
    refute Metadata.match?(%{"a" => 2}, %{a: 1})
    refute Metadata.match?(nil, %{a: 1})
  end

  test "metrics count flushes and failures and build stats" do
    gauges = %{
      queue_depth: 2,
      processing?: true,
      backpressured?: false,
      oldest_buffered_age_ms: 5
    }

    assert %{avg_flush_us: +0.0} = Metrics.stats(Metrics.new(), gauges)
    refute Map.has_key?(Metrics.stats(Metrics.new(), gauges), :batches_flushed)

    metrics =
      Metrics.new()
      |> Metrics.flushed(4, 2, 100, 10, ~U[2026-11-25 12:00:00Z])
      |> Metrics.failed(:boom)

    stats = Metrics.stats(metrics, gauges, batches?: true)

    assert %{
             flush_count: 1,
             flush_failure_count: 1,
             last_flush_error: ":boom",
             last_error: ":boom"
           } =
             stats

    assert %{flushed_count: 4, batches_flushed: 2, avg_batches_per_flush: 2.0} = stats
    assert %{avg_flush_us: 10.0, avg_segment_bytes: 100.0, queue_depth: 2} = stats

    assert Metrics.merge([stats]) == stats
    merged = Metrics.merge([stats, stats])
    assert %{flush_count: 2, queue_depth: 4, avg_flush_us: 10.0, processing?: true} = merged
  end

  test "a flush timer tells its own ref from a stale one" do
    timer = SegmentArchive.schedule_flush(0, &{:flush, &1})
    assert_receive {:flush, ref}, 500
    assert SegmentArchive.current_flush?(timer, ref)
    refute SegmentArchive.current_flush?(timer, make_ref())
    refute SegmentArchive.current_flush?(nil, ref)

    pending = SegmentArchive.schedule_flush(50, &{:flush, &1})
    assert SegmentArchive.cancel_flush(pending) == nil
    refute_receive {:flush, _}, 100
    assert SegmentArchive.cancel_flush(nil) == nil
  end
end
