defmodule Cadence.Workspace.Dashboards.RuntimeFactConsumerTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.EventBus
  alias Cadence.Platform.ProcessLog
  alias Cadence.Telemetry.Storage.Contracts.ObservationsCommitted
  alias Cadence.Workspace.Dashboards.{RuntimeCache, RuntimeFactConsumer, RuntimeInvalidation}
  alias Cadence.Workspace.Dashboards.RuntimeInvalidation.Coalescer

  @t0 ~U[2026-12-18 10:00:00Z]
  @flush [:cadence, :workspace, :runtime_invalidation, :flush]
  @boundary RuntimeInvalidation.telemetry_event()

  setup do
    ref = make_ref()
    me = self()
    suffix = System.unique_integer([:positive])

    :telemetry.attach_many(
      {__MODULE__, ref},
      [@flush, @boundary],
      fn event, measurements, metadata, _config ->
        send(me, {ref, event, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach({__MODULE__, ref}) end)
    %{ref: ref, suffix: suffix}
  end

  defp start_consumer(ctx, cache, window_ms \\ 5) do
    bus = start_supervised!({EventBus, name: nil, delivery: :sync, before_notify: nil}, id: :bus)

    start_supervised!(
      {RuntimeFactConsumer,
       name: :"consumer_#{ctx.suffix}",
       event_bus: bus,
       runtime_cache: cache,
       enabled?: true,
       window_ms: window_ms},
      id: :consumer
    )
  end

  defp fact(ctx, n) do
    %ObservationsCommitted{
      organization_id: "org_#{ctx.suffix}",
      mission_id: "mission_#{ctx.suffix}",
      data_source_id: "source",
      binding_id: "binding",
      realm: :flight,
      replay_run_id: nil,
      observable_ids: ["obs_#{n}"],
      spacecraft_ids: ["sc_#{rem(n, 3)}"],
      time_ranges: [
        %{axis: :receipt_time, from: DateTime.add(@t0, n), to: DateTime.add(@t0, n + 1)},
        %{axis: :generation_time, from: DateTime.add(@t0, n), to: DateTime.add(@t0, n + 1)}
      ],
      evidence_ref: %{kind: "telemetry_storage_write"},
      committed_at: @t0
    }
  end

  defp publish(consumer, fact), do: GenServer.cast(consumer, {:cadence_fact, :telemetry, fact})

  test "facts of one window are one flush: two cache calls per boundary, one broadcast each",
       ctx do
    cache = start_supervised!({RuntimeCache, name: nil})
    # A window no test run outlasts: the window is closed by hand below. With a short real window
    # the timer starts at the first fact, and on a loaded machine it can fire between two of the
    # twenty (BUG-ORCH-11).
    consumer = start_consumer(ctx, cache, 60_000)

    :ok =
      Phoenix.PubSub.subscribe(
        Cadence.PubSub,
        RuntimeInvalidation.mission_topic("org_#{ctx.suffix}", "mission_#{ctx.suffix}")
      )

    # The consumer handles its mailbox in order: `get_state` returns after all twenty are folded.
    for n <- 1..20, do: publish(consumer, fact(ctx, n))
    _folded = :sys.get_state(consumer)

    send(
      consumer,
      {:flush, Coalescer.key(fact(ctx, 1))}
    )

    # The telemetry events are VM-wide: other tests' consumers emit them too, so each is matched
    # to this test's cache (BUG-ORCH-11).
    assert_receive {_ref, @flush,
                    %{facts: 20, observables: 20, spacecraft_ids: 3, cache_calls: 6},
                    %{runtime_cache: ^cache}},
                   1_000

    # One source_watermark_changed and one historical_data_changed per axis: three boundaries.
    for _boundary <- 1..3, do: assert_receive({_, @boundary, _, %{runtime_cache: ^cache}}, 1_000)
    refute_receive {_ref, @boundary, _, %{runtime_cache: ^cache}}, 50

    for _broadcast <- 1..3 do
      assert_receive {:dashboard_runtime_invalidated,
                      %{scope: %{spacecraft_ids: ["sc_0", "sc_1", "sc_2"]}}},
                     1_000
    end

    refute_receive {:dashboard_runtime_invalidated, _}, 50
  end

  @tag capture_log: true
  test "a flush the cache does not answer keeps its batch and is retried", ctx do
    # The stand-in crashes on the invalidate call: the first attempt fails. Once it is gone there
    # is no cache to hold anything, so the retry of the same batch is applied.
    name = :"flaky_cache_#{ctx.suffix}"
    {:ok, flaky} = Agent.start(fn -> :ok end, name: name)
    ref = Process.monitor(flaky)
    consumer = start_consumer(ctx, name)

    log =
      ProcessLog.capture([consumer], fn ->
        publish(consumer, fact(ctx, 1))
        assert_receive {:DOWN, ^ref, :process, ^flaky, _reason}, 1_000
        assert_receive {_ref, @flush, %{facts: 1, observables: 1}, %{runtime_cache: ^name}}, 1_000
      end)

    assert log =~ "failed, retrying every 5 ms"
    # Logged once for the streak, not once per attempt.
    assert length(String.split(log, "failed, retrying")) == 2
  end

  test "a disabled consumer folds nothing", ctx do
    cache = start_supervised!({RuntimeCache, name: nil})
    bus = start_supervised!({EventBus, name: nil, delivery: :sync, before_notify: nil}, id: :bus)

    consumer =
      start_supervised!(
        {RuntimeFactConsumer,
         name: :"consumer_#{ctx.suffix}",
         event_bus: bus,
         runtime_cache: cache,
         enabled?: false,
         window_ms: 5}
      )

    publish(consumer, fact(ctx, 1))
    refute_receive {_, @flush, _, %{runtime_cache: ^cache}}, 50
  end
end
