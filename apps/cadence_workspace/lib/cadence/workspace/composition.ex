defmodule Cadence.Workspace.Composition do
  @moduledoc """
  What `Cadence.Workspace.Supervisor` and `Cadence.Workspace.Dashboards.Supervisor` need to start: their
  names, the fact consumers' options, the dashboards' runtime composition and the mission-health
  sampler children.

  `new!/1` builds the value without reading application configuration; `from_application/1`
  captures the production values from it, explicit options replacing captured ones. The dashboards
  read telemetry through Data's stores, so the three telemetry policies come in as options
  (`:current_value_store_policy`, `:telemetry_storage_policy`, `:history_store_policy`), as does
  `:event_bus`; the root composition passes the ones it built. Without them the Data composition
  supplies its own.
  """

  alias Cadence.MissionRuntime.Composition, as: DataComposition
  alias Cadence.Telemetry.Storage, as: DataTelemetry
  alias Cadence.Workspace.Dashboards.{RuntimeCache, RuntimeComposition, SourceCircuitBreaker}
  alias Cadence.Workspace.MissionHealthSampler

  @enforce_keys [
    :projections_supervisor_name,
    :dashboards_supervisor_name,
    :event_bus,
    :dashboard_runtime_composition,
    :dashboard_runtime_fact_consumer_opts,
    :projections_runtime_fact_consumer_opts,
    :projections_domain_fact_consumer_opts,
    :mission_health_observability_children
  ]

  defstruct @enforce_keys

  @type t :: %__MODULE__{}

  @doc "Builds the Reads composition from explicit options, reading no configuration."
  @spec new!(keyword()) :: t()
  def new!(opts \\ []) when is_list(opts) do
    event_bus = Keyword.get(opts, :event_bus, Cadence.Platform.EventBus)
    {current_value_store_policy, telemetry_storage_policy, history_store_policy} = policies(opts)

    dashboard_runtime_composition =
      opts
      |> Keyword.get_lazy(:dashboard_runtime_composition, fn ->
        default_dashboard_runtime_composition(
          current_value_store_policy,
          telemetry_storage_policy,
          history_store_policy
        )
      end)
      |> align_dashboard_telemetry_policies(
        current_value_store_policy,
        telemetry_storage_policy,
        history_store_policy
      )
      |> align_dashboard_resource_names()

    %__MODULE__{
      projections_supervisor_name:
        Keyword.get(opts, :projections_supervisor_name, Cadence.Workspace.Supervisor),
      dashboards_supervisor_name:
        Keyword.get(opts, :dashboards_supervisor_name, Cadence.Workspace.Dashboards.Supervisor),
      event_bus: event_bus,
      dashboard_runtime_composition: dashboard_runtime_composition,
      dashboard_runtime_fact_consumer_opts:
        consumer_opts(
          opts,
          :dashboard_runtime_fact_consumer_opts,
          Cadence.Workspace.Dashboards.RuntimeFactConsumer,
          event_bus
        ),
      projections_runtime_fact_consumer_opts:
        consumer_opts(
          opts,
          :projections_runtime_fact_consumer_opts,
          Cadence.Workspace.FactConsumers.Runtime,
          event_bus
        ),
      projections_domain_fact_consumer_opts:
        consumer_opts(
          opts,
          :projections_domain_fact_consumer_opts,
          Cadence.Workspace.FactConsumers.Domain,
          event_bus
        ),
      mission_health_observability_children:
        Keyword.get(opts, :mission_health_observability_children, [])
    }
  end

  @doc """
  The options `Cadence.Workspace.Dashboards.Supervisor` starts from: its name, the dashboards'
  runtime composition, the event bus and the runtime fact consumer's options.
  """
  @spec dashboards_supervisor_opts(t()) :: keyword()
  def dashboards_supervisor_opts(%__MODULE__{} = composition) do
    [
      name: composition.dashboards_supervisor_name,
      runtime: composition.dashboard_runtime_composition,
      event_bus: composition.event_bus,
      fact_consumer_opts: composition.dashboard_runtime_fact_consumer_opts
    ]
  end

  @doc """
  Captures the production Reads composition from application config. Explicit options replace
  captured values and are intended for tests and alternate roots.
  """
  @spec from_application(keyword()) :: t()
  def from_application(opts \\ []) when is_list(opts) do
    dashboard_runtime_composition =
      Keyword.get_lazy(opts, :dashboard_runtime_composition, fn ->
        RuntimeComposition.from_application(
          runtime_cache_server: Keyword.get(opts, :dashboard_runtime_cache_server, RuntimeCache),
          source_circuit_breaker_server:
            Keyword.get(opts, :dashboard_source_circuit_breaker_server, SourceCircuitBreaker)
        )
      end)

    opts =
      if telemetry_policies?(opts),
        do: opts,
        else: Keyword.merge(data_policy_opts(DataComposition.from_application(opts)), opts)

    [
      dashboard_runtime_composition: dashboard_runtime_composition,
      mission_health_observability_children: configured_mission_health_children()
    ]
    |> Keyword.merge(opts)
    |> new!()
  end

  defp policies(opts) do
    opts =
      if telemetry_policies?(opts),
        do: opts,
        else: Keyword.merge(data_policy_opts(DataComposition.new!(opts)), opts)

    {Keyword.fetch!(opts, :current_value_store_policy),
     Keyword.fetch!(opts, :telemetry_storage_policy), Keyword.fetch!(opts, :history_store_policy)}
  end

  defp telemetry_policies?(opts) do
    Enum.all?(
      [:current_value_store_policy, :telemetry_storage_policy, :history_store_policy],
      &Keyword.has_key?(opts, &1)
    )
  end

  defp data_policy_opts(%DataComposition{} = data), do: DataTelemetry.composed_policies(data)

  defp default_dashboard_runtime_composition(
         current_value_store_policy,
         telemetry_storage_policy,
         history_store_policy
       ) do
    cache = RuntimeCache.client(RuntimeCache)

    RuntimeComposition.new!(
      runtime_cache_enabled?: true,
      runtime_cache: cache,
      runtime_invalidation_cache: cache,
      telemetry_current_value_store_policy: current_value_store_policy,
      telemetry_storage_policy: telemetry_storage_policy,
      telemetry_history_store_policy: history_store_policy
    )
  end

  defp align_dashboard_telemetry_policies(
         %RuntimeComposition{} = composition,
         current_value_store_policy,
         telemetry_storage_policy,
         history_store_policy
       ) do
    %{
      composition
      | telemetry_current_value_store_policy: current_value_store_policy,
        telemetry_storage_policy: telemetry_storage_policy,
        telemetry_history_store_policy: history_store_policy
    }
  end

  defp align_dashboard_resource_names(
         %RuntimeComposition{runtime_cache_enabled?: true, runtime_cache: %RuntimeCache{} = cache} =
           composition
       ) do
    cache_server = RuntimeCache.server(cache)
    validate_invalidation_cache!(composition.runtime_invalidation_cache, cache_server)

    composition
    |> Map.put(
      :runtime_cache_child_opts,
      Keyword.put(composition.runtime_cache_child_opts, :name, cache_server)
    )
    |> align_source_circuit_breaker_name()
  end

  defp align_dashboard_resource_names(%RuntimeComposition{runtime_cache_enabled?: true}) do
    raise ArgumentError,
          "dashboard runtime cache must be an explicit RuntimeCache client when enabled"
  end

  defp align_dashboard_resource_names(%RuntimeComposition{} = composition),
    do: align_source_circuit_breaker_name(composition)

  defp align_source_circuit_breaker_name(
         %RuntimeComposition{
           source_circuit_breaker_enabled?: true,
           source_circuit_breaker: server
         } = composition
       )
       when not is_nil(server) do
    Map.put(
      composition,
      :source_circuit_breaker_child_opts,
      Keyword.put(composition.source_circuit_breaker_child_opts, :name, server)
    )
  end

  defp align_source_circuit_breaker_name(%RuntimeComposition{
         source_circuit_breaker_enabled?: true
       }) do
    raise ArgumentError,
          "dashboard source circuit breaker must have an explicit server when enabled"
  end

  defp align_source_circuit_breaker_name(%RuntimeComposition{} = composition), do: composition

  defp validate_invalidation_cache!(false, _cache_server), do: :ok
  defp validate_invalidation_cache!(nil, _cache_server), do: :ok

  defp validate_invalidation_cache!(%RuntimeCache{} = cache, cache_server) do
    if RuntimeCache.server(cache) == cache_server do
      :ok
    else
      raise ArgumentError,
            "dashboard runtime invalidation cache must use the composed runtime cache server"
    end
  end

  defp validate_invalidation_cache!(other, cache_server) do
    if other == cache_server do
      :ok
    else
      raise ArgumentError,
            "dashboard runtime invalidation cache must use the composed runtime cache server"
    end
  end

  defp consumer_opts(opts, key, default_name, event_bus) do
    opts
    |> Keyword.get(key, [])
    |> Keyword.put_new(:name, default_name)
    |> Keyword.put(:event_bus, event_bus)
  end

  defp configured_mission_health_children do
    metrics_config = Application.get_env(:cadence_platform, :otel_metrics, [])

    if Keyword.get(metrics_config, :enabled, false) do
      [
        Supervisor.child_spec(
          {MissionHealthSampler,
           interval_ms: Keyword.get(metrics_config, :mission_health_interval_ms, 15_000),
           freshness_grace_seconds: Keyword.get(metrics_config, :freshness_grace_seconds, 30)},
          id: MissionHealthSampler
        )
      ]
    else
      []
    end
  end
end
