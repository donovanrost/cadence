defmodule Cadence.Workspace.Supervisor do
  @moduledoc """
  Starts the Reads consumers and projections. The dashboards' cache, breaker and fact consumer
  are `Cadence.Workspace.Dashboards.Supervisor`, a sibling (DEC-ORCH-11, DEC-ORCH-12.2).
  """

  use Supervisor

  alias Cadence.Workspace.Composition

  def child_spec(opts) do
    composition = composition(opts)

    %{
      id: supervisor_name(opts, composition),
      start: {__MODULE__, :start_link, [Keyword.put(opts, :composition, composition)]},
      type: :supervisor
    }
  end

  def start_link(opts \\ []) do
    composition = composition(opts)
    opts = Keyword.put(opts, :composition, composition)

    case supervisor_name(opts, composition) do
      nil -> Supervisor.start_link(__MODULE__, opts)
      name -> Supervisor.start_link(__MODULE__, opts, name: name)
    end
  end

  @impl true
  def init(opts) do
    composition = composition(opts)

    children =
      [
        {Cadence.Workspace.FactConsumers.Runtime,
         fact_consumer_opts(
           opts,
           :runtime_fact_consumer_opts,
           composition.projections_runtime_fact_consumer_opts,
           composition
         )},
        {Cadence.Workspace.FactConsumers.Domain,
         fact_consumer_opts(
           opts,
           :domain_fact_consumer_opts,
           composition.projections_domain_fact_consumer_opts,
           composition
         )}
      ] ++
        composition.mission_health_observability_children

    Supervisor.init(children, strategy: :one_for_one)
  end

  defp fact_consumer_opts(_opts, _key, configured_opts, %Composition{} = composition) do
    Keyword.put(configured_opts, :event_bus, composition.event_bus)
  end

  defp supervisor_name(_opts, %Composition{} = composition),
    do: composition.projections_supervisor_name

  defp composition(opts) do
    case Keyword.fetch(opts, :composition) do
      {:ok, %Composition{} = composition} ->
        composition

      :error ->
        compatibility_opts =
          []
          |> copy_option(opts, :name, :projections_supervisor_name)
          |> copy_option(opts, :dashboard_runtime_composition)
          |> copy_option(opts, :dashboard_runtime_fact_consumer_opts)
          |> copy_option(
            opts,
            :runtime_fact_consumer_opts,
            :projections_runtime_fact_consumer_opts
          )
          |> copy_option(
            opts,
            :domain_fact_consumer_opts,
            :projections_domain_fact_consumer_opts
          )

        Composition.from_application(compatibility_opts)
    end
  end

  defp copy_option(target, source, source_key, target_key \\ nil) do
    case Keyword.fetch(source, source_key) do
      {:ok, value} -> Keyword.put(target, target_key || source_key, value)
      :error -> target
    end
  end
end
