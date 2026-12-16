defmodule Cadence.MissionRuntime.Composition do
  @moduledoc """
  What `Cadence.MissionRuntime.Engine.Supervisor` needs to start: the runtime's process namespace, the
  cluster setting, the session policy and the archive, journal and profiler policies, and the
  runtime plug-ins' policies (`plugins`), already built and aligned with one another. A plug-in's
  policy is what its `compose/2` captured; `plugin_policy/2` reads one.

  `new!/1` builds the value without reading application configuration; `from_application/1`
  captures the production values from it, explicit options replacing captured ones. The event bus
  comes in as the `:event_bus` option (the Platform composition's), because every policy that
  announces facts names it.
  """

  alias Cadence.MissionRuntime.Engine.{IngressArchiveConsumer, Persistence, Plugins, Sinks}
  alias Cadence.MissionRuntime.IngressArchive
  alias Cadence.MissionRuntime.IngressJournal.FileSystem, as: IngressJournal
  alias Cadence.MissionRuntime.ProcessNamespace
  alias Cadence.MissionRuntime.Protocol.RecordArchive

  @enforce_keys [
    :runtime_process_namespace,
    :plugins,
    :ingress_archive_policy,
    :record_archive_policy,
    :runtime_persistence_policy,
    :ingress_archive_consumer_policy,
    :ingress_journal_policy,
    :profiler,
    :profiler_child_opts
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

    plugins =
      Plugins.compose_all(opts, %{
        event_bus: event_bus,
        ingress_archive_policy: ingress_archive_policy,
        record_archive_policy: record_archive_policy
      })

    sinks = Sinks.init_all(plugins)

    runtime_persistence_policy =
      Keyword.get_lazy(opts, :runtime_persistence_policy, fn ->
        Persistence.policy(ingress_archive_policy, record_archive_policy, sinks,
          event_bus: event_bus
        )
      end)
      |> Map.put(:ingress_archive, ingress_archive_policy)
      |> Map.put(:record_archive, record_archive_policy)
      |> Map.put(:sinks, sinks)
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
      |> Keyword.put_new(:name, Cadence.MissionRuntime.Ingress.Profiler)
      |> Keyword.put(:ingress_archive_policy, ingress_archive_policy)
      |> Keyword.put(:record_archive_policy, record_archive_policy)

    %__MODULE__{
      runtime_process_namespace:
        Keyword.get_lazy(opts, :runtime_process_namespace, &ProcessNamespace.default/0),
      runtime_cluster: Keyword.get(opts, :runtime_cluster),
      uplink_session_policy:
        Keyword.get(
          opts,
          :uplink_session_policy,
          Cadence.MissionRuntime.Engine.Contracts.SessionQualification
        ),
      plugins: plugins,
      ingress_archive_policy: ingress_archive_policy,
      record_archive_policy: record_archive_policy,
      runtime_persistence_policy: runtime_persistence_policy,
      ingress_archive_consumer_policy: ingress_archive_consumer_policy,
      ingress_journal_policy: ingress_journal_policy,
      profiler: Keyword.get(opts, :profiler, Keyword.fetch!(profiler_child_opts, :name)),
      profiler_child_opts: profiler_child_opts
    }
  end

  @doc "The policy a runtime plug-in captured when the runtime was composed (`%{}` if none)."
  @spec plugin_policy(t(), module()) :: map()
  def plugin_policy(%__MODULE__{plugins: plugins}, plugin) when is_atom(plugin) do
    Enum.find_value(plugins, %{}, fn
      {^plugin, policy} -> policy
      _other -> nil
    end)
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
          Cadence.MissionRuntime.Engine.Contracts.SessionQualification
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
end
