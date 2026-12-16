defmodule Cadence.Control.Supervisor do
  @moduledoc """
  Control's root until the area apps own their roots: it starts the five area supervisors in
  dependency order, then Fleet's mission recovery, which comes after every area's processes.

  Start order: `FleetSupervisor` (the registry and mission supervisor), `DataConnectionsSupervisor`,
  `GroundNetworkSupervisor`, `ContactsSupervisor`, `CommandingSupervisor`, then
  `Cadence.Control.Missions.Recovery`. The drain stops them in the reverse order
  (`Cadence.RootComposition.drain_order/1`).

  Each area takes its own composition (`:fleet`, `:data_connections`, `:ground_network`,
  `:contacts`, `:commanding`); one that is not given is captured from application config, from the
  values the other areas already agree on. The root's name is Fleet's `root_supervisor`.

  Options: `:mission_runtime_opts` (what mission trees start with; the contact scheduler's come
  from the Contacts composition), `:start_mission_recovery?`, `:start_fact_consumers?` and
  `:start_shared_resources?` (each defaults to true).
  """

  use Supervisor

  alias Cadence.Control.CommandingSupervisor
  alias Cadence.Control.CommandingSupervisor.Composition, as: CommandingComposition
  alias Cadence.Control.ContactsSupervisor
  alias Cadence.Control.ContactsSupervisor.Composition, as: ContactsComposition
  alias Cadence.Control.DataConnectionsSupervisor
  alias Cadence.Control.DataConnectionsSupervisor.Composition, as: DataConnectionsComposition
  alias Cadence.Control.FleetSupervisor
  alias Cadence.Control.FleetSupervisor.Composition, as: FleetComposition
  alias Cadence.Control.GroundNetworkSupervisor
  alias Cadence.Control.GroundNetworkSupervisor.Composition, as: GroundNetworkComposition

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

  @doc "The child ids of the supervisors `init/1` starts, in start order."
  @spec area_supervisors() :: [module()]
  def area_supervisors do
    [
      FleetSupervisor,
      DataConnectionsSupervisor,
      GroundNetworkSupervisor,
      ContactsSupervisor,
      CommandingSupervisor
    ]
  end

  @impl true
  def init(opts) do
    fleet = fleet(opts)
    contacts = contacts(opts, fleet)
    shared = Keyword.take(opts, [:start_shared_resources?])

    mission_runtime_opts =
      opts
      |> Keyword.get(:mission_runtime_opts, [])
      |> Keyword.merge(ContactsComposition.mission_process_opts(contacts))

    children =
      [
        {FleetSupervisor, composition: fleet, mission_runtime_opts: mission_runtime_opts},
        {DataConnectionsSupervisor,
         [composition: composition(opts, :data_connections, DataConnectionsComposition)] ++
           shared},
        {GroundNetworkSupervisor,
         [composition: composition(opts, :ground_network, GroundNetworkComposition)] ++ shared},
        {ContactsSupervisor, [composition: contacts] ++ shared},
        {CommandingSupervisor,
         [composition: composition(opts, :commanding, CommandingComposition)] ++
           Keyword.take(opts, [:start_fact_consumers?]) ++ shared}
      ] ++ FleetSupervisor.recovery_children(fleet, opts)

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
