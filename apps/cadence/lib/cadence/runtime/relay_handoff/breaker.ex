defmodule Cadence.Runtime.RelayHandoff.Breaker do
  @moduledoc """
  Which origin craft partitions a relay's hand-off has just given up on (#1190).

  After the bounded retry fails for an origin endpoint, the endpoint is **open** for a cooldown: the
  hand-off of the evidences that follow makes one short attempt and, failing it, refuses that
  craft's packets at once, instead of every evidence of the relay's stream waiting out the whole
  retry window again. A success closes it. One ETS table per runtime namespace, owned by this
  process (a child of the runtime supervisor); with no table (a runtime that isn't running) every
  endpoint is closed.
  """
  use GenServer

  alias Cadence.Runtime.ProcessNamespace

  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts) do
    namespace = Keyword.fetch!(opts, :process_namespace)
    %{id: {__MODULE__, table(namespace)}, start: {__MODULE__, :start_link, [opts]}}
  end

  def start_link(opts) do
    namespace = Keyword.fetch!(opts, :process_namespace)
    GenServer.start_link(__MODULE__, table(namespace))
  end

  @impl true
  def init(table) do
    :ets.new(table, [:set, :public, :named_table, read_concurrency: true])
    {:ok, table}
  end

  @doc "Whether the endpoint is open at `now` (ms)."
  @spec open?(ProcessNamespace.t(), binary(), binary(), integer()) :: boolean()
  def open?(namespace, mission_id, endpoint, now) do
    case :ets.lookup(table(namespace), {mission_id, endpoint}) do
      [{_key, until}] -> now < until
      [] -> false
    end
  rescue
    ArgumentError -> false
  end

  @doc "Opens the endpoint until `until` (ms)."
  @spec trip(ProcessNamespace.t(), binary(), binary(), integer()) :: :ok
  def trip(namespace, mission_id, endpoint, until) do
    :ets.insert(table(namespace), {{mission_id, endpoint}, until})
    :ok
  rescue
    ArgumentError -> :ok
  end

  @doc "Closes the endpoint."
  @spec reset(ProcessNamespace.t(), binary(), binary()) :: :ok
  def reset(namespace, mission_id, endpoint) do
    :ets.delete(table(namespace), {mission_id, endpoint})
    :ok
  rescue
    ArgumentError -> :ok
  end

  defp table(%ProcessNamespace{registry: registry}),
    do: Module.concat(registry, RelayHandoffBreaker)
end
