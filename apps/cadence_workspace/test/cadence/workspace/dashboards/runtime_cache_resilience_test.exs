defmodule Cadence.Workspace.Dashboards.RuntimeCacheResilienceTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.ProcessLog
  alias Cadence.Workspace.Dashboards.{RuntimeCache, RuntimeCacheKey}

  setup do
    blocked_cache = spawn(fn -> receive do: (:stop -> :ok) end)
    on_exit(fn -> if Process.alive?(blocked_cache), do: Process.exit(blocked_cache, :kill) end)
    %{cache: RuntimeCache.client(blocked_cache, call_timeout_ms: 10, invalidate_timeout_ms: 10)}
  end

  test "a read does not wait for the owner: a miss, with nothing to fail", %{cache: cache} do
    key = %RuntimeCacheKey{layer: :frame, fingerprint: "blocked-cache", parts: %{}}

    log =
      ProcessLog.capture([self()], fn -> assert RuntimeCache.get_frame(key, cache) == :miss end)

    assert log == ""
  end

  @tag capture_log: true
  test "a put that times out fails open and says so", %{cache: cache} do
    key = %RuntimeCacheKey{layer: :frame, fingerprint: "blocked-cache", parts: %{}}

    log =
      ProcessLog.capture([self()], fn -> assert RuntimeCache.put_frame(key, [], cache) == :ok end)

    assert log =~ "Dashboard runtime cache put failed open"
  end

  test "an invalidation that times out is an error, never `nothing was cached`", %{cache: cache} do
    assert {:error, {:invalidate_failed, :frame, {:timeout, _call}}} =
             RuntimeCache.invalidate_frames(cache, mission_id: "mission-one")
  end
end
