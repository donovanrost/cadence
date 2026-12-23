defmodule Cadence.Workspace.Dashboards.RuntimeCacheExpiryTest do
  @moduledoc """
  QA-4802: an entry is served for its lifetime and no longer, and the owner frees the expired
  ones. A lifetime of 0 is expired at once, so no test waits for time to pass.
  """
  use Cadence.UnitCase, async: true

  alias Cadence.Workspace.Dashboards.{RuntimeCache, RuntimeCacheKey}

  @key %RuntimeCacheKey{layer: :frame, fingerprint: "expiring", parts: %{}}
  @sweep [:cadence, :workspace, :runtime_cache, :sweep]

  defp start_cache(opts) do
    # The owner sweeps when the test sends `:sweep`, not on its own timer.
    opts = Keyword.put_new(opts, :sweep_ms, 3_600_000)
    pid = start_supervised!({RuntimeCache, [name: nil] ++ opts}, id: make_ref())
    {pid, RuntimeCache.client(pid)}
  end

  defp entries(pid), do: :ets.info(:sys.get_state(pid).table, :size)

  test "an entry within its lifetime is served" do
    {_pid, cache} = start_cache(ttl_ms: 60_000)
    :ok = RuntimeCache.put_frame(@key, [], cache)

    assert {:ok, []} = RuntimeCache.get_frame(@key, cache)
  end

  test "an entry past its lifetime is not served, swept or not" do
    {pid, cache} = start_cache(ttl_ms: 0)
    :ok = RuntimeCache.put_frame(@key, [], cache)

    assert RuntimeCache.get_frame(@key, cache) == :miss
    # Still held until the owner sweeps: the read did not depend on it.
    assert entries(pid) == 1
  end

  test "the sweep frees expired entries and keeps the others" do
    {pid, cache} = start_cache(ttl_ms: 0)
    :ok = RuntimeCache.put_frame(@key, [], cache)

    ref = make_ref()
    me = self()
    handler = {__MODULE__, ref}

    :telemetry.attach(
      handler,
      @sweep,
      fn _event, measurements, %{server: server}, _config ->
        send(me, {ref, server, measurements})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    send(pid, :sweep)
    assert_receive {^ref, ^pid, %{deleted: 1}}
    assert entries(pid) == 0

    {live, live_cache} = start_cache(ttl_ms: 60_000)
    :ok = RuntimeCache.put_frame(@key, [], live_cache)
    send(live, :sweep)
    assert_receive {^ref, ^live, %{deleted: 0}}
    assert entries(live) == 1
  end

  test "the lifetime is configurable and defaults to minutes" do
    {pid, _cache} = start_cache([])
    assert :sys.get_state(pid).ttl_ms == 300_000

    {pid, _cache} = start_cache(ttl_ms: 1_500)
    assert :sys.get_state(pid).ttl_ms == 1_500
  end
end
