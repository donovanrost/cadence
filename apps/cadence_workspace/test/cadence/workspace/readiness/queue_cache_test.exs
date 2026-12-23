defmodule Cadence.Workspace.Readiness.QueueCacheTest do
  # The cache is one named process, but every test keys its own organization and mission, so the
  # tests share nothing but the process.
  use ExUnit.Case, async: true

  alias Cadence.Platform.ScopedReadUpdates
  alias Cadence.Workspace.Dashboards.RuntimeInvalidation
  alias Cadence.Workspace.Dashboards.RuntimeInvalidation.Event
  alias Cadence.Workspace.Readiness.QueueCache

  setup do
    id = System.unique_integer([:positive])
    %{key: {"org-#{id}", "mission-#{id}"}, reads: :counters.new(1, [])}
  end

  defp loader(reads, value \\ [:finding]) do
    fn ->
      :counters.add(reads, 1, 1)
      value
    end
  end

  defp reads(reads), do: :counters.get(reads, 1)

  # Messages from one sender arrive in order: a call after the publish is served after the event.
  defp settled, do: :sys.get_state(QueueCache)

  test "a second read within the TTL is the cache's: the evaluation runs once", c do
    assert QueueCache.fetch(c.key, loader(c.reads)) == [:finding]
    assert QueueCache.fetch(c.key, loader(c.reads)) == [:finding]
    assert reads(c.reads) == 1
  end

  test "missions are cached apart", c do
    {org, mission} = c.key
    QueueCache.fetch(c.key, loader(c.reads))
    QueueCache.fetch({org, mission <> "-other"}, loader(c.reads))
    assert reads(c.reads) == 2
  end

  test "the TTL is the backstop: at the expiry the evaluation runs again", c do
    opts = [ttl_s: 30, now_ms: 1_000]
    QueueCache.fetch(c.key, loader(c.reads), opts)

    QueueCache.fetch(c.key, loader(c.reads), now_ms: 30_999)
    assert reads(c.reads) == 1

    QueueCache.fetch(c.key, loader(c.reads), now_ms: 31_000)
    assert reads(c.reads) == 2
  end

  test "each read update the readiness screen follows drops the mission's findings", c do
    {org, mission} = c.key

    for event <-
          ~w(configuration_changed spacecraft_configuration_changed stations_changed providers_changed activations_changed)a do
      QueueCache.fetch(c.key, loader(c.reads))
      before = reads(c.reads)
      :ok = ScopedReadUpdates.publish(event, org, mission)
      settled()

      QueueCache.fetch(c.key, loader(c.reads))
      assert reads(c.reads) == before + 1, "#{event} did not invalidate"
    end
  end

  test "an event of another mission leaves this one cached", c do
    {org, mission} = c.key
    QueueCache.fetch(c.key, loader(c.reads))
    QueueCache.fetch({org, mission <> "-other"}, loader(c.reads))

    :ok = ScopedReadUpdates.publish(:stations_changed, org, mission <> "-other")
    settled()

    QueueCache.fetch(c.key, loader(c.reads))
    assert reads(c.reads) == 2
  end

  test "a read update the screen does not follow leaves the findings", c do
    {org, mission} = c.key
    QueueCache.fetch(c.key, loader(c.reads))
    :ok = ScopedReadUpdates.publish(:attention_changed, org, mission)
    settled()
    QueueCache.fetch(c.key, loader(c.reads))
    assert reads(c.reads) == 1
  end

  test "the runtime changes of the catalog, the bindings and source health drop them too", c do
    {org, mission} = c.key

    for boundary <-
          ~w(catalog_revision_changed data_source_binding_changed source_health_changed)a do
      QueueCache.fetch(c.key, loader(c.reads))
      before = reads(c.reads)
      broadcast(boundary, org, mission)
      settled()
      QueueCache.fetch(c.key, loader(c.reads))
      assert reads(c.reads) == before + 1, "#{boundary} did not invalidate"
    end

    # One the readiness does not read leaves them.
    QueueCache.fetch(c.key, loader(c.reads))
    before = reads(c.reads)
    broadcast(:events_changed, org, mission)
    settled()
    QueueCache.fetch(c.key, loader(c.reads))
    assert reads(c.reads) == before
  end

  defp broadcast(boundary, org, mission) do
    filters = %{organization_id: org, mission_id: mission}
    event = Event.new(boundary, [:plan], filters, %{}, %{})

    Phoenix.PubSub.broadcast(
      Cadence.PubSub,
      RuntimeInvalidation.mission_topic(org, mission),
      {:dashboard_runtime_invalidated, event}
    )
  end

  test "single-flight: eight readers of a cold mission cause one evaluation", c do
    parent = self()

    slow = fn ->
      :counters.add(c.reads, 1, 1)
      send(parent, {:evaluating, self()})

      receive do
        :go -> [:finding]
      end
    end

    tasks = for _ <- 1..8, do: Task.async(fn -> QueueCache.fetch(c.key, slow) end)

    assert_receive {:evaluating, evaluator}, 1_000
    await_waiters(7)
    send(evaluator, :go)

    assert Enum.map(tasks, &Task.await/1) == List.duplicate([:finding], 8)
    assert reads(c.reads) == 1
  end

  test "an evaluation that an event overtakes is answered to those waiting, not kept", c do
    {org, mission} = c.key
    parent = self()

    slow = fn ->
      send(parent, {:evaluating, self()})

      receive do
        :go -> [:stale]
      end
    end

    first = Task.async(fn -> QueueCache.fetch(c.key, slow) end)
    assert_receive {:evaluating, evaluator}, 1_000

    :ok = ScopedReadUpdates.publish(:stations_changed, org, mission)
    settled()
    send(evaluator, :go)

    assert Task.await(first) == [:stale]
    assert QueueCache.fetch(c.key, loader(c.reads, [:fresh])) == [:fresh]
  end

  test "an evaluation that raises is not kept, and a waiter evaluates for itself", c do
    parent = self()

    failing = fn ->
      send(parent, {:evaluating, self()})

      receive do
        :go -> raise "database down"
      end
    end

    first = Task.async(fn -> catch_error(QueueCache.fetch(c.key, failing)) end)
    assert_receive {:evaluating, evaluator}, 1_000
    second = Task.async(fn -> QueueCache.fetch(c.key, loader(c.reads, [:mine])) end)
    await_waiters(1)
    send(evaluator, :go)

    assert %RuntimeError{} = Task.await(first)
    assert Task.await(second) == [:mine]
  end

  # Until `count` callers are parked on a flight, by yielding rather than sleeping.
  defp await_waiters(count, tries \\ 100_000) do
    waiting =
      QueueCache
      |> :sys.get_state()
      |> Map.fetch!(:flights)
      |> Map.values()
      |> Enum.map(&length(&1.waiters))
      |> Enum.sum()

    cond do
      waiting >= count -> :ok
      tries == 0 -> flunk("#{count} waiters never queued")
      true -> :erlang.yield() && await_waiters(count, tries - 1)
    end
  end
end
