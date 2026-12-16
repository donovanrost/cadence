defmodule Cadence.Control.Supervisor do
  @moduledoc """
  Control's root until the area apps own their roots: it starts the four area supervisors that are
  not yet apps, in dependency order.

  Fleet's registry and mission supervisor start before it, in the Fleet application
  (`Cadence.Fleet.Application`), and mission recovery starts after it, under the root application
  (`Cadence.Application`), so the order of the processes is unchanged: Fleet (the registry and
  mission supervisor), `DataConnectionsSupervisor`, `GroundNetworkSupervisor`,
  `ContactsSupervisor`, `CommandingSupervisor`, then `Cadence.Fleet.MissionControl.Recovery`. The
  drain stops them in the reverse order (`Cadence.RootComposition.drain_order/1`).

  Each area takes its own composition (`:fleet`, `:data_connections`, `:ground_network`,
  `:contacts`, `:commanding`); one that is not given is captured from application config, from the
  values the other areas already agree on. The root's name is Fleet's `root_supervisor`.

  Options: `:start_fact_consumers?` and `:start_shared_resources?` (each defaults to true).
  """

  use Supervisor

  alias Cadence.Control.CommandingSupervisor
  alias Cadence.Control.CommandingSupervisor.Composition, as: CommandingComposition
  alias Cadence.Control.ContactsSupervisor
  alias Cadence.Control.ContactsSupervisor.Composition, as: ContactsComposition
  alias Cadence.Control.DataConnectionsSupervisor
  alias Cadence.Control.DataConnectionsSupervisor.Composition, as: DataConnectionsComposition
  alias Cadence.Control.GroundNetworkSupervisor
  alias Cadence.Control.GroundNetworkSupervisor.Composition, as: GroundNetworkComposition
  alias Cadence.Fleet.Supervisor.Composition, as: FleetComposition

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
    fleet = fleet(opts)
    contacts = contacts(opts, fleet)
    shared = Keyword.take(opts, [:start_shared_resources?])

    children = [
      {DataConnectionsSupervisor,
       [composition: composition(opts, :data_connections, DataConnectionsComposition)] ++
         shared},
      {GroundNetworkSupervisor,
       [composition: composition(opts, :ground_network, GroundNetworkComposition)] ++ shared},
      {ContactsSupervisor, [composition: contacts] ++ shared},
      {CommandingSupervisor,
       [composition: composition(opts, :commanding, CommandingComposition)] ++
         Keyword.take(opts, [:start_fact_consumers?]) ++ shared}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  defp fleet(opts), do: composition(opts, :fleet, FleetComposition)

  defp contacts(opts, fleet) do
    case Keyword.fetch(opts, :contacts) do
      {:ok, %ContactsComposition{} = contacts} ->
        contacts

      :error ->
        ContactsComposition.from_application(
          mission_process_namespace: fleet.process_namespace,
          runtime_process_namespace: fleet.runtime_process_namespace
        )
    end
  end

  defp composition(opts, key, module) do
    case Keyword.fetch(opts, key) do
      {:ok, %{__struct__: ^module} = composition} -> composition
      :error -> module.from_application()
    end
  end
end
