defmodule Cadence.MissionRuntime.IngressJournal do
  @moduledoc """
  The data plane's boundary for the ingress journal's disk: the pressure thresholds the journal
  reclaims by, the emergency free-space floor, and the journal's streams on disk.

  The journal itself (entries, evidence, identity, the file system) is internal to the runtime.
  Control reads the disk through `volume/1` and reclaims stored streams through
  `reclaim_stored_stream/1`.
  """

  alias Cadence.MissionRuntime.Engine.{Cluster, SemanticSnapshotNotifier}
  alias Cadence.MissionRuntime.IngressJournal.FileSystem
  alias Cadence.MissionRuntime.IngressJournal.Volume
  alias Cadence.MissionRuntime.ProcessNamespace

  @doc "The disk thresholds in percent, and `emergency_free_bytes` (nil: no floor)."
  @spec thresholds() :: map()
  def thresholds, do: Volume.thresholds()

  @doc "Whether a reading is short enough of free space to count as an emergency (the floor)."
  @spec low_on_free?(map(), map()) :: boolean()
  def low_on_free?(reading, thresholds), do: Volume.low_on_free?(reading, thresholds)

  @doc "Whether downlink ingress is journaled to disk (DECISIONS #71 holds only when it is)."
  @spec enabled?() :: boolean()
  def enabled?, do: FileSystem.configured_policy().enabled?

  @doc "The mission's realized contacts with an ingress journal on disk (replay, #71)."
  @spec journaled_stream_ids(binary()) :: MapSet.t(binary())
  def journaled_stream_ids(mission_id) do
    policy = FileSystem.configured_policy()

    case {policy.enabled?, Keyword.get(policy.file_system_opts, :base_path)} do
      {true, base_path} when is_binary(base_path) ->
        base_path
        |> FileSystem.stored_streams()
        |> Enum.filter(&(&1.mission_id == mission_id))
        |> MapSet.new(& &1.realized_contact_id)

      _off ->
        MapSet.new()
    end
  end

  @doc """
  The disk the ingress journal lives on (ux U66): `{:ok, %{size_bytes, used_bytes, percent}}`,
  or `:unknown` when the journal is off or the disk can't be read (callers then don't act).
  """
  @spec volume(keyword()) :: {:ok, map()} | :unknown
  def volume(opts \\ []) do
    case journal_base_path() do
      nil -> :unknown
      base_path -> Volume.usage(base_path, opts)
    end
  end

  @doc "The mission's stored ingress journal streams on disk (reclaim, #71 follow-up)."
  @spec stored_streams(binary()) :: [map()]
  def stored_streams(mission_id) do
    case journal_base_path() do
      nil ->
        []

      base_path ->
        base_path
        |> FileSystem.stored_stream_directories()
        |> Enum.filter(&(&1.context.mission_id == mission_id))
    end
  end

  @doc "Whether any ingress journal of the contact is open (a runtime or a replay writes it)."
  @spec open?(binary(), binary()) :: boolean()
  # Cluster-wide (api-ops): a journal open on another node must keep its directory too.
  def open?(mission_id, realized_contact_id) do
    key = {:provider_ingress_journal, mission_id, realized_contact_id, :_, :_}
    Cluster.select(ProcessNamespace.default(), [{{key, :_, :_}, [], [true]}]) != []
  end

  @spec stored_stream_drain(map()) ::
          {:drained, non_neg_integer()} | {:not_drained, term(), non_neg_integer()}
  def stored_stream_drain(%{directory: directory, stream_id: stream_id}),
    do: FileSystem.stored_stream_drain(directory, stream_id)

  @spec reclaim_stored_stream(map()) :: :ok | {:error, term()}
  def reclaim_stored_stream(%{directory: directory} = stream) do
    case journal_base_path() do
      nil ->
        {:error, :ingress_journal_disabled}

      base_path ->
        with :ok <- FileSystem.reclaim_stored_stream(base_path, directory),
             do: release_stream(stream)
    end
  end

  # The stream's journal is gone: it can never be consumed again, so the partitions that processed
  # it forget what they keep per stream (#1078 E1b-2). Cluster-wide (`:pg`).
  defp release_stream(%{stream_id: stream_id}) when is_binary(stream_id),
    do: SemanticSnapshotNotifier.released(stream_id)

  defp release_stream(_stream), do: :ok

  defp journal_base_path do
    policy = FileSystem.configured_policy()

    case {policy.enabled?, Keyword.get(policy.file_system_opts, :base_path)} do
      {true, base_path} when is_binary(base_path) -> base_path
      _off -> nil
    end
  end
end
