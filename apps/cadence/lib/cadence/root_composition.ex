defmodule Cadence.RootComposition do
  @moduledoc """
  The node's composition: one composition per area that owns processes, and the job handlers the
  apps declare.

  Each area owns its own composition value and its supervisor takes only that value:
  `platform` (`Cadence.Platform.Composition`), `mission_runtime` (`Cadence.MissionRuntime.Composition`),
  `fleet` (`Cadence.Fleet.Composition`), `data_connections` (`Cadence.DataConnections.Composition`),
  `ground_network` (`Cadence.GroundNetwork.Composition`), `contacts` (`Cadence.Contacts.Composition`),
  `commanding` (`Cadence.Control.CommandingSupervisor.Composition`) and `workspace` (`Cadence.Reads.Composition`).
  This module builds them in dependency order and passes what an area needs from the ones below:
  the event bus from Platform to all, the runtime's process namespace (and, to Contacts, its
  uplink session policy) from Mission runtime to Fleet and Contacts, Fleet's process namespace to
  Contacts, the telemetry policies from Mission runtime to Workspace. Only `Cadence.Application`
  (and the tests of this composition) use it; no area references it.

  `from_application/1` captures the production values from application config. Explicit options
  (the layers' own option names) replace captured values and are intended for tests and alternate
  roots, which should provide existing atoms for every registered process and unique backend
  addresses or storage paths.
  """

  alias Cadence.Contacts.Application, as: ContactsApplication
  alias Cadence.Contacts.Composition, as: ContactsComposition
  alias Cadence.Contacts.Supervisor, as: ContactsSupervisor
  alias Cadence.Control.CommandingSupervisor
  alias Cadence.Control.CommandingSupervisor.Composition, as: CommandingComposition
  alias Cadence.DataConnections.Composition, as: DataConnectionsComposition
  alias Cadence.DataConnections.Supervisor, as: DataConnectionsSupervisor
  alias Cadence.Fleet.Composition, as: FleetComposition
  alias Cadence.Fleet.MissionControl.Recovery
  alias Cadence.Fleet.Supervisor, as: FleetSupervisor
  alias Cadence.GroundNetwork.Composition, as: GroundNetworkComposition
  alias Cadence.GroundNetwork.Supervisor, as: GroundNetworkSupervisor
  alias Cadence.MissionRuntime.Composition, as: MissionRuntimeComposition
  alias Cadence.Platform.Composition, as: PlatformComposition
  alias Cadence.Platform.Jobs.Runner, as: JobRunner
  alias Cadence.Reads.Composition, as: WorkspaceComposition
  alias Cadence.Telemetry.Storage, as: DataTelemetry

  # The name of the root application's supervisor (`Cadence.Application`), which runs mission recovery.
  @root_supervisor Cadence.Supervisor

  # The apps that declare durable job handlers (`config <app>, :job_handlers`), in dependency
  # order. An extracted area app adds one entry.
  @job_handler_apps [
    :cadence_models,
    :cadence_data_connections,
    :cadence_ground_network,
    :cadence_contacts,
    :cadence_data,
    :cadence_control,
    :cadence_reads
  ]

  @fields [
    :platform,
    :mission_runtime,
    :fleet,
    :data_connections,
    :ground_network,
    :contacts,
    :commanding,
    :workspace
  ]

  @enforce_keys @fields
  defstruct @fields

  @type t :: %__MODULE__{
          platform: PlatformComposition.t(),
          mission_runtime: MissionRuntimeComposition.t(),
          fleet: FleetComposition.t(),
          data_connections: DataConnectionsComposition.t(),
          ground_network: GroundNetworkComposition.t(),
          contacts: ContactsComposition.t(),
          commanding: CommandingComposition.t(),
          workspace: WorkspaceComposition.t()
        }

  @doc """
  Builds the node composition without reading application configuration.
  """
  @spec new!(keyword()) :: t()
  def new!(opts \\ []) when is_list(opts), do: build(opts, &layer_new/2)

  @doc """
  Captures the production node composition from application config; explicit options replace
  captured values.
  """
  @spec from_application(keyword()) :: t()
  def from_application(opts \\ []) when is_list(opts), do: build(opts, &layer_from_application/2)

  @doc """
  The durable job handlers of the node, by job type. Each app that declares some does so under its
  own namespace (`config :cadence_models, :job_handlers`, and likewise for the others in
  `@job_handler_apps`); they are merged in dependency order. `Cadence.Platform.Jobs.Runner` routes
  by this map.
  """
  @spec job_handlers() :: %{optional(atom()) => JobRunner.handler()}
  def job_handlers do
    Enum.reduce(@job_handler_apps, %{}, fn app, handlers ->
      Map.merge(handlers, Application.get_env(app, :job_handlers, %{}))
    end)
  end

  @doc "The apps that declare job handlers, in the order `job_handlers/0` merges them."
  @spec job_handler_apps() :: [atom()]
  def job_handler_apps, do: @job_handler_apps

  @doc """
  What drain stops, in order: `{supervisor, child id}` pairs for `Supervisor.terminate_child/2`.
  Mission recovery stops first (it only starts missions; the root application's supervisor runs it),
  then each area's supervisor in reverse start order: Commanding, Contacts (the area's whole
  supervisor, under the application's), Ground network
  (the provider event ingestion, under the area's supervisor), Data connections (the probe
  scheduler, under the area's supervisor), then Fleet's mission supervisor. Reads and Platform are not
  drained, and the mission runtime drains after them (`Cadence.MissionRuntime.Engine.drain/1`).
  """
  @spec drain_order(t()) :: [{Supervisor.supervisor(), term()}]
  def drain_order(%__MODULE__{fleet: %FleetComposition{} = fleet}) do
    root = fleet.process_namespace.root_supervisor

    [
      {@root_supervisor, Recovery},
      {root, CommandingSupervisor},
      {ContactsApplication.supervisor_name(), ContactsSupervisor},
      {GroundNetworkSupervisor.name(), GroundNetworkSupervisor.ingestion_supervisor_id()},
      {DataConnectionsSupervisor.name(), DataConnectionsSupervisor.probe_scheduler_id()},
      {FleetSupervisor.name(), FleetSupervisor.mission_supervisor_id()}
    ]
  end

  @doc "A `Cadence.Platform.Jobs.Runner` over `job_handlers/0`, for a caller that runs jobs in-process."
  @spec job_runner() :: JobRunner.t()
  def job_runner, do: JobRunner.new(job_handlers())

  defp build(opts, builder) do
    platform = builder.(PlatformComposition, opts)
    event_bus_opts = Keyword.put(opts, :event_bus, platform.event_bus)

    mission_runtime = builder.(MissionRuntimeComposition, event_bus_opts)

    # What Mission runtime passes to the areas that run beside it.
    runtime_opts =
      Keyword.put(
        event_bus_opts,
        :runtime_process_namespace,
        mission_runtime.runtime_process_namespace
      )

    fleet = builder.(FleetComposition, runtime_opts)

    contacts =
      builder.(
        ContactsComposition,
        runtime_opts
        |> Keyword.put(:uplink_session_policy, mission_runtime.uplink_session_policy)
        |> Keyword.put(:mission_process_namespace, fleet.process_namespace)
      )

    workspace =
      builder.(
        WorkspaceComposition,
        Keyword.merge(event_bus_opts, DataTelemetry.composed_policies(mission_runtime))
      )

    %__MODULE__{
      platform: platform,
      mission_runtime: mission_runtime,
      fleet: fleet,
      data_connections: builder.(DataConnectionsComposition, event_bus_opts),
      ground_network: builder.(GroundNetworkComposition, event_bus_opts),
      contacts: contacts,
      commanding: builder.(CommandingComposition, event_bus_opts),
      workspace: workspace
    }
  end

  defp layer_new(layer, opts), do: layer.new!(opts)
  defp layer_from_application(layer, opts), do: layer.from_application(opts)
end
