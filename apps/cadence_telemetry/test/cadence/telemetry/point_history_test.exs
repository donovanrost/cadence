defmodule Cadence.Telemetry.PointHistoryTest do
  use ExUnit.Case, async: true

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Telemetry.PointHistory
  alias Cadence.Telemetry.Storage.HistoryStore
  alias Cadence.TestSupport.TelemetryStub

  @from ~U[2026-11-08 02:00:00.000Z]

  defp sample(seconds, value, opts \\ []) do
    at = DateTime.add(@from, seconds)

    %Sample{
      engineering_value: value,
      generation_time: if(Keyword.get(opts, :generation?, true), do: at),
      receipt_time: at
    }
  end

  test "bucket width yields at most max_points buckets" do
    to = DateTime.add(@from, 3_600)
    assert PointHistory.bucket_width_ms(@from, to, 500) == 7_200
    assert PointHistory.bucket_width_ms(@from, DateTime.add(@from, 1, :millisecond), 500) == 1
  end

  test "buckets numeric samples into min/max/mean, skipping non-numeric values" do
    buckets =
      PointHistory.bucket_samples(
        [
          sample(0, 1.0),
          sample(5, 3.0),
          sample(9, "OFF"),
          sample(12, 10, generation?: false),
          sample(25, true)
        ],
        DateTime.add(@from, 3),
        10_000
      )

    assert [
             %{t: t0, min: 1.0, max: 3.0, mean: 2.0, count: 2},
             %{min: 10, max: 10, count: 1},
             %{min: 1, max: 1, count: 1}
           ] = buckets

    assert t0 == @from
    assert hd(buckets).t_end == DateTime.add(@from, 10)
  end

  describe "load/4 over the store's cap (QA-2310)" do
    @to DateTime.add(@from, 3_600)

    defp window(extra),
      do: Map.merge(%{from: @from, to: @to, max_points: 400, spacecraft_id: "sc-1"}, extra)

    defp store(funs),
      do: %{history_store_policy: TelemetryStub.source_opts(funs)[:history_store_policy]}

    test "a window of 11,000 samples is answered bucketed, says so and is not cut" do
      decimated = fn _org, _mission, _point, _opts -> [native(6_000), native(5_000, at: 10)] end
      q = window(store(decimated_history_fun: decimated))

      assert {:ok, history} = PointHistory.load("org", "m", "HK.temp", q)
      assert history.resolution == :bucketed
      assert history.truncated == false
      assert Enum.sum(Enum.map(history.buckets, & &1.count)) == 11_000
      assert [%{last: 4.0, min: 1.0, max: 5.0}, _] = history.buckets
    end

    test "a window at or under the cap is the raw series" do
      decimated = fn _org, _mission, _point, _opts ->
        [native(HistoryStore.max_samples() - 100), native(100, at: 10)]
      end

      assert {:ok, history} =
               PointHistory.load(
                 "org",
                 "m",
                 "HK.temp",
                 window(store(decimated_history_fun: decimated))
               )

      assert history.resolution == :raw
      assert history.truncated == false
    end

    test "the receipt axis is aggregated on the receipt clock, not read raw" do
      parent = self()

      decimated = fn _org, _mission, _point, opts ->
        send(parent, {:opts, opts})
        [native(20_000)]
      end

      q = window(Map.put(store(decimated_history_fun: decimated), :time_axis, :receipt_time))

      assert {:ok, %{resolution: :bucketed, truncated: false}} =
               PointHistory.load("org", "m", "HK.temp", q)

      assert_received {:opts, opts}
      assert opts[:time_axis] == :receipt_time
      assert opts[:from_receipt_time] == @from
      assert opts[:to_receipt_time] == @to
      refute Keyword.has_key?(opts, :from_observed_at)
    end

    test "a store that cannot aggregate reports the cut: truncated when the window held more" do
      unsupported = fn _o, _m, _p, _opts ->
        {:error, {:unsupported_history_capability, :stub, :decimated_sample_history_result}}
      end

      raw = fn count ->
        fn _o, _m, _p, _opts -> for(i <- 1..count, do: sample(i, i * 1.0)) end
      end

      over = HistoryStore.max_samples() + 1

      assert {:ok, %{truncated: true, resolution: :raw}} =
               PointHistory.load(
                 "org",
                 "m",
                 "HK.temp",
                 window(store(decimated_history_fun: unsupported, latest_fun: raw.(over)))
               )

      assert {:ok, %{truncated: false}} =
               PointHistory.load(
                 "org",
                 "m",
                 "HK.temp",
                 window(store(decimated_history_fun: unsupported, latest_fun: raw.(50)))
               )
    end

    test "a boolean window over the cap is reported truncated" do
      raw = fn _o, _m, _p, _opts ->
        for i <- 1..(HistoryStore.max_samples() + 1), do: sample(i, rem(i, 2) == 0)
      end

      q = window(Map.merge(store(latest_fun: raw), %{kind: :boolean}))
      assert {:ok, %{truncated: true}} = PointHistory.load("org", "m", "HK.flag", q)
    end
  end

  describe "load_many/5 (the sister sparks, QA-2411)" do
    test "several spacecraft are one store read, one series each in request order" do
      parent = self()

      decimated = fn _org, _mission, _point, opts ->
        send(parent, {:opts, opts})

        [
          Map.put(native(10, craft: "sc-b"), :bucket_start, @from),
          native(12, craft: "sc-a")
        ]
      end

      q =
        Map.merge(
          %{from: @from, to: @to, max_points: 24},
          %{
            history_store_policy:
              TelemetryStub.source_opts(decimated_history_fun: decimated)[:history_store_policy]
          }
        )

      assert {:ok, %{bucket_width_ms: 150_000, series: series}} =
               PointHistory.load_many("org", "m", "HK.temp", ["sc-a", "sc-b", "sc-c"], q)

      assert Enum.map(series, & &1.spacecraft_id) == ["sc-a", "sc-b", "sc-c"]
      assert [%{count: 12}] = Enum.at(series, 0).buckets
      assert [%{count: 10}] = Enum.at(series, 1).buckets
      assert Enum.at(series, 2) == %{spacecraft_id: "sc-c", buckets: [], resolution: :raw}

      assert_received {:opts, opts}
      assert opts[:spacecraft_ids] == ["sc-a", "sc-b", "sc-c"]
      refute opts[:spacecraft_id]
      refute_received {:opts, _again}
    end
  end

  defp native(count, opts \\ []) do
    %{
      bucket_start: DateTime.add(@from, Keyword.get(opts, :at, 0)),
      bucket_end: DateTime.add(@from, Keyword.get(opts, :at, 0) + 9),
      min: 1.0,
      max: 5.0,
      mean: 3.0,
      last: 4.0,
      sample_count: count,
      spacecraft_id: Keyword.get(opts, :craft)
    }
  end
end
