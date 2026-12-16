defmodule Cadence.Control.Supervisor do
  @moduledoc """
  Control's root until the Commanding app owns its root: it starts the one area supervisor that is
  not yet an app, `CommandingSupervisor`.

  Fleet's registry and mission supervisor start before it, in the Fleet application
  (`Cadence.Fleet.Application`), the Data connections, Ground network and Contacts supervisors too
  (`Cadence.DataConnections.Application`, `Cadence.GroundNetwork.Application`,
  `Cadence.Contacts.Application`), and mission recovery starts after it, under the root application
  (`Cadence.Application`), so the order of the processes is unchanged: Fleet (the registry and
  mission supervisor), Data connections, Ground network, Contacts, `CommandingSupervisor`, then
  `Cadence.Fleet.MissionControl.Recovery`. The drain stops them in the reverse order
  (`Cadence.RootComposition.drain_order/1`).

  Commanding takes its own composition (`:commanding`); one that is not given is captured from
  application config. The root's name is Fleet's `root_supervisor`.

  Options: `:start_fact_consumers?` and `:start_shared_resources?` (each defaults to true).
  """

  use Supervisor

  alias Cadence.Control.CommandingSupervisor
  alias Cadence.Control.CommandingSupervisor.Composition, as: CommandingComposition
  alias Cadence.Fleet.Composition, as: FleetComposition

  def child_spec(opts) do
    %{
      id: fleet(opts).process_namespace.root_supervisor,
      start: {__MODULE__, :start_link, [opts]},
      type: :supervisor
    }
  end

  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: fleet(opts).process_namespace.root_supervisor)
  end

  @impl true
  def init(opts) do
    shared = Keyword.take(opts, [:start_shared_resources?])

    children = [
      {CommandingSupervisor,
       [composition: composition(opts, :commanding, CommandingComposition)] ++
         Keyword.take(opts, [:start_fact_consumers?]) ++ shared}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  defp fleet(opts), do: composition(opts, :fleet, FleetComposition)

  defp composition(opts, key, module) do
    case Keyword.fetch(opts, key) do
      {:ok, %{__struct__: ^module} = composition} -> composition
      :error -> module.from_application()
    end
  end
end
