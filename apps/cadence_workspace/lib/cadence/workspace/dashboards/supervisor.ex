defmodule Cadence.Workspace.Dashboards.Supervisor do
  @moduledoc """
  Starts the dashboards' runtime processes: the frame cache, the source circuit breaker and the
  fact consumer that invalidates both when a dashboard version changes.

  These processes hold plans and frames derived from cross-area reads, so they are Workspace state
  (DEC-ORCH-12.2). The supervisor is an Application sibling of `Cadence.Workspace.Supervisor`, with
  its own restart domain: a crash here never restarts the projection consumers, and the other way
  round. It is given everything it starts from (`:name`, `:runtime`, `:event_bus`,
  `:fact_consumer_opts`) and reads no composition of its own: until E11b moves the wiring into
  this app, `Cadence.Workspace.Composition.dashboards_supervisor_opts/1` builds the options
  (DEC-E11a-2).

  The fact consumer starts whenever runtime invalidation is on, with the cache off too, because
  the console's refresh broadcast depends on it (DEC-B1-3).
  """

  use Supervisor

  alias Cadence.Workspace.Dashboards.{
    RuntimeCache,
    RuntimeComposition,
    RuntimeFactConsumer,
    SourceCircuitBreaker
  }

  @doc false
  def child_spec(opts) do
    %{
      id: Keyword.fetch!(opts, :name),
      start: {__MODULE__, :start_link, [opts]},
      type: :supervisor
    }
  end

  @doc false
  def start_link(opts) do
    Supervisor.start_link(__MODULE__, opts, name: Keyword.fetch!(opts, :name))
  end

  @impl true
  def init(opts) do
    %RuntimeComposition{} = dashboard_runtime = Keyword.fetch!(opts, :runtime)

    children =
      cache_children(dashboard_runtime) ++
        fact_consumer_children(dashboard_runtime, opts) ++
        circuit_breaker_children(dashboard_runtime)

    Supervisor.init(children, strategy: :one_for_one)
  end

  defp cache_children(%RuntimeComposition{} = composition) do
    if composition.runtime_cache_enabled? do
      [{RuntimeCache, composition.runtime_cache_child_opts}]
    else
      []
    end
  end

  defp fact_consumer_children(%RuntimeComposition{} = dashboard_runtime, opts) do
    if dashboard_runtime.runtime_invalidation? do
      [
        {RuntimeFactConsumer,
         opts
         |> Keyword.fetch!(:fact_consumer_opts)
         |> Keyword.put(:event_bus, Keyword.fetch!(opts, :event_bus))
         |> Keyword.put(:enabled?, dashboard_runtime.runtime_invalidation?)
         |> Keyword.put(:runtime_cache, dashboard_runtime.runtime_invalidation_cache)}
      ]
    else
      []
    end
  end

  defp circuit_breaker_children(%RuntimeComposition{} = composition) do
    if composition.source_circuit_breaker_enabled? do
      [{SourceCircuitBreaker, composition.source_circuit_breaker_child_opts}]
    else
      []
    end
  end
end
