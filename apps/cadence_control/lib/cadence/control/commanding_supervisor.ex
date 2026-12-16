defmodule Cadence.Control.CommandingSupervisor do
  @moduledoc """
  Commanding's processes: the two fact consumers that feed command verification (unless the root
  starts without them), then, unless the root starts without shared resources, the command
  dispatcher and the verifier scheduler.
  """

  use Supervisor

  alias Cadence.Control.CommandingSupervisor.Composition

  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts)

  @impl true
  def init(opts) do
    %Composition{} = composition = Keyword.fetch!(opts, :composition)

    children =
      fact_consumer_children(opts, composition) ++ shared_resource_children(opts, composition)

    Supervisor.init(children, strategy: :one_for_one)
  end

  defp fact_consumer_children(opts, composition) do
    if Keyword.get(opts, :start_fact_consumers?, true) do
      namespace = composition.command_process_namespace

      [
        {Cadence.Control.Commanding.ContactFactConsumer,
         composition.control_contact_fact_consumer_opts
         |> Keyword.put(:name, namespace.contact_fact_consumer)
         |> Keyword.put(:event_bus, composition.event_bus)},
        {Cadence.Control.RuntimeFactConsumer,
         composition.control_runtime_fact_consumer_opts
         |> Keyword.put(:name, namespace.runtime_fact_consumer)
         |> Keyword.put(:event_bus, composition.event_bus)}
      ]
    else
      []
    end
  end

  defp shared_resource_children(opts, composition) do
    if Keyword.get(opts, :start_shared_resources?, true) do
      command_dispatcher_children(composition) ++ command_verifier_scheduler_children(composition)
    else
      []
    end
  end

  defp command_dispatcher_children(%Composition{} = composition) do
    if composition.command_dispatch_supervisor_enabled? do
      [
        {Cadence.Control.Commanding.DispatchSupervisor,
         composition.command_dispatch_supervisor_child_opts}
      ]
    else
      []
    end
  end

  defp command_verifier_scheduler_children(%Composition{} = composition) do
    if composition.command_verifier_scheduler_enabled? do
      [
        {Cadence.Control.Commanding.VerifierScheduler,
         composition.command_verifier_scheduler_child_opts}
      ]
    else
      []
    end
  end
end
