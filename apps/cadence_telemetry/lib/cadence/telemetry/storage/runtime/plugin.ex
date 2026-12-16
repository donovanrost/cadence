defmodule Cadence.Telemetry.Storage.Runtime.Plugin do
  @moduledoc """
  Telemetry's plug-in of the Mission runtime: the definition-bound telemetry handler family, the
  storage sink, and the processes and retention that go with the telemetry stores.

  `compose/2` captures telemetry's policies from the composition options (the keys a test
  passes: `:current_value_store_config`, `:telemetry_storage_config`, `:history_store_config` and
  their built `*_policy` forms, `:runtime_health_child_opts`, `:telemetry_fact_consumer_opts`)
  and the shared values. It refuses, at boot, the Postgres latest values over a record archive
  that is not Postgres.
  """

  @behaviour Cadence.MissionRuntime.Engine.Contracts.Plugin

  alias Cadence.Telemetry.Storage.{CurrentValueStore, HistoryStore, Storage}
  alias Cadence.Telemetry.Storage.Runtime.Handlers.DefinitionBoundTelemetryHandler
  alias Cadence.Telemetry.Storage.Runtime.OutputSink

  @impl true
  def families, do: %{definition_bound_telemetry: DefinitionBoundTelemetryHandler}

  @impl true
  def output_sinks, do: [OutputSink]

  @impl true
  def retention_rules, do: [Cadence.Telemetry.Storage.Storage.ObservationIdentityStates.Retention]

  # What `Composition.from_application/1` captures for this plug-in: the telemetry stores' own keys.
  @impl true
  def application_options do
    [
      current_value_store_config:
        Application.get_env(:cadence_telemetry, :telemetry_current_value_store, []),
      telemetry_storage_config: Application.get_env(:cadence_telemetry, :telemetry_storage, []),
      history_store_config: Application.get_env(:cadence_telemetry, :telemetry_history_store, [])
    ]
  end

  # The observation store's retention is the one the runtime's archives follow.
  @impl true
  def observation_days do
    :cadence_telemetry
    |> Application.get_env(:telemetry_observation_retention, [])
    |> Keyword.get(:retention_days)
  end

  @impl true
  def compose(opts, %{event_bus: event_bus, record_archive_policy: record_archive_policy}) do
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

    :ok =
      ensure_current_values_have_packet_records!(
        current_value_store_policy,
        record_archive_policy
      )

    %{
      current_value_store_policy: current_value_store_policy,
      telemetry_storage_policy: telemetry_storage_policy,
      history_store_policy: history_store_policy,
      runtime_health_child_opts:
        opts
        |> Keyword.get(:runtime_health_child_opts, [])
        |> Keyword.put_new(:name, Cadence.Telemetry.Storage.Runtime.Health)
        |> Keyword.put_new(:event_route, :default),
      telemetry_fact_consumer_opts:
        opts
        |> Keyword.get(:telemetry_fact_consumer_opts, [])
        |> Keyword.put_new(:name, Cadence.Telemetry.Storage.FactConsumer)
        |> Keyword.put(:event_bus, event_bus)
    }
  end

  # The in-memory health view of the runtime's schedulers and dispatchers, and the consumer that
  # keeps the latest-value projection in step with the observation identity selections (Z1r):
  # started before the archives.
  @impl true
  def children(:observers, policy) do
    [
      {Cadence.Telemetry.Storage.Runtime.Health, policy.runtime_health_child_opts},
      {Cadence.Telemetry.Storage.FactConsumer, policy.telemetry_fact_consumer_opts}
    ]
  end

  def children(:backends, policy) do
    [
      CurrentValueStore.child_spec(policy.current_value_store_policy),
      HistoryStore.child_spec(policy.history_store_policy),
      Storage.child_spec(policy.telemetry_storage_policy)
    ]
  end

  # Retention for the QuestDB observation table (#693): only when that table is the store.
  def children(:maintenance, _policy) do
    enabled? =
      :cadence_telemetry
      |> Application.get_env(:telemetry_observation_retention, [])
      |> Keyword.get(:enabled?, false)

    writer =
      :cadence_telemetry |> Application.get_env(:telemetry_storage, []) |> Keyword.get(:writer)

    if enabled? and writer == Cadence.Telemetry.Storage.Storage.Writers.QuestDB,
      do: [Cadence.Telemetry.Storage.Storage.QuestDB.RetentionJob],
      else: []
  end

  def children(_group, _policy), do: []

  # Postgres latest values reference `protocol_packet_records`, which only the Postgres record
  # archive writes. Any other pairing fails every latest-value upsert at runtime with a
  # foreign-key violation (qa #36 gate), so refuse it at boot.
  defp ensure_current_values_have_packet_records!(
         %{backend: Cadence.Telemetry.Storage.CurrentValueStore.Postgres},
         %{backend: backend}
       )
       when backend != Cadence.MissionRuntime.Protocol.RecordArchive.Postgres do
    raise ArgumentError,
          "the Postgres telemetry current value store needs the Postgres protocol record " <>
            "archive (got #{inspect(backend)}): latest values reference protocol_packet_records. " <>
            "Use the ETS current value store, or set protocol_record_archive to " <>
            "Cadence.MissionRuntime.Protocol.RecordArchive.Postgres."
  end

  defp ensure_current_values_have_packet_records!(_current_values, _record_archive), do: :ok
end
