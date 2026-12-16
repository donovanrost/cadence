defmodule Cadence.Workspace.Dashboards.Supervisor do
  @moduledoc """
  Starts the dashboards' runtime processes: the frame cache, the source circuit breaker and the
  fact consumer that invalidates both when a dashboard version changes.

  These processes hold plans and frames derived from cross-plane reads, so they are Reads state
  (DEC-ORCH-12.2). The supervisor is an Application sibling of `Cadence.Reads.Supervisor`, with
  its own restart domain: a crash here never restarts the projection consumers, and the other way
  round.

  The fact consumer starts whenever runtime invalidation is on, with the cache off too, because
  the console's refresh broadcast depends on it (DEC-B1-3).
  """

  use Supervisor

  alias Cadence.Reads.Composition

  alias Cadence.Workspace.Dashboards.{
    RuntimeCache,
    RuntimeComposition,
    RuntimeFactConsumer,
    SourceCircuitBreaker
  }

  @doc false
  def child_spec(opts) do
    composition = composition(opts)

    %{
      id: composition.dashboards_supervisor_name,
      start: {__MODULE__, :start_link, [Keyword.put(opts, :composition, composition)]},
      type: :supervisor
    }
  end

  @doc false
  def start_link(opts \\ []) do
    composition = composition(opts)
    opts = Keyword.put(opts, :composition, composition)

    Supervisor.start_link(__MODULE__, opts, name: composition.dashboards_supervisor_name)
  end

  @impl true
  def init(opts) do
    composition = composition(opts)
    dashboard_runtime = composition.dashboard_runtime_composition

    children =
      cache_children(dashboard_runtime) ++
        fact_consumer_children(dashboard_runtime, composition) ++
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

  defp fact_consumer_children(
         %RuntimeComposition{} = dashboard_runtime,
         %Composition{} = root
       ) do
    if dashboard_runtime.runtime_invalidation? do
      [
        {RuntimeFactConsumer,
         root.dashboard_runtime_fact_consumer_opts
         |> Keyword.put(:event_bus, root.event_bus)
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

  defp composition(opts) do
    case Keyword.fetch(opts, :composition) do
      {:ok, %Composition{} = composition} -> composition
      :error -> Composition.from_application([])
    end
  end
end
