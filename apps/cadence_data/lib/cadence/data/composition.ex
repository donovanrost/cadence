defmodule Cadence.Data.Composition do
  @moduledoc """
  What `Cadence.Data.Runtime.Supervisor` needs to start: the runtime's process namespace, the
  cluster setting, the session policy and the storage, archive, journal and profiler policies,
  already built and aligned with one another.

  `new!/1` builds the value without reading application configuration; `from_application/1`
  captures the production values from it, explicit options replacing captured ones. The event bus
  comes in as the `:event_bus` option (the Platform composition's), because every policy that
  announces facts names it.
  """

  alias Cadence.Data.IngressArchive
  alias Cadence.Data.IngressJournal.FileSystem, as: IngressJournal
  alias Cadence.Data.ProcessNamespace
  alias Cadence.Data.Protocol.RecordArchive
  alias Cadence.Data.Runtime.{IngressArchiveConsumer, Persistence}
  alias Cadence.Data.Telemetry.{CurrentValueStore, HistoryStore, Storage}

  @enforce_keys [
    :runtime_process_namespace,
    :current_value_store_policy,
    :telemetry_storage_policy,
    :history_store_policy,
    :ingress_archive_policy,
    :record_archive_policy,
    :runtime_persistence_policy,
    :ingress_archive_consumer_policy,
    :ingress_journal_policy,
    :profiler,
    :profiler_child_opts,
    :runtime_health_child_opts,
    :telemetry_fact_consumer_opts
  ]

  defstruct @enforce_keys ++ [:runtime_cluster, :uplink_session_policy]

  @type t :: %__MODULE__{}

  @doc """
  Builds the Data composition from explicit options, reading no configuration.

  Alternate roots should provide existing atoms for every registered process and unique backend
  addresses or storage paths in their explicit policies.
  """
  @spec new!(keyword()) :: t()
  def new!(opts \\ []) when is_list(opts) do
    event_bus = Keyword.get(opts, :event_bus, Cadence.Platform.EventBus)

    current_value_store_policy =
      Keyword.get_lazy(opts, :current_value_store_policy, fn ->
        opts
        |> Keyword.get(:current_value_store_config, [])
        |> CurrentValueStore.policy()
      end)

    telemetry_storage_policy =
      Keyword.get_lazy(opts, :telemetry_storage_policy, fn ->
        opts
        |> Keyword.get(:telemetry_storage_config, [])
        |> Storage.policy(
          current_value_store_policy: current_value_store_policy,
          event_bus: event_bus
        )
      end)
      |> Map.put(:current_value_store_policy, current_value_store_policy)
      |> Map.put(:event_bus, event_bus)

    history_store_policy =
      Keyword.get_lazy(opts, :history_store_policy, fn ->
        opts
        |> Keyword.get(:history_store_config, [])
        |> HistoryStore.policy(storage_policy: telemetry_storage_policy)
      end)
      |> Map.put(:storage_policy, telemetry_storage_policy)

    ingress_archive_policy =
      Keyword.get_lazy(opts, :ingress_archive_policy, fn ->
        opts
        |> Keyword.get(:ingress_archive_config, [])
        |> IngressArchive.policy()
      end)

    record_archive_policy =
      Keyword.get_lazy(opts, :record_archive_policy, fn ->
        opts
        |> Keyword.get(:record_archive_config, [])
        |> RecordArchive.policy()
      end)

    :ok =
      ensure_current_values_have_packet_records!(
        current_value_store_policy,
        record_archive_policy
      )

    runtime_persistence_policy =
      Keyword.get_lazy(opts, :runtime_persistence_policy, fn ->
        Persistence.policy(
          ingress_archive_policy,
          record_archive_policy,
          telemetry_storage_policy,
          event_bus: event_bus
        )
      end)
      |> Map.put(:ingress_archive, ingress_archive_policy)
      |> Map.put(:record_archive, record_archive_policy)
      |> Map.put(:telemetry_storage, telemetry_storage_policy)
      |> Map.put(:event_bus, event_bus)

    ingress_archive_consumer_policy =
      Keyword.get_lazy(opts, :ingress_archive_consumer_policy, fn ->
        IngressArchiveConsumer.policy(
          Keyword.get(opts, :ingress_archive_consumer_config, []),
          ingress_archive_policy
        )
      end)
      |> Map.put(:archive_policy, ingress_archive_policy)

    ingress_journal_policy =
      Keyword.get_lazy(opts, :ingress_journal_policy, fn ->
        opts
        |> Keyword.get(:ingress_journal_config, [])
        |> IngressJournal.policy()
      end)

    profiler_child_opts =
      opts
      |> Keyword.get(:profiler_child_opts, [])
      |> Keyword.put_new(:name, Cadence.Data.Telemetry.Profiler)
      |> Keyword.put(:ingress_archive_policy, ingress_archive_policy)
      |> Keyword.put(:record_archive_policy, record_archive_policy)

    runtime_health_child_opts =
      opts
      |> Keyword.get(:runtime_health_child_opts, [])
      |> Keyword.put_new(:name, Cadence.Data.Telemetry.RuntimeHealth)
      |> Keyword.put_new(:event_route, :default)

    %__MODULE__{
      runtime_process_namespace:
        Keyword.get_lazy(opts, :runtime_process_namespace, &ProcessNamespace.default/0),
      runtime_cluster: Keyword.get(opts, :runtime_cluster),
      uplink_session_policy:
        Keyword.get(
          opts,
          :uplink_session_policy,
          Cadence.Data.Runtime.Contracts.SessionQualification
        ),
      current_value_store_policy: current_value_store_policy,
      telemetry_storage_policy: telemetry_storage_policy,
      history_store_policy: history_store_policy,
      ingress_archive_policy: ingress_archive_policy,
      record_archive_policy: record_archive_policy,
      runtime_persistence_policy: runtime_persistence_policy,
      ingress_archive_consumer_policy: ingress_archive_consumer_policy,
      ingress_journal_policy: ingress_journal_policy,
      profiler: Keyword.get(opts, :profiler, Keyword.fetch!(profiler_child_opts, :name)),
      profiler_child_opts: profiler_child_opts,
      runtime_health_child_opts: runtime_health_child_opts,
      telemetry_fact_consumer_opts:
        opts
        |> Keyword.get(:telemetry_fact_consumer_opts, [])
        |> Keyword.put_new(:name, Cadence.Data.Telemetry.FactConsumer)
        |> Keyword.put(:event_bus, event_bus)
    }
  end

  @doc """
  Captures the production Data composition from application config. Explicit options replace
  captured values and are intended for tests and alternate roots.
  """
  @spec from_application(keyword()) :: t()
  def from_application(opts \\ []) when is_list(opts) do
    ingress_journal_policy =
      Keyword.get_lazy(opts, :ingress_journal_policy, fn ->
        opts
        |> Keyword.get(
          :ingress_journal_config,
          Application.get_env(:cadence_data, :ingress_journal, [])
        )
        |> IngressJournal.policy()
      end)

    [
      runtime_cluster: Application.get_env(:cadence_data, :runtime_cluster),
      uplink_session_policy:
        Application.get_env(
          :cadence_data,
          :uplink_session_policy,
          Cadence.Data.Runtime.Contracts.SessionQualification
        ),
      ingress_archive_config: Application.get_env(:cadence_data, :ingress_archive, []),
      record_archive_config: Application.get_env(:cadence_data, :protocol_record_archive, []),
      current_value_store_config:
        Application.get_env(:cadence_data, :telemetry_current_value_store, []),
      telemetry_storage_config: Application.get_env(:cadence_data, :telemetry_storage, []),
      history_store_config: Application.get_env(:cadence_data, :telemetry_history_store, []),
      ingress_archive_consumer_config:
        Application.get_env(:cadence_data, :ingress_archive_consumer, []),
      ingress_journal_policy: ingress_journal_policy
    ]
    |> Keyword.merge(opts)
    |> new!()
  end

  # Postgres latest values reference `protocol_packet_records`, which only the Postgres record
  # archive writes. Any other pairing fails every latest-value upsert at runtime with a
  # foreign-key violation (qa #36 gate), so refuse it at boot.
  defp ensure_current_values_have_packet_records!(
         %{backend: Cadence.Data.Telemetry.CurrentValueStore.Postgres},
         %{backend: backend}
       )
       when backend != Cadence.Data.Protocol.RecordArchive.Postgres do
    raise ArgumentError,
          "the Postgres telemetry current value store needs the Postgres protocol record " <>
            "archive (got #{inspect(backend)}): latest values reference protocol_packet_records. " <>
            "Use the ETS current value store, or set protocol_record_archive to " <>
            "Cadence.Data.Protocol.RecordArchive.Postgres."
  end

  defp ensure_current_values_have_packet_records!(_current_values, _record_archive), do: :ok
end
