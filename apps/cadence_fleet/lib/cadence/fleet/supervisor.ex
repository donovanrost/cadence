defmodule Cadence.Fleet.Supervisor do
  @moduledoc """
  Fleet's processes: the registry every per-mission process of every area registers in and the
  dynamic supervisor that runs one mission control tree per mission
  (`Cadence.Fleet.MissionControl.MissionRuntime`).

  The mission supervisor starts each tree with the mission runtime options as `extra_arguments`:
  the options given (`:mission_runtime_opts`, where the registered mission processes find their
  own, `Cadence.Fleet.MissionControl.Contracts.MissionProcess`) plus the two namespaces.

  `recovery_children/2` is the child spec of `Cadence.Fleet.MissionControl.Recovery`, which restarts
  the missions with an active generation. The root starts it after every area's processes, so a
  recovered mission finds its schedulers, consumers and dispatcher already running.
  """

  use Supervisor

  alias Cadence.Fleet.Composition
  alias Cadence.Fleet.MissionControl.Recovery

  # The child id of the mission supervisor, which drain stops (`Cadence.RootComposition.drain_order/1`).
  @mission_supervisor_id :mission_supervisor

  @doc "The name the application's supervisor registers under."
  @spec name() :: atom()
  def name, do: __MODULE__

  @doc "The child id of the mission supervisor under this supervisor."
  @spec mission_supervisor_id() :: atom()
  def mission_supervisor_id, do: @mission_supervisor_id

  @doc """
  The mission runtime options the application starts mission trees with: `config :cadence_fleet,
  :mission_control, mission_runtime_opts: [...]` (empty in production, where each registered
  mission process reads its own area's settings).
  """
  @spec mission_runtime_opts() :: keyword()
  def mission_runtime_opts do
    :cadence_fleet
    |> Application.get_env(:mission_control, [])
    |> Keyword.get(:mission_runtime_opts, [])
  end

  @doc """
  Starts the tree. Options: `:composition` (a `Cadence.Fleet.Composition`),
  `:mission_runtime_opts` and `:name` (default the composition's `process_namespace.root_supervisor`,
  `#{inspect(__MODULE__)}` for the default namespace; `nil` starts it unnamed).
  """
  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts) do
    default_name = Keyword.fetch!(opts, :composition).process_namespace.root_supervisor

    case Keyword.get(opts, :name, default_name) do
      nil -> Supervisor.start_link(__MODULE__, opts)
      name -> Supervisor.start_link(__MODULE__, opts, name: name)
    end
  end

  @impl true
  def init(opts) do
    %Composition{} = composition = Keyword.fetch!(opts, :composition)
    process_namespace = composition.process_namespace

    mission_runtime_opts =
      opts
      |> Keyword.get(:mission_runtime_opts, [])
      |> Keyword.put(:process_namespace, process_namespace)
      |> Keyword.put(:runtime_process_namespace, composition.runtime_process_namespace)

    children = [
      {Registry, keys: :unique, name: process_namespace.registry},
      Supervisor.child_spec(
        {DynamicSupervisor,
         strategy: :one_for_one,
         name: process_namespace.mission_supervisor,
         extra_arguments: [mission_runtime_opts]},
        id: @mission_supervisor_id
      )
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  @doc "The child spec of the mission recovery process, for the root to start after every area."
  @spec recovery_children(Composition.t(), keyword()) :: [Supervisor.child_spec() | tuple()]
  def recovery_children(%Composition{} = composition, opts \\ []) do
    if Keyword.get(opts, :start_mission_recovery?, true) do
      [
        {Recovery,
         name: composition.process_namespace.mission_recovery,
         process_namespace: composition.process_namespace}
      ]
    else
      []
    end
  end
end
