defmodule Cadence.Data.Supervisor do
  @moduledoc """
  The Data application's tree: the node-wide processes Data owns, the runtime root
  (`Cadence.Data.Runtime.Supervisor`, which keeps its own composition and restart behaviour) and
  Data's retention rules.

  Start order is the order the processes had under `Cadence.Supervisor` (DEC-AD-2): the watermark
  coalescer first (it writes pending watermarks when it stops, so it must stop last among the
  store's users, #690), the semantic snapshot notifier before the runtime (journal consumers
  subscribe to the partitions' snapshot notices), the TCP connection-state supervisor, the runtime
  root, then the retention sweepers (one chunked sweeper per rule, #694) and the QuestDB
  observation retention job (#693), which runs only when that table is the store.
  """

  use Supervisor

  alias Cadence.Data.Composition
  alias Cadence.Data.Retention, as: DataRetention
  alias Cadence.Platform.Retention

  @retention_rules [
    Cadence.Data.Runtime.PartitionStreamKeys.Retention,
    Cadence.Data.IngressArchive.Retention,
    Cadence.Data.Telemetry.Storage.ObservationIdentityStates.Retention,
    Cadence.Data.SourceWatermarks.Retention,
    Cadence.Data.Protocol.RecordArchive.FileSystem.Retention,
    Cadence.Data.Protocol.RecordArchive.Quarantine.Retention,
    Cadence.Data.Protocol.RecordArchive.AnomalyRetention
  ]

  @doc """
  Starts the tree. Options: `:composition` (a `Cadence.Data.Composition`, default the production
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
      [
        # Node-wide, and after the repo: it writes pending watermarks when it stops (#690).
        Cadence.Data.Telemetry.Storage.WatermarkCoalescer,
        # Before the runtime: journal consumers subscribe to partitions' snapshot notices.
        Cadence.Data.Runtime.SemanticSnapshotNotifier,
        Cadence.Data.ProviderAdapters.TCPSocket.ConnectionStateSupervisor,
        {Cadence.Data.Runtime.Supervisor, composition: composition}
      ] ++ retention_children() ++ questdb_retention_children()

    Supervisor.init(children, strategy: :one_for_one)
  end

  # Retention for Data's tables and archives (#694). Platform's own rules start in the root's
  # one call with the same settings; `passed` is what Data decides and Platform follows.
  defp retention_children do
    Retention.children(@retention_rules, Retention.settings(), DataRetention.platform_settings())
  end

  # Retention for the QuestDB observation table (#693): only when that table is the store.
  defp questdb_retention_children do
    enabled? =
      :cadence_data
      |> Application.get_env(:telemetry_observation_retention, [])
      |> Keyword.get(:enabled?, false)

    writer = :cadence_data |> Application.get_env(:telemetry_storage, []) |> Keyword.get(:writer)

    if enabled? and writer == Cadence.Data.Telemetry.Storage.Writers.QuestDB,
      do: [Cadence.Data.Telemetry.Storage.QuestDB.RetentionJob],
      else: []
  end
end
