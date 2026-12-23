defmodule Cadence.Platform.ReadMemoTest do
  use ExUnit.Case, async: true

  alias Cadence.Platform.ReadMemo

  defp counter, do: :counters.new(1, [])
  defp bump(counter), do: :counters.add(counter, 1, 1)
  defp count(counter), do: :counters.get(counter, 1)

  test "outside a memo fetch just reads, every time" do
    reads = counter()
    load = fn -> bump(reads) && {:ok, :v} end

    assert ReadMemo.handle() == nil
    assert {:ok, :v} = ReadMemo.fetch(:k, load)
    assert {:ok, :v} = ReadMemo.fetch(:k, load)
    assert count(reads) == 2
  end

  test "inside a memo an {:ok, _} read is kept; anything else is read again" do
    reads = counter()

    ReadMemo.with_memo(fn ->
      load = fn -> bump(reads) && {:ok, :v} end
      assert {:ok, :v} = ReadMemo.fetch(:k, load)
      assert {:ok, :v} = ReadMemo.fetch(:k, load)

      failing = fn -> bump(reads) && {:error, :down} end
      assert {:error, :down} = ReadMemo.fetch(:bad, failing)
      assert {:error, :down} = ReadMemo.fetch(:bad, failing)
    end)

    assert count(reads) == 3
  end

  test "nested with_memo shares the outer memo; the memo ends with the outer call" do
    reads = counter()
    load = fn -> bump(reads) && {:ok, :v} end

    ReadMemo.with_memo(fn ->
      outer = ReadMemo.handle()
      ReadMemo.fetch(:k, load)

      ReadMemo.with_memo(fn ->
        assert ReadMemo.handle() == outer
        ReadMemo.fetch(:k, load)
      end)
    end)

    assert count(reads) == 1
    assert ReadMemo.handle() == nil
  end

  test "a task adopts the memo, so it sees what the request already read" do
    reads = counter()
    load = fn -> bump(reads) && {:ok, :v} end

    ReadMemo.with_memo(fn ->
      ReadMemo.fetch(:k, load)
      handle = ReadMemo.handle()

      task = Task.async(fn -> ReadMemo.adopt(handle, fn -> ReadMemo.fetch(:k, load) end) end)
      assert {:ok, :v} = Task.await(task)

      # Without adopting, the task has no memo and reads again.
      assert {:ok, :v} = Task.await(Task.async(fn -> ReadMemo.fetch(:k, load) end))
    end)

    assert count(reads) == 2
  end

  test "single-flight: tasks asking for one key at once read it once" do
    reads = counter()
    parent = self()

    ReadMemo.with_memo(fn ->
      handle = ReadMemo.handle()

      loader = fn ->
        bump(reads)
        send(parent, {:loading, self()})

        receive do
          :go -> {:ok, :fleet}
        end
      end

      tasks =
        for _ <- 1..8 do
          Task.async(fn -> ReadMemo.adopt(handle, fn -> ReadMemo.fetch(:fleet, loader) end) end)
        end

      assert_receive {:loading, winner}, 1_000
      # The other seven wait on the winner's flight entry: every waiter is registered.
      await_waiters(handle, 7)
      send(winner, :go)

      assert Enum.map(tasks, &Task.await/1) == List.duplicate({:ok, :fleet}, 8)
    end)

    assert count(reads) == 1
  end

  test "a loader that dies releases its waiters, who then load for themselves" do
    parent = self()

    ReadMemo.with_memo(fn ->
      handle = ReadMemo.handle()

      doomed =
        spawn(fn ->
          ReadMemo.adopt(handle, fn ->
            ReadMemo.fetch(:k, fn ->
              send(parent, :loading)
              Process.sleep(:infinity)
            end)
          end)
        end)

      assert_receive :loading, 1_000

      waiter =
        Task.async(fn ->
          ReadMemo.adopt(handle, fn -> ReadMemo.fetch(:k, fn -> {:ok, :mine} end) end)
        end)

      await_waiters(handle, 1)
      Process.exit(doomed, :kill)

      assert {:ok, :mine} = Task.await(waiter)
    end)
  end

  test "a loader that returns an error is not cached; the waiter loads itself" do
    parent = self()

    ReadMemo.with_memo(fn ->
      handle = ReadMemo.handle()

      first =
        Task.async(fn ->
          ReadMemo.adopt(handle, fn ->
            ReadMemo.fetch(:k, fn ->
              send(parent, {:loading, self()})

              receive do
                :go -> {:error, :down}
              end
            end)
          end)
        end)

      assert_receive {:loading, winner}, 1_000

      second =
        Task.async(fn ->
          ReadMemo.adopt(handle, fn -> ReadMemo.fetch(:k, fn -> {:ok, :again} end) end)
        end)

      await_waiters(handle, 1)
      send(winner, :go)

      assert {:error, :down} = Task.await(first)
      assert {:ok, :again} = Task.await(second)
    end)
  end

  # Waits (bounded) until `n` processes are registered as waiting on the memo, by yielding to
  # the scheduler rather than sleeping.
  defp await_waiters(handle, n, tries \\ 10_000) do
    waiting = :ets.match(handle, {{:waiter, :_, :"$1"}, :_}) |> length()

    cond do
      waiting >= n -> :ok
      tries == 0 -> flunk("#{n} waiters never registered")
      true -> :erlang.yield() && await_waiters(handle, n, tries - 1)
    end
  end
end
