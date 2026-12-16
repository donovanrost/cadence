defmodule Cadence.MissionRuntime.Supervisor do
  @moduledoc """
  The Mission runtime application's tree: the node-wide processes of the runtime and its plug-ins,
  the runtime root (`Cadence.MissionRuntime.Engine.Supervisor`, which keeps its own composition and
  restart behaviour) and the retention rules of the runtime and its plug-ins.

  Start order is the order the processes had under `Cadence.Supervisor` (DEC-AD-2): the plug-ins'
  node-wide processes first (the watermark coalescer writes pending watermarks when it stops, so
  it must stop last among the store's users, #690), the semantic snapshot notifier before the
  runtime (journal consumers subscribe to the partitions' snapshot notices), the TCP
  connection-state supervisor, the runtime root, then the retention sweepers (one chunked sweeper
  per rule, #694: the engine's and the plug-ins') and the plug-ins' maintenance jobs (the QuestDB
  observation retention job, #693).
  """

  use Supervisor

  alias Cadence.MissionRuntime.Composition
  alias Cadence.MissionRuntime.Engine.Plugins
  alias Cadence.MissionRuntime.Retention, as: DataRetention
  alias Cadence.Platform.Retention

  # The engine's own rules; the runtime plug-ins add theirs (`Plugins.retention_rules/0`).
  @retention_rules [
    Cadence.MissionRuntime.Engine.PartitionStreamKeys.Retention,
    Cadence.MissionRuntime.IngressArchive.Retention,
    Cadence.MissionRuntime.Protocol.RecordArchive.FileSystem.Retention,
    Cadence.MissionRuntime.Protocol.RecordArchive.Quarantine.Retention,
    Cadence.MissionRuntime.Protocol.RecordArchive.AnomalyRetention
  ]

  @doc """
  Starts the tree. Options: `:composition` (a `Cadence.MissionRuntime.Composition`, default the production
  value) and `:name` (default `#{inspect(__MODULE__)}`).
  """
  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @impl true
  def init(opts) do
    composition = Keyword.get_lazy(opts, :composition, &Composition.from_application/0)

    children =
      Plugins.children(:node, composition.plugins) ++
        [
          # Before the runtime: journal consumers subscribe to partitions' snapshot notices.
          Cadence.MissionRuntime.Engine.SemanticSnapshotNotifier,
          Cadence.MissionRuntime.ProviderAdapters.TCPSocket.ConnectionStateSupervisor,
          {Cadence.MissionRuntime.Engine.Supervisor, composition: composition}
        ] ++ retention_children() ++ Plugins.children(:maintenance, composition.plugins)

    Supervisor.init(children, strategy: :one_for_one)
  end

  # Retention for the runtime's tables and archives (#694). Platform's own rules start in the root's
  # one call with the same settings; `passed` is what the runtime decides and Platform follows.
  defp retention_children do
    Retention.children(
      @retention_rules ++ Plugins.retention_rules(),
      Retention.settings(),
      DataRetention.platform_settings()
    )
  end
end
