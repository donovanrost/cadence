defmodule Cadence.MissionRuntime.Engine.RelayHandoff.Breaker do
  @moduledoc """
  A circuit breaker per origin endpoint for a relay's hand-offs (#1190), the standard three states:

    * **closed**: hand-offs proceed, with the whole retry window;
    * **open** (after the window failed, for the cooldown): **no attempt at all**, the packets are
      refused at once, so a hung or down origin partition costs the relay's stream nothing per
      evidence;
    * **half-open** (the cooldown ended): **exactly one probe**, the first evidence to ask, with
      one attempt; every other evidence asked while it is in flight is refused. A success closes
      the breaker, a failure opens it again for another cooldown. A probe that never reports (its
      process died) expires with its lease, and the next caller probes.

  One process per runtime namespace, a child of the runtime supervisor; the decisions are
  serialised here so exactly one caller becomes the probe. With no process running, every endpoint
  is closed.
  """
  use GenServer

  alias Cadence.MissionRuntime.ProcessNamespace

  @call_timeout 1_000

  @type decision :: :proceed | :probe | :refuse

  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts) do
    namespace = Keyword.fetch!(opts, :process_namespace)
    %{id: {__MODULE__, name(namespace)}, start: {__MODULE__, :start_link, [opts]}}
  end

  def start_link(opts) do
    namespace = Keyword.fetch!(opts, :process_namespace)
    GenServer.start_link(__MODULE__, %{}, name: name(namespace))
  end

  @impl true
  def init(state), do: {:ok, state}

  @doc """
  What a hand-off to the endpoint does now, at `now` (ms): `:proceed` (closed), `:probe` (this
  caller is the one probe; it must report `success/3` or `failure/5`) or `:refuse` (open, or a
  probe is in flight). `lease_ms` bounds how long a probe may take before another may probe.
  """
  @spec acquire(ProcessNamespace.t(), binary(), binary(), integer(), pos_integer()) :: decision()
  def acquire(namespace, mission_id, endpoint, now, lease_ms) do
    GenServer.call(
      name(namespace),
      {:acquire, {mission_id, endpoint}, now, lease_ms},
      @call_timeout
    )
  catch
    :exit, _not_running -> :proceed
  end

  @doc "The hand-off succeeded: closes the breaker."
  @spec success(ProcessNamespace.t(), binary(), binary()) :: :ok
  def success(namespace, mission_id, endpoint) do
    GenServer.call(name(namespace), {:success, {mission_id, endpoint}}, @call_timeout)
  catch
    :exit, _not_running -> :ok
  end

  @doc "The hand-off (a window, or a probe) failed: opens the breaker for `cooldown_ms` from `now`."
  @spec failure(ProcessNamespace.t(), binary(), binary(), integer(), pos_integer()) :: :ok
  def failure(namespace, mission_id, endpoint, now, cooldown_ms) do
    GenServer.call(
      name(namespace),
      {:failure, {mission_id, endpoint}, now + cooldown_ms},
      @call_timeout
    )
  catch
    :exit, _not_running -> :ok
  end

  @doc "Whether the endpoint is open at `now` (not half-open, not closed)."
  @spec open?(ProcessNamespace.t(), binary(), binary(), integer()) :: boolean()
  def open?(namespace, mission_id, endpoint, now) do
    GenServer.call(name(namespace), {:open?, {mission_id, endpoint}, now}, @call_timeout)
  catch
    :exit, _not_running -> false
  end

  @impl true
  def handle_call({:acquire, key, now, lease_ms}, _from, state) do
    case Map.get(state, key) do
      nil ->
        {:reply, :proceed, state}

      %{until: until} when now < until ->
        {:reply, :refuse, state}

      %{probe_until: probe_until} when is_integer(probe_until) and now < probe_until ->
        {:reply, :refuse, state}

      entry ->
        {:reply, :probe, Map.put(state, key, %{entry | probe_until: now + lease_ms})}
    end
  end

  def handle_call({:success, key}, _from, state), do: {:reply, :ok, Map.delete(state, key)}

  def handle_call({:failure, key, until}, _from, state),
    do: {:reply, :ok, Map.put(state, key, %{until: until, probe_until: nil})}

  def handle_call({:open?, key, now}, _from, state) do
    {:reply, match?(%{until: until} when now < until, Map.get(state, key)), state}
  end

  defp name(%ProcessNamespace{registry: registry}),
    do: Module.concat(registry, RelayHandoffBreaker)
end
