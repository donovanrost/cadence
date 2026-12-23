defmodule Cadence.Attention.Issues.RunTest do
  # Pure: the runner takes its sources as arguments, so nothing here touches global config.
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Cadence.Attention.Issues.Run
  alias Cadence.Platform.ReadMemo

  for n <- 1..6 do
    defmodule Module.concat(__MODULE__, "S#{n}") do
      @moduledoc false
      def source, do: unquote("s#{n}")
    end
  end

  defmodule Slow do
    @moduledoc false
    def source, do: "slow"
    def timeout_ms, do: 20
  end

  defmodule Raises do
    @moduledoc false
    def source, do: "raises"
  end

  defmodule Exits do
    @moduledoc false
    def source, do: "exits"
  end

  defmodule Throws do
    @moduledoc false
    def source, do: "throws"
  end

  defp sources(count), do: for(n <- 1..count, do: Module.concat(__MODULE__, "S#{n}"))

  defp started do
    assert_receive {:started, name, pid}, 1_000
    {name, pid}
  end

  # A read that announces itself, then waits to be released.
  defp gated(test) do
    fn source ->
      send(test, {:started, source.source(), self()})

      receive do
        :release -> source.source()
      end
    end
  end

  test "every source starts before any has finished: parallel, proven by a barrier" do
    test = self()
    task = Task.async(fn -> Run.map(sources(4), gated(test), concurrency: 4) end)

    # Under a serial run the second `started` can never arrive: the first is still waiting.
    pids = for _ <- 1..4, do: started() |> elem(1)
    Enum.each(pids, &send(&1, :release))

    assert %{results: results, degraded: []} = Task.await(task)
    assert Enum.map(results, &elem(&1, 1)) == ~w(s1 s2 s3 s4)
  end

  test "no more than the configured number run at once" do
    test = self()
    live = :atomics.new(1, [])
    peak = :atomics.new(1, [])

    gate = fn source ->
      now = :atomics.add_get(live, 1, 1)
      if now > :atomics.get(peak, 1), do: :atomics.put(peak, 1, now)
      send(test, {:started, source.source(), self()})

      receive do
        :release -> :atomics.sub(live, 1, 1)
      end
    end

    task = Task.async(fn -> Run.map(sources(6), gate, concurrency: 2) end)

    # The first two are both waiting before either is released, so the third is held back by the
    # bound and by nothing else.
    {_, first} = started()
    {_, second} = started()
    assert :atomics.get(live, 1) == 2
    Enum.each([first, second], &send(&1, :release))

    for _ <- 3..6 do
      {_name, pid} = started()
      assert :atomics.get(live, 1) <= 2
      send(pid, :release)
    end

    assert %{degraded: []} = Task.await(task)
    # Two ran together (the first two were both waiting when the third had to be held back).
    assert :atomics.get(peak, 1) == 2
  end

  test "results keep the order of the sources whatever order they finish in" do
    test = self()
    task = Task.async(fn -> Run.map(sources(3), gated(test), concurrency: 3) end)
    pids = for _ <- 1..3, do: started()

    # Release in the opposite order of the registration.
    for {_name, pid} <- Enum.sort(pids, :desc), do: send(pid, :release)

    assert %{results: results} = Task.await(task)
    assert Enum.map(results, &elem(&1, 1)) == ~w(s1 s2 s3)
  end

  test "a source that raises, exits or throws is degraded; the others still answer" do
    fun = fn
      Raises -> raise "boom"
      Exits -> exit(:gone)
      Throws -> throw(:ball)
      source -> source.source()
    end

    log =
      capture_log(fn ->
        assert %{results: results, degraded: degraded} =
                 Run.map([Raises, Exits, hd(sources(1)), Throws], fun)

        assert Enum.map(results, &elem(&1, 1)) == ["s1"]

        assert degraded == [
                 %{source: "raises", reason: :failed},
                 %{source: "exits", reason: :failed},
                 %{source: "throws", reason: :failed}
               ]
      end)

    assert log =~ "attention source raises failed"
  end

  test "a source out of time is degraded by its own timeout_ms; the others answer" do
    fun = fn
      Slow ->
        receive do
          :never -> :unreachable
        end

      source ->
        source.source()
    end

    log =
      capture_log(fn ->
        assert %{results: [{_s1, "s1"}], degraded: [%{source: "slow", reason: :timeout}]} =
                 Run.map([Slow, hd(sources(1))], fun)
      end)

    assert log =~ "attention source slow gave no answer in 20 ms"
  end

  test "the timeout option applies to a source that names none" do
    fun = fn _source ->
      receive do
        :never -> :unreachable
      end
    end

    capture_log(fn ->
      assert %{results: [], degraded: [%{source: "s1", reason: :timeout}]} =
               Run.map(sources(1), fun, timeout_ms: 10)
    end)
  end

  test "tasks adopt the request's memo: a read two sources share runs once" do
    reads = :counters.new(1, [])

    shared = fn _source ->
      ReadMemo.fetch(:fleet, fn ->
        :counters.add(reads, 1, 1)
        {:ok, :rows}
      end)
    end

    ReadMemo.with_memo(fn ->
      assert %{results: results, degraded: []} = Run.map(sources(6), shared, concurrency: 6)
      assert Enum.all?(results, &(elem(&1, 1) == {:ok, :rows}))
    end)

    assert :counters.get(reads, 1) == 1
  end

  test "a read emits its duration and outcome" do
    test = self()
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      [:cadence, :attention, :source, :read],
      fn _event, measurements, metadata, _config ->
        if metadata.source == "s1", do: send(test, {:read, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)

    Run.map(sources(1), & &1.source(), op: :counts)

    assert_receive {:read, %{duration: duration}, %{op: :counts, outcome: :ok}}, 1_000
    assert is_integer(duration)
  end
end
