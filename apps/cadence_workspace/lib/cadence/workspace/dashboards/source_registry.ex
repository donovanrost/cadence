defmodule Cadence.Workspace.Dashboards.SourceRegistry do
  @moduledoc """
  Dispatches planned dashboard source requests to logical source adapters.

  This is intentionally small until source bindings and data-source registry
  records exist. The engine depends on this dispatcher, not concrete adapters.
  """

  alias Cadence.Boundary.Modules

  alias Cadence.Contribution.Dashboards.{DataLinks, Frame, PlannedSourceRequest}

  alias Cadence.Workspace.Dashboards.{
    DataSourceRegistry,
    ResolvedSourceBinding,
    ResolveWarning,
    RuntimeCacheKey,
    SourceActions,
    SourceExecutionPolicy,
    SourceFacts,
    SourceResult
  }

  alias Cadence.DataConnections.SourceState.Contracts.SourceCapabilities

  alias Cadence.DataConnections.SourceHealth, as: SourceHealth

  alias Cadence.DataConnections.SourceWatermarks, as: SourceWatermarks
  alias Cadence.DataConnections.SourceWatermarks.Contracts.SourceWatermarkStatus

  alias Cadence.Workspace.Dashboards.SourceRegistry.{
    AdapterOptions,
    AdapterSelection,
    CapabilityPosture,
    ContractValidation,
    ExecutionMonitoring,
    FactsAggregation,
    HealthMerge,
    Provenance,
    SampleInspection,
    SegmentResultMerge,
    SourceHealthLookup,
    SourceIdentity,
    WatermarkMerge
  }

  alias Cadence.DataConnections.DataSourceViews

  @type adapter :: module()
  @type adapter_map :: %{optional(atom()) => adapter()}
  @type capability_context :: %{
          capabilities: SourceCapabilities.t(),
          provenance: map()
        }

  @doc "Inspects a selection using the exact binding already admitted for its planned request."
  defdelegate inspect_sample(request, resolved_binding, selection, opts \\ []),
    to: SampleInspection,
    as: :fetch

  @doc "Inspects a selection across the exact binding segments retained from its query."
  defdelegate inspect_samples(request, resolved_bindings, selection, opts \\ []),
    to: SampleInspection,
    as: :fetch_many

  @spec capability_fingerprint(keyword()) :: binary()
  def capability_fingerprint(opts \\ []) when is_list(opts) do
    "source-capabilities:" <>
      RuntimeCacheKey.fingerprint(%{
        logical_capabilities: logical_capabilities(opts),
        registry_data: registry_data_for_fingerprint(opts)
      })
  end

  @spec capabilities(atom() | PlannedSourceRequest.t(), keyword()) ::
          SourceCapabilities.t()
          | nil
          | {:ok, SourceCapabilities.t()}
          | {:error, ResolveWarning.t()}
  def capabilities(logical_source_or_request, opts \\ [])

  def capabilities(logical_source, opts) when is_atom(logical_source) and is_list(opts) do
    with {:ok, adapter} <- AdapterSelection.for_logical_source(logical_source, opts),
         {:module, ^adapter} <- Code.ensure_loaded(adapter),
         true <- Modules.exports?(adapter, :capabilities, 0) do
      adapter.capabilities()
      |> SourceCapabilities.normalize()
      |> ContractValidation.capabilities!(opts)
    else
      _other -> nil
    end
  end

  def capabilities(%PlannedSourceRequest{} = request, opts) when is_list(opts) do
    request = ContractValidation.planned_request!(request, opts)

    with {:ok, %{capabilities: %SourceCapabilities{} = capabilities}} <-
           capability_context(request, opts) do
      {:ok, capabilities}
    end
  end

  @spec capability_context(PlannedSourceRequest.t(), keyword()) ::
          {:ok, capability_context()} | {:error, ResolveWarning.t()}
  def capability_context(%PlannedSourceRequest{} = request, opts \\ []) when is_list(opts) do
    request = ContractValidation.planned_request!(request, opts)

    if segmentable_source_request?(request, opts) do
      segmented_capability_context(request, opts)
    else
      single_capability_context(request, opts)
    end
  end

  defp single_capability_context(%PlannedSourceRequest{} = request, opts) do
    with {:ok, resolved_binding} <- DataSourceRegistry.resolve(request, opts) do
      resolved_binding_capability_context(request, resolved_binding, opts)
    end
  end

  defp segmented_capability_context(%PlannedSourceRequest{} = request, opts) do
    with {:ok, resolved_bindings} <- DataSourceRegistry.resolve_segments(request, opts),
         {:ok, segment_contexts} <-
           resolved_bindings_capability_contexts(request, resolved_bindings, opts) do
      [first_context | _rest] = segment_contexts
      capabilities = merge_segment_capabilities(Enum.map(segment_contexts, & &1.capabilities))
      adapter = first_context.adapter

      {:ok,
       %{
         capabilities: capabilities,
         provenance:
           segmented_capability_provenance(request, resolved_bindings, adapter, capabilities)
       }}
    end
  end

  defp resolved_bindings_capability_contexts(%PlannedSourceRequest{} = request, bindings, opts) do
    bindings
    |> Enum.reduce_while({:ok, []}, fn resolved_binding, {:ok, contexts} ->
      case resolved_binding_capability_context(request, resolved_binding, opts) do
        {:ok, context} -> {:cont, {:ok, contexts ++ [context]}}
        {:error, warning} -> {:halt, {:error, warning}}
      end
    end)
  end

  defp resolved_binding_capability_context(
         %PlannedSourceRequest{} = request,
         resolved_binding,
         opts
       ) do
    with {:ok, adapter} <- AdapterSelection.for_binding(resolved_binding, opts),
         {:ok, adapter_capabilities} <- adapter_capabilities(adapter, request, opts) do
      capabilities =
        SourceCapabilities.with_data_source_capabilities(
          adapter_capabilities,
          resolved_binding.data_source
        )
        |> SourceCapabilities.normalize()
        |> ContractValidation.capabilities!(opts)

      {:ok,
       %{
         adapter: adapter,
         capabilities: capabilities,
         provenance: capability_provenance(request, resolved_binding, adapter, capabilities)
       }}
    else
      {:error, %ResolveWarning{} = warning} -> {:error, warning}
      :error -> {:error, unsupported_adapter_warning(request)}
    end
  end

  defp capability_provenance(
         %PlannedSourceRequest{} = request,
         resolved_binding,
         adapter,
         %SourceCapabilities{} = capabilities
       ) do
    binding = resolved_binding.binding
    data_source = resolved_binding.data_source

    provenance =
      %{
        logical_source: request.logical_source,
        binding_id: Map.get(binding, :binding_id),
        data_source_id: Map.get(data_source, :data_source_id),
        realm: resolved_binding.realm,
        dataset: resolved_binding.dataset,
        source_binding_version: Map.get(binding, :binding_version),
        source_binding_event_id: Map.get(binding, :current_event_id),
        source_binding_interval: Provenance.interval(resolved_binding),
        source_selection: Provenance.selection(resolved_binding),
        adapter: adapter,
        supported_sampling: capabilities.supported_sampling,
        supported_products: capabilities.supported_products,
        annotation_products: capabilities.annotation_products,
        supported_time_axes: capabilities.supported_time_axes,
        supported_value_types: capabilities.supported_value_types,
        supported_shapes: capabilities.supported_shapes,
        supports_watermarks?: capabilities.supports_watermarks?,
        completeness: capabilities.completeness,
        capability_posture: CapabilityPosture.build(request, capabilities),
        data_source_capabilities:
          get_in(capabilities.metadata, [:data_source_capabilities]) || %{}
      }
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)
      |> Map.new()

    Map.put(
      provenance,
      :capability_fingerprint,
      "source-capability:" <> RuntimeCacheKey.fingerprint(provenance)
    )
  end

  defp segmented_capability_provenance(
         %PlannedSourceRequest{} = request,
         resolved_bindings,
         adapter,
         %SourceCapabilities{} = capabilities
       ) do
    segments = Enum.map(resolved_bindings, &Provenance.segment/1)

    provenance =
      %{
        logical_source: request.logical_source,
        segmented_source_bindings?: true,
        source_binding_segment_count: length(segments),
        source_binding_segments: segments,
        source_selections:
          resolved_bindings
          |> Enum.map(&Provenance.selection/1)
          |> Enum.reject(&is_nil/1),
        adapter: adapter,
        supported_sampling: capabilities.supported_sampling,
        supported_products: capabilities.supported_products,
        supported_time_axes: capabilities.supported_time_axes,
        supported_value_types: capabilities.supported_value_types,
        supported_shapes: capabilities.supported_shapes,
        supports_watermarks?: capabilities.supports_watermarks?,
        completeness: capabilities.completeness,
        capability_posture: CapabilityPosture.build(request, capabilities),
        segment_data_source_capabilities:
          get_in(capabilities.metadata, [:segment_data_source_capabilities]) || []
      }
      |> Enum.reject(fn {_key, value} -> value in [nil, []] end)
      |> Map.new()

    Map.put(
      provenance,
      :capability_fingerprint,
      "source-capability:" <> RuntimeCacheKey.fingerprint(provenance)
    )
  end

  defp logical_capabilities(opts) do
    opts
    |> logical_sources_for_fingerprint()
    |> Map.new(fn logical_source ->
      {logical_source, capabilities(logical_source, opts)}
    end)
  end

  defp logical_sources_for_fingerprint(opts) do
    adapter_sources =
      opts
      |> Keyword.get(:adapters, %{})
      |> Map.keys()

    binding_sources =
      opts
      |> Keyword.get(:data_bindings, default_data_bindings_for_fingerprint())
      |> Enum.map(&Map.get(&1, :logical_source))
      |> Enum.reject(&is_nil/1)

    AdapterSelection.logical_sources()
    |> Kernel.++(adapter_sources)
    |> Kernel.++(binding_sources)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp registry_data_for_fingerprint(opts) do
    %{
      data_sources: Keyword.get(opts, :data_sources, default_data_sources_for_fingerprint()),
      data_bindings: Keyword.get(opts, :data_bindings, default_data_bindings_for_fingerprint()),
      adapters: Keyword.get(opts, :adapters, %{})
    }
  end

  defp default_data_sources_for_fingerprint do
    [
      DataSourceViews.default_managed_data_source(),
      DataSourceViews.default_limits_data_source(),
      DataSourceViews.default_operational_observables_data_source(),
      DataSourceViews.default_events_data_source()
    ]
  end

  defp default_data_bindings_for_fingerprint do
    [
      DataSourceViews.default_flight_telemetry_binding(),
      DataSourceViews.default_flight_limits_binding(),
      DataSourceViews.default_flight_operational_observables_binding(),
      DataSourceViews.default_flight_events_binding()
    ]
  end

  @spec resolve(PlannedSourceRequest.t(), keyword()) :: SourceResult.t()
  def resolve(%PlannedSourceRequest{} = request, opts \\ []) when is_list(opts) do
    request = ContractValidation.planned_request!(request, opts)

    if segmentable_source_request?(request, opts) do
      resolve_segmented_or_single_source(request, opts)
    else
      resolve_single_source(request, opts)
    end
  end

  defp resolve_single_source(%PlannedSourceRequest{} = request, opts) do
    case DataSourceRegistry.resolve(request, opts) do
      {:ok, resolved_binding} -> resolve_bound_source(request, resolved_binding, opts)
      {:error, warning} -> source_error(request, warning)
    end
  end

  defp resolve_segmented_or_single_source(%PlannedSourceRequest{} = request, opts) do
    case DataSourceRegistry.resolve_segments(request, opts) do
      {:ok, [resolved_binding]} ->
        resolve_bound_source(request, resolved_binding, opts)

      {:ok, resolved_bindings} ->
        resolve_segmented_source(request, resolved_bindings, opts)

      {:error, warning} ->
        source_error(request, warning)
    end
  end

  @spec unavailable(PlannedSourceRequest.t(), term(), keyword()) :: SourceResult.t()
  def unavailable(%PlannedSourceRequest{} = request, reason, opts \\ []) when is_list(opts) do
    request = ContractValidation.planned_request!(request, opts)

    case DataSourceRegistry.resolve(request, opts) do
      {:ok, resolved_binding} ->
        source_policy = SourceExecutionPolicy.resolve(request, resolved_binding, opts)
        reason = ExecutionMonitoring.failure_reason(reason, resolved_binding)
        result = source_unavailable(request, resolved_binding, reason)

        ExecutionMonitoring.record_result(
          request,
          resolved_binding,
          result,
          source_policy,
          opts
        )

        result

      {:error, warning} ->
        source_error(request, warning)
    end
  end

  @spec facts(PlannedSourceRequest.t(), keyword()) ::
          {:ok, SourceFacts.t()} | {:error, ResolveWarning.t()}
  def facts(%PlannedSourceRequest{} = request, opts \\ []) when is_list(opts) do
    request = ContractValidation.planned_request!(request, opts)

    if segmentable_source_request?(request, opts) do
      segmented_or_single_facts(request, opts)
    else
      single_facts(request, opts)
    end
  end

  defp single_facts(%PlannedSourceRequest{} = request, opts) do
    with {:ok, resolved_binding} <- DataSourceRegistry.resolve(request, opts) do
      facts_for_resolved_binding(request, resolved_binding, opts)
    end
  end

  defp segmented_or_single_facts(%PlannedSourceRequest{} = request, opts) do
    case DataSourceRegistry.resolve_segments(request, opts) do
      {:ok, [resolved_binding]} ->
        segment_request = source_binding_segment_request(request, resolved_binding)
        facts_for_resolved_binding(segment_request, resolved_binding, opts)

      {:ok, resolved_bindings} ->
        segmented_facts(request, resolved_bindings, opts)

      {:error, %ResolveWarning{} = warning} ->
        {:error, warning}
    end
  end

  defp segmented_facts(%PlannedSourceRequest{} = request, resolved_bindings, opts) do
    resolved_bindings
    |> Enum.reduce_while({:ok, []}, fn resolved_binding, {:ok, segment_facts} ->
      segment_request = source_binding_segment_request(request, resolved_binding)

      case facts_for_resolved_binding(segment_request, resolved_binding, opts) do
        {:ok, %SourceFacts{} = facts} ->
          {:cont, {:ok, segment_facts ++ [{resolved_binding, facts}]}}

        {:error, %ResolveWarning{} = warning} ->
          {:halt, {:error, warning}}
      end
    end)
    |> case do
      {:ok, segment_facts} ->
        {:ok, FactsAggregation.merge(request, segment_facts, &Provenance.segment/1)}

      {:error, warning} ->
        {:error, warning}
    end
  end

  defp facts_for_resolved_binding(
         %PlannedSourceRequest{} = request,
         resolved_binding,
         opts
       ) do
    status = durable_watermark_status(request, resolved_binding, opts)

    with {:ok, adapter} <- AdapterSelection.for_binding(resolved_binding, opts),
         {:ok, facts} <-
           adapter_facts(adapter, request, resolved_binding, adapter_read_opts(opts, status)),
         {:ok, %{provenance: capability_provenance}} <-
           resolved_binding_capability_context(request, resolved_binding, opts) do
      {:ok,
       facts
       |> merge_persisted_source_watermark(request, status)
       |> merge_persisted_source_health(request, resolved_binding, opts)
       |> Provenance.put_facts(resolved_binding, capability_provenance)
       |> ContractValidation.facts!(opts)}
    else
      {:error, %ResolveWarning{} = warning} -> {:error, warning}
      :error -> {:error, unsupported_adapter_warning(request)}
    end
  end

  @spec execution_policy(PlannedSourceRequest.t(), keyword()) :: SourceExecutionPolicy.t()
  def execution_policy(%PlannedSourceRequest{} = request, opts \\ []) when is_list(opts) do
    case DataSourceRegistry.resolve(request, opts) do
      {:ok, resolved_binding} -> SourceExecutionPolicy.resolve(request, resolved_binding, opts)
      {:error, _warning} -> SourceExecutionPolicy.resolve(opts)
    end
  end

  defp adapter_capabilities(adapter, %PlannedSourceRequest{} = request, opts) do
    with {:module, ^adapter} <- Code.ensure_loaded(adapter),
         true <- Modules.exports?(adapter, :capabilities, 0) do
      case SourceCapabilities.normalize(adapter.capabilities()) do
        %SourceCapabilities{} = capabilities ->
          {:ok, ContractValidation.capabilities!(capabilities, opts)}

        _other ->
          {:error, unsupported_adapter_warning(request)}
      end
    else
      _other -> {:error, unsupported_adapter_warning(request)}
    end
  end

  defp adapter_facts(adapter, %PlannedSourceRequest{} = request, resolved_binding, opts) do
    with {:module, ^adapter} <- Code.ensure_loaded(adapter),
         true <- Modules.exports?(adapter, :facts, 2),
         {:ok, adapter_opts} <- adapter_opts(request, resolved_binding, opts) do
      request
      |> adapter.facts(adapter_opts)
      |> normalize_adapter_facts_result(request, resolved_binding, opts)
    else
      {:error, reason} -> {:error, source_unavailable_warning(request, resolved_binding, reason)}
      _other -> {:error, unsupported_adapter_warning(request, resolved_binding)}
    end
  end

  defp normalize_adapter_facts_result({:ok, facts}, request, resolved_binding, opts) do
    case SourceFacts.normalize(facts) do
      %SourceFacts{} = normalized_facts ->
        {:ok, ContractValidation.facts!(normalized_facts, opts)}

      _other ->
        {:error, unsupported_adapter_warning(request, resolved_binding)}
    end
  end

  defp normalize_adapter_facts_result(
         {:error, %ResolveWarning{} = warning},
         _request,
         _binding,
         _opts
       ),
       do: {:error, warning}

  defp normalize_adapter_facts_result(_other, request, resolved_binding, _opts),
    do: {:error, unsupported_adapter_warning(request, resolved_binding)}

  defp merge_persisted_source_health(
         %SourceFacts{} = facts,
         %PlannedSourceRequest{} = request,
         resolved_binding,
         opts
       ) do
    if SourceHealth.enabled?(opts) do
      case SourceHealthLookup.fetch(request, resolved_binding, opts) do
        {:ok, status} ->
          classification =
            SourceHealth.classify_status(status, resolved_binding.data_source, opts)

          interval = SourceHealthLookup.interval(request, resolved_binding, status, opts)

          HealthMerge.merge_facts(facts, classification, interval)

        {:error, :source_health_status_not_found} ->
          classification =
            SourceHealth.classify_status(nil, resolved_binding.data_source, opts)

          HealthMerge.merge_facts(facts, classification, nil)
      end
    else
      facts
    end
  end

  # The durable source watermark, when the ingest keeps one: it replaces what the adapter reads, so
  # the adapter is told not to scan the store for one (`:durable_watermark?`).
  defp durable_watermark_status(request, resolved_binding, opts) do
    with true <- SourceWatermarks.enabled?(opts),
         {:ok, status} <-
           DataSourceViews.fetch_source_watermark_for_identity(
             SourceIdentity.from(request, resolved_binding)
           ) do
      status
    else
      _none -> nil
    end
  end

  defp adapter_read_opts(opts, %SourceWatermarkStatus{confidence: confidence})
       when confidence in [:authoritative, :best_effort],
       do: Keyword.put(opts, :durable_watermark?, true)

  defp adapter_read_opts(opts, _status), do: opts

  defp merge_persisted_source_watermark(%SourceFacts{} = facts, _request, nil), do: facts

  defp merge_persisted_source_watermark(
         %SourceFacts{} = facts,
         %PlannedSourceRequest{} = request,
         %SourceWatermarkStatus{} = status
       ),
       do: WatermarkMerge.merge_facts(facts, status, request)

  defp merge_segment_capabilities([%SourceCapabilities{} = first | _rest] = capabilities) do
    SourceCapabilities.new(%{
      first
      | supported_sampling: intersect_capability_values(capabilities, :supported_sampling),
        supported_products: intersect_capability_values(capabilities, :supported_products),
        supported_time_axes: intersect_capability_values(capabilities, :supported_time_axes),
        supported_value_types: intersect_capability_values(capabilities, :supported_value_types),
        supported_shapes: intersect_capability_values(capabilities, :supported_shapes),
        supports_watermarks?: Enum.all?(capabilities, & &1.supports_watermarks?),
        completeness: aggregate_capability_completeness(capabilities),
        metadata:
          first.metadata
          |> Map.put(
            :segment_data_source_capabilities,
            Enum.map(capabilities, &get_in(&1.metadata, [:data_source_capabilities]))
          )
    })
  end

  defp intersect_capability_values([%SourceCapabilities{} = first | rest], key) do
    Enum.reduce(rest, Map.fetch!(first, key), fn capabilities, acc ->
      Enum.filter(acc, &(&1 in Map.fetch!(capabilities, key)))
    end)
  end

  defp aggregate_capability_completeness(capabilities) do
    completeness = Enum.map(capabilities, & &1.completeness)

    cond do
      :unknown in completeness -> :unknown
      :partial in completeness -> :partial
      true -> :known
    end
  end

  defp adapter_opts(%PlannedSourceRequest{} = request, resolved_binding, opts) do
    capabilities =
      case resolved_binding_capability_context(request, resolved_binding, opts) do
        {:ok, %{capabilities: %SourceCapabilities{} = capabilities}} ->
          capabilities

        _other ->
          nil
      end

    AdapterOptions.build(request, resolved_binding, opts, capabilities)
  end

  defp source_error(%PlannedSourceRequest{} = request, %ResolveWarning{} = warning) do
    SourceResult.new(%{
      request_id: request.request_id,
      warnings: [warning],
      meta: %{
        logical_source: request.logical_source,
        returned_frame_count: 0,
        degraded?: true
      }
    })
  end

  defp unsupported_adapter(%PlannedSourceRequest{} = request, resolved_binding) do
    source_error(
      request,
      unsupported_adapter_warning(request, resolved_binding)
    )
  end

  defp unsupported_adapter_warning(%PlannedSourceRequest{} = request) do
    %ResolveWarning{
      code: :unsupported_source_adapter,
      severity: :error,
      scope: :dashboard,
      message: "Source binding resolved to a data source without a dashboard adapter",
      details:
        %{
          source_request_id: request.request_id,
          logical_source: request.logical_source
        }
        |> SourceActions.put_source_request_context(request)
        |> SourceActions.put_source_warning_actions(),
      links: DataLinks.request_observable_links(request, source: :warning)
    }
  end

  defp unsupported_adapter_warning(%PlannedSourceRequest{} = request, resolved_binding) do
    %ResolveWarning{
      code: :unsupported_source_adapter,
      severity: :error,
      scope: :dashboard,
      message: "Source binding resolved to a data source without a dashboard adapter",
      details: Provenance.details(request, resolved_binding),
      links: DataLinks.request_observable_links(request, source: :warning)
    }
  end

  defp segmentable_source_request?(%PlannedSourceRequest{} = request, opts) do
    not is_nil(source_binding_range(opts)) and request.logical_source == :telemetry and
      sampling_mode(request) in [:raw_series, :bounded_history, :bounded_raw_series]
  end

  defp resolve_segmented_source(
         %PlannedSourceRequest{} = request,
         resolved_bindings,
         opts
       ) do
    segment_results =
      Enum.map(resolved_bindings, fn resolved_binding ->
        segment_request = source_binding_segment_request(request, resolved_binding)
        {resolved_binding, resolve_bound_source(segment_request, resolved_binding, opts)}
      end)

    case SegmentResultMerge.merge(
           request,
           segment_results,
           &Provenance.segment/1
         ) do
      {:ok, %SourceResult{} = result} ->
        result

      {:error, warning} ->
        source_error(request, warning)
    end
  end

  defp source_binding_segment_request(
         %PlannedSourceRequest{} = request,
         %ResolvedSourceBinding{} = resolved_binding
       ) do
    %PlannedSourceRequest{
      request
      | time_context:
          put_time_context_bounds(
            request.time_context,
            resolved_binding.segment_from,
            resolved_binding.segment_to
          ),
        metadata:
          request.metadata
          |> ensure_map()
          |> Map.put(:source_binding_segment, Provenance.segment(resolved_binding))
    }
  end

  defp put_time_context_bounds(time_context, %DateTime{} = from, %DateTime{} = to)
       when is_map(time_context) do
    time_context
    |> Map.put(:from, from)
    |> Map.put(:to, to)
    |> Map.put(:start, from)
    |> Map.put(:end, to)
    |> Map.put(:start_time, from)
    |> Map.put(:end_time, to)
  end

  defp put_time_context_bounds(time_context, _from, _to), do: time_context

  defp resolve_bound_source(%PlannedSourceRequest{} = request, resolved_binding, opts) do
    source_policy = SourceExecutionPolicy.resolve(request, resolved_binding, opts)

    case ExecutionMonitoring.allow(request, resolved_binding, source_policy, opts) do
      {:blocked, status} ->
        result = source_degraded(request, resolved_binding, status, opts)

        ExecutionMonitoring.record_health(
          request,
          resolved_binding,
          result,
          :source_degraded,
          status,
          opts
        )

        merge_persisted_source_result_health(result, request, resolved_binding, opts)

      {:allow, _status} ->
        result = execute_adapter(request, resolved_binding, opts)

        ExecutionMonitoring.record_result(
          request,
          resolved_binding,
          result,
          source_policy,
          opts
        )

        merge_persisted_source_result_health(result, request, resolved_binding, opts)
    end
  end

  defp execute_adapter(%PlannedSourceRequest{} = request, resolved_binding, opts) do
    case AdapterSelection.for_binding(resolved_binding, opts) do
      {:ok, adapter} ->
        adapter
        |> execute_adapter_result(request, resolved_binding, opts)
        |> ContractValidation.result!(opts)

      :error ->
        unsupported_adapter(request, resolved_binding)
    end
  end

  defp execute_adapter_result(adapter, %PlannedSourceRequest{} = request, resolved_binding, opts) do
    status = durable_watermark_status(request, resolved_binding, opts)

    case adapter_opts(request, resolved_binding, adapter_read_opts(opts, status)) do
      {:ok, adapter_opts} ->
        request
        |> adapter.resolve(adapter_opts)
        |> SourceResult.normalize()
        |> merge_persisted_source_result_watermark(request, status)
        |> Provenance.put_result(resolved_binding, request, opts)

      {:error, reason} ->
        source_unavailable(request, resolved_binding, reason, opts)
    end
  rescue
    exception ->
      reason = ExecutionMonitoring.exception_reason(exception, resolved_binding)
      source_unavailable(request, resolved_binding, reason, opts)
  catch
    kind, reason ->
      source_unavailable(request, resolved_binding, {kind, reason}, opts)
  end

  defp source_degraded(%PlannedSourceRequest{} = request, resolved_binding, status, opts) do
    source_error(
      request,
      source_degraded_warning(request, resolved_binding, status)
    )
    |> Provenance.put_result(resolved_binding, request, opts)
  end

  defp source_unavailable(%PlannedSourceRequest{} = request, resolved_binding, reason) do
    source_error(
      request,
      source_unavailable_warning(request, resolved_binding, reason)
    )
    |> Provenance.put_result(resolved_binding, request, [])
  end

  defp source_unavailable(%PlannedSourceRequest{} = request, resolved_binding, reason, opts) do
    source_error(
      request,
      source_unavailable_warning(request, resolved_binding, reason)
    )
    |> Provenance.put_result(resolved_binding, request, opts)
  end

  defp source_degraded_warning(%PlannedSourceRequest{} = request, resolved_binding, status) do
    %ResolveWarning{
      code: :source_degraded,
      severity: :error,
      scope: :dashboard,
      message: "Source circuit is open after repeated failures",
      details:
        Provenance.details(request, resolved_binding)
        |> Map.merge(%{
          circuit_state: Map.get(status, :state),
          failure_count: Map.get(status, :failure_count),
          failure_threshold: Map.get(status, :failure_threshold),
          backoff_ms: Map.get(status, :backoff_ms),
          retry_after_ms: Map.get(status, :retry_after_ms),
          last_failure_reason: Map.get(status, :last_failure_reason)
        }),
      links: DataLinks.request_observable_links(request, source: :warning)
    }
  end

  defp source_unavailable_warning(%PlannedSourceRequest{} = request, resolved_binding, reason) do
    %ResolveWarning{
      code: :source_unavailable,
      severity: :error,
      scope: :dashboard,
      message: "Source adapter failed while resolving dashboard data",
      details:
        Provenance.details(request, resolved_binding)
        |> Map.put(:reason, inspect_source_failure(reason))
        |> ExecutionMonitoring.put_cause(reason),
      links: DataLinks.request_observable_links(request, source: :warning)
    }
  end

  defp merge_persisted_source_result_watermark(%SourceResult{} = result, _request, nil),
    do: result

  defp merge_persisted_source_result_watermark(
         %SourceResult{} = result,
         %PlannedSourceRequest{} = request,
         %SourceWatermarkStatus{} = status
       ),
       do: WatermarkMerge.merge_result(result, status, request)

  defp merge_persisted_source_result_health(
         %SourceResult{} = result,
         %PlannedSourceRequest{} = request,
         resolved_binding,
         opts
       ) do
    if SourceHealth.enabled?(opts) do
      case SourceHealthLookup.fetch(request, resolved_binding, opts) do
        {:ok, status} ->
          classification =
            SourceHealth.classify_status(status, resolved_binding.data_source, opts)

          interval = SourceHealthLookup.interval(request, resolved_binding, status, opts)

          meta =
            result.meta
            |> HealthMerge.classification_meta(classification, interval)

          evidence =
            DataLinks.source_health_event_evidence_refs([Provenance.status_metadata(meta)]) ++
              DataLinks.operational_interval_evidence_refs([interval],
                source: request.logical_source
              )

          SourceResult.new(%{
            result
            | meta:
                meta
                |> maybe_mark_source_health_degraded()
                |> Provenance.merge_evidence(evidence),
              watermarks: Enum.map(result.watermarks, &HealthMerge.put_watermark(&1, meta)),
              frames:
                Enum.map(
                  result.frames,
                  &put_frame_source_health_meta(&1, meta, evidence)
                )
          })

        {:error, :source_health_status_not_found} ->
          result
      end
    else
      result
    end
  end

  defp put_frame_source_health_meta(%Frame{} = frame, source_health_meta, evidence) do
    meta =
      frame.meta
      |> ensure_map()
      |> Map.merge(source_health_meta)
      |> maybe_mark_source_health_degraded()
      |> Provenance.merge_evidence(evidence)

    Frame.new(%{frame | meta: meta}, AdapterSelection.logical_sources())
  end

  defp put_frame_source_health_meta(frame, _source_health_meta, _evidence), do: frame

  defp maybe_mark_source_health_degraded(%{source_health: source_health} = meta)
       when source_health in [:degraded, :unavailable, :unknown],
       do: Map.put(meta, :degraded?, true)

  defp maybe_mark_source_health_degraded(meta), do: meta

  defp inspect_source_failure({kind, exception}) when kind in [:exception, :platform_store] do
    Exception.message(exception)
  end

  defp inspect_source_failure({:platform_store_timeout, ms}),
    do: "timeout after #{ms}ms waiting on Cadence's database"

  defp inspect_source_failure({:timeout, timeout_ms}) when is_integer(timeout_ms) do
    "timeout after #{timeout_ms}ms"
  end

  defp inspect_source_failure({:source_execution_exit, reason}) do
    "source execution exited: #{inspect(reason)}"
  end

  defp inspect_source_failure({kind, reason}) when kind in [:exit, :throw, :error] do
    "#{kind}: #{inspect(reason)}"
  end

  defp inspect_source_failure(reason), do: inspect(reason)

  defp source_binding_range(opts) do
    opts
    |> Keyword.get(:source_binding_range)
    |> normalize_source_binding_range()
  end

  defp normalize_source_binding_range(%{from: %DateTime{} = from, to: %DateTime{} = to}) do
    ordered_range(from, to)
  end

  defp normalize_source_binding_range(%{"from" => %DateTime{} = from, "to" => %DateTime{} = to}) do
    ordered_range(from, to)
  end

  defp normalize_source_binding_range(range) when is_list(range) do
    from = Keyword.get(range, :from)
    to = Keyword.get(range, :to)

    case {from, to} do
      {%DateTime{} = from, %DateTime{} = to} -> ordered_range(from, to)
      _other -> nil
    end
  end

  defp normalize_source_binding_range(_range), do: nil

  defp ordered_range(%DateTime{} = from, %DateTime{} = to) do
    if DateTime.compare(from, to) == :lt, do: {from, to}
  end

  defp sampling_mode(%PlannedSourceRequest{sampling: sampling}) do
    sampling
    |> get_attr(:mode)
    |> normalize_atom()
  end

  defp normalize_atom(value) when is_atom(value), do: value

  defp normalize_atom(value) when is_binary(value) do
    value
    |> String.trim()
    |> String.downcase()
    |> String.replace("-", "_")
    |> maybe_existing_atom()
  end

  defp normalize_atom(value), do: value

  defp maybe_existing_atom(value) when is_binary(value) do
    String.to_existing_atom(value)
  rescue
    ArgumentError -> value
  end

  defp get_attr(%_{} = attrs, key) when is_atom(key) do
    attrs
    |> Map.from_struct()
    |> get_attr(key)
  end

  defp get_attr(attrs, key) when is_map(attrs) and is_atom(key) do
    Map.get(attrs, key, Map.get(attrs, Atom.to_string(key)))
  end

  defp get_attr(_attrs, _key), do: nil

  defp ensure_map(map) when is_map(map), do: map
  defp ensure_map(_value), do: %{}
end
