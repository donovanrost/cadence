defmodule Cadence.Workspace.Dashboards.Sources.Telemetry do
  @moduledoc """
  Dashboard telemetry source adapter.

  This first adapter slice supports latest telemetry values and bounded raw
  telemetry history over receipt time. It intentionally does not make the
  planner execute IO; callers pass a `PlannedSourceRequest` here after planning.
  """

  @behaviour Cadence.Workspace.Dashboards.SourceRegistry.SampleInspection

  alias Cadence.Contribution.Dashboards.DataContext
  alias Cadence.Contribution.Dashboards.PlannedSourceRequest
  alias Cadence.DataConnections.SourceState.Contracts.SourceCapabilities
  alias Cadence.DataConnections.SourceWatermarks.Contracts.SourceWatermark
  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Telemetry.Query, as: TelemetryQuery
  alias Cadence.Telemetry.Query.Contracts.{Query, Result, SampleQuery}
  alias Cadence.Telemetry.Storage.Contracts.PhysicalSampleQuery
  alias Cadence.Workspace.Dashboards.{ResolveWarning, SourceFacts, SourceResult}

  alias Cadence.Workspace.Dashboards.Sources.Telemetry.{
    FrameBuilder,
    FrameContext,
    QueryOptions,
    Warnings
  }

  alias Cadence.Workspace.Dashboards.Sources.Telemetry.RevisionState

  @history_sampling_modes [:raw_series, :bounded_history, :bounded_raw_series]
  @native_decimated_sampling_modes [:decimated_envelope]
  @supported_sampling_modes [:latest | @history_sampling_modes]

  @doc "Inspects an exact sample through the captured history policy and resolved binding."
  @impl true
  @spec inspect_sample(PhysicalSampleQuery.t(), keyword()) ::
          {:ok, %{organization_id: binary(), sample: Sample.t()}} | {:error, term()}
  def inspect_sample(%PhysicalSampleQuery{} = query, opts) when is_list(opts) do
    TelemetryQuery.inspect_sample(SampleQuery.new(query), QueryOptions.sample_target(opts))
  end

  @spec capabilities() :: SourceCapabilities.t()
  def capabilities do
    SourceCapabilities.new(%{
      logical_source: :telemetry,
      supported_sampling: @supported_sampling_modes,
      supported_products: [
        :latest_value,
        :bounded_receipt_time_history,
        :bounded_generation_time_history
      ],
      supported_time_axes: [:generation_time, :receipt_time],
      supported_value_types: [:raw, :engineering],
      supported_shapes: [:scalar, :wide],
      supports_watermarks?: false,
      completeness: :unknown
    })
  end

  @spec facts(PlannedSourceRequest.t(), keyword()) ::
          {:ok, SourceFacts.t()} | {:error, ResolveWarning.t()}
  def facts(%PlannedSourceRequest{} = request, opts \\ []) when is_list(opts) do
    source_binding = Keyword.get(opts, :source_binding)

    with :ok <- ensure_telemetry_source(request),
         {:ok, mission_id} <- required_request_context(request, :mission_id),
         {:ok, organization_id} <- required_request_context(request, :organization_id),
         :ok <- ensure_observables(request.observables) do
      watermark = watermark(request, source_binding, organization_id, mission_id, opts)

      {:ok,
       SourceFacts.new(%{
         source_binding: source_binding && source_binding.binding,
         data_source: source_binding && source_binding.data_source,
         watermark: watermark,
         data_revision: Keyword.get(opts, :data_revision),
         correction_cursor: Keyword.get(opts, :correction_cursor),
         backfill_cursor: Keyword.get(opts, :backfill_cursor),
         source_health: Keyword.get(opts, :source_health, :healthy),
         meta: %{
           logical_source: :telemetry,
           source_binding_id: source_binding_id(source_binding),
           data_source_id: data_source_id(request, source_binding)
         }
       })}
    else
      {:warning, warning} -> {:error, warning}
    end
  end

  @spec resolve(PlannedSourceRequest.t(), keyword()) :: SourceResult.t()
  def resolve(%PlannedSourceRequest{} = request, opts \\ []) when is_list(opts) do
    source_binding = Keyword.get(opts, :source_binding)
    overlay_warnings = Warnings.overlay(request)

    with :ok <- ensure_telemetry_source(request),
         :ok <- ensure_supported_sampling(request, source_binding),
         {:ok, mission_id} <- required_request_context(request, :mission_id),
         {:ok, organization_id} <- required_request_context(request, :organization_id),
         :ok <- ensure_observables(request.observables) do
      watermark = watermark(request, source_binding, organization_id, mission_id, opts)

      request_warnings =
        overlay_warnings ++ Warnings.watermark(request, source_binding, watermark)

      {frames, mode_warnings, supported_capability} =
        resolve_frames(
          request,
          source_binding,
          organization_id,
          mission_id,
          opts,
          request_warnings
        )

      warnings = request_warnings ++ mode_warnings

      SourceResult.new(%{
        request_id: request.request_id,
        frames: frames,
        warnings: warnings,
        watermarks: [watermark],
        meta: %{
          logical_source: :telemetry,
          source_binding_id: source_binding_id(source_binding),
          data_source_id: data_source_id(request, source_binding),
          supported_capability: supported_capability,
          returned_frame_count: length(frames),
          telemetry_revision_dependency: RevisionState.dependency(frames),
          degraded?: Warnings.degraded?(warnings)
        }
      })
    else
      {:warning, warning} ->
        request_warnings = overlay_warnings ++ Warnings.unknown_watermark(request)

        SourceResult.new(%{
          request_id: request.request_id,
          warnings: request_warnings ++ [warning],
          watermarks: [unknown_watermark(request, source_binding)],
          meta: %{
            logical_source: request.logical_source,
            source_binding_id: source_binding_id(source_binding),
            data_source_id: data_source_id(request, source_binding),
            supported_capability: supported_capability(request),
            returned_frame_count: 0,
            degraded?: true
          }
        })
    end
  end

  defp ensure_telemetry_source(%PlannedSourceRequest{logical_source: :telemetry}), do: :ok

  defp ensure_telemetry_source(%PlannedSourceRequest{} = request) do
    {:warning,
     Warnings.warning(
       request,
       :unsupported_logical_source,
       :error,
       "Telemetry adapter cannot resolve source",
       %{
         logical_source: request.logical_source
       }
     )}
  end

  defp ensure_supported_sampling(%PlannedSourceRequest{} = request, source_binding) do
    mode = sampling_mode(request)

    if mode in supported_sampling_modes(source_binding) do
      :ok
    else
      {:warning,
       Warnings.warning(
         request,
         :unsupported_sampling,
         :warning,
         "Telemetry source cannot resolve requested sampling mode",
         %{
           requested_mode: mode,
           supported_modes: supported_sampling_modes(source_binding)
         }
       )}
    end
  end

  defp supported_sampling_modes(source_binding) do
    if native_decimation?(source_binding) do
      @supported_sampling_modes ++ @native_decimated_sampling_modes
    else
      @supported_sampling_modes
    end
  end

  defp ensure_observables([observable | _rest]) when is_binary(observable), do: :ok

  defp ensure_observables(_observables) do
    {:warning,
     %ResolveWarning{
       code: :missing_observables,
       severity: :error,
       scope: :dashboard,
       message: "Telemetry source request does not include observables"
     }}
  end

  defp resolve_frames(
         %PlannedSourceRequest{} = request,
         source_binding,
         organization_id,
         mission_id,
         opts,
         request_warnings
       ) do
    data_view_warnings = Warnings.data_view(request)
    request_warnings = request_warnings ++ data_view_warnings
    target = QueryOptions.target(request, source_binding, opts)

    case sampling_mode(request) do
      :latest ->
        query = QueryOptions.latest(request, source_binding, organization_id, mission_id, opts)

        resolve_latest(
          request,
          source_binding,
          query,
          target,
          data_view_warnings,
          request_warnings
        )

      mode when mode in @history_sampling_modes ->
        {query, time_warnings} =
          QueryOptions.history(request, source_binding, organization_id, mission_id, opts)

        resolve_history(
          request,
          source_binding,
          query,
          target,
          data_view_warnings,
          request_warnings,
          time_warnings
        )

      :decimated_envelope ->
        {query, time_warnings} =
          QueryOptions.decimated(request, source_binding, organization_id, mission_id, opts)

        resolve_decimated(
          request,
          source_binding,
          query,
          target,
          data_view_warnings,
          request_warnings,
          time_warnings
        )
    end
  end

  defp resolve_latest(
         %PlannedSourceRequest{} = request,
         source_binding,
         %Query{} = query,
         target,
         data_view_warnings,
         request_warnings
       ) do
    time_warnings = QueryOptions.latest_warnings(request)

    case TelemetryQuery.run(query, target) do
      {:ok, %Result{} = result} ->
        context = FrameContext.source_filter_context(query)

        {frames, revision_warnings} =
          result.points
          |> Enum.map(fn point ->
            {
              FrameBuilder.latest(
                request,
                source_binding,
                point.point_id,
                List.first(point.samples),
                request_warnings ++ time_warnings,
                context
              ),
              point.identity_ids
            }
          end)
          |> RevisionState.resolve(result.identity_states, request)

        partial_warnings = Warnings.partial_coverage(request, source_binding, frames)
        frames = Warnings.annotate_frames(frames, partial_warnings)

        {frames, data_view_warnings ++ time_warnings ++ revision_warnings ++ partial_warnings,
         :latest_value}

      {:error, %{point_id: point_id, reason: reason}} ->
        source_warning =
          Warnings.source_query_failure(
            request,
            source_binding,
            point_id,
            :latest,
            :latest_value,
            reason
          )

        {[], data_view_warnings ++ request_warnings ++ time_warnings ++ [source_warning],
         :latest_value}
    end
  end

  defp resolve_history(
         %PlannedSourceRequest{} = request,
         source_binding,
         %Query{} = query,
         target,
         data_view_warnings,
         request_warnings,
         time_warnings
       ) do
    case TelemetryQuery.run(query, target) do
      {:ok, %Result{} = result} ->
        bounded_history_success_result(
          result,
          request,
          source_binding,
          query,
          data_view_warnings,
          request_warnings ++ time_warnings,
          time_warnings
        )

      {:error, %{point_id: point_id, reason: reason}} ->
        bounded_history_error_result(
          request,
          source_binding,
          point_id,
          reason,
          data_view_warnings,
          request_warnings,
          time_warnings
        )
    end
  end

  defp resolve_decimated(
         %PlannedSourceRequest{} = request,
         source_binding,
         %Query{} = query,
         target,
         data_view_warnings,
         request_warnings,
         time_warnings
       ) do
    aggregate_warnings = Warnings.native_aggregate_semantics(request)

    case TelemetryQuery.run(query, target) do
      {:ok, %Result{} = result} ->
        frames =
          Enum.map(result.points, fn point ->
            FrameBuilder.decimated(
              request,
              source_binding,
              point.point_id,
              point.buckets,
              request_warnings ++ time_warnings ++ aggregate_warnings,
              point.diagnostics,
              FrameContext.source_filter_context(query)
            )
          end)

        partial_warnings = Warnings.partial_coverage(request, source_binding, frames)

        {frames, data_view_warnings ++ time_warnings ++ aggregate_warnings ++ partial_warnings,
         :native_decimated_envelope}

      {:error, %{reason: reason}} ->
        source_warning =
          Warnings.source_query_failure(
            request,
            source_binding,
            nil,
            :native_decimated_history,
            :native_decimation,
            reason
          )

        {[],
         data_view_warnings ++
           request_warnings ++
           time_warnings ++
           aggregate_warnings ++
           [source_warning], :native_decimated_envelope}
    end
  end

  defp bounded_history_success_result(
         %Result{} = result,
         %PlannedSourceRequest{} = request,
         source_binding,
         %Query{} = query,
         data_view_warnings,
         frame_warnings,
         time_warnings
       ) do
    context = FrameContext.source_filter_context(query)

    entries =
      Enum.map(result.points, fn point ->
        history_warnings =
          Warnings.history_diagnostics(request, point.point_id, point.diagnostics)

        frame =
          FrameBuilder.history(
            request,
            source_binding,
            point.point_id,
            point.samples,
            frame_warnings ++ history_warnings,
            point.diagnostics,
            context
          )

        {frame, point.identity_ids, history_warnings}
      end)

    {frames, revision_warnings} =
      entries
      |> Enum.map(fn {frame, identity_ids, _history_warnings} -> {frame, identity_ids} end)
      |> RevisionState.resolve(result.identity_states, request)

    history_warnings =
      entries
      |> Enum.flat_map(fn {_frame, _identity_ids, history_warnings} -> history_warnings end)
      |> Enum.uniq_by(&Warnings.key/1)

    partial_warnings = Warnings.partial_coverage(request, source_binding, frames)

    {frames,
     data_view_warnings ++
       time_warnings ++
       history_warnings ++
       revision_warnings ++
       partial_warnings, bounded_history_capability(request)}
  end

  defp bounded_history_error_result(
         %PlannedSourceRequest{} = request,
         source_binding,
         observable_id,
         reason,
         data_view_warnings,
         request_warnings,
         time_warnings
       ) do
    source_warning =
      Warnings.source_query_failure(
        request,
        source_binding,
        observable_id,
        :bounded_history,
        bounded_history_capability(request),
        reason
      )

    {[], data_view_warnings ++ request_warnings ++ time_warnings ++ [source_warning],
     bounded_history_capability(request)}
  end

  defp required_request_context(%PlannedSourceRequest{} = request, key) do
    case request_context_value(request, key) do
      value when is_binary(value) and value != "" ->
        {:ok, value}

      _other ->
        {:warning,
         %ResolveWarning{
           code: missing_context_code(key),
           severity: :error,
           scope: :dashboard,
           message: "Telemetry source request is missing required context",
           details: %{required_context: key}
         }}
    end
  end

  defp missing_context_code(:organization_id), do: :missing_tenant_context
  defp missing_context_code(:mission_id), do: :missing_mission_context

  defp request_context_value(%PlannedSourceRequest{organization_id: value}, :organization_id)
       when is_binary(value) and value != "",
       do: value

  defp request_context_value(%PlannedSourceRequest{mission_id: value}, :mission_id)
       when is_binary(value) and value != "",
       do: value

  defp request_context_value(%PlannedSourceRequest{} = request, key) do
    context_value(request.scope_context, key)
  end

  defp watermark(
         %PlannedSourceRequest{} = request,
         source_binding,
         organization_id,
         mission_id,
         opts
       ) do
    if watermarks_supported?(source_binding) do
      query = QueryOptions.watermark(request, source_binding, organization_id, mission_id, opts)

      case TelemetryQuery.run(query, QueryOptions.target(request, source_binding, opts)) do
        {:ok, %Result{} = result} -> request_watermark(result, request, source_binding)
        {:error, _failure} -> unknown_watermark(request, source_binding)
      end
    else
      unknown_watermark(request, source_binding)
    end
  end

  defp unknown_watermark(%PlannedSourceRequest{} = request, source_binding) do
    %SourceWatermark{
      logical_source: :telemetry,
      request_id: request.request_id,
      source_binding_id: source_binding_id(source_binding),
      realm: realm(request, source_binding),
      replay_run_id: replay_run_id(request),
      data_source_id: data_source_id(request, source_binding),
      dataset: dataset(source_binding),
      scope: request.scope_context,
      confidence: :unknown
    }
  end

  defp request_watermark(%Result{} = result, %PlannedSourceRequest{} = request, source_binding) do
    point_watermarks = Map.new(result.points, &{&1.point_id, &1.watermark})

    meta = %{
      point_watermarks: point_watermarks,
      canonical_mode: :physical,
      aggregate_semantics: :physical_as_recorded
    }

    case result.watermark do
      %{confidence: :best_effort} = aggregate ->
        %SourceWatermark{
          logical_source: :telemetry,
          request_id: request.request_id,
          source_binding_id: source_binding_id(source_binding),
          realm: realm(request, source_binding),
          replay_run_id: replay_run_id(request),
          data_source_id: data_source_id(request, source_binding),
          dataset: dataset(source_binding),
          scope: request.scope_context,
          complete_through: aggregate.complete_through,
          latest_receipt_time: aggregate.latest_receipt_time,
          retention_starts_at: aggregate.retention_starts_at,
          confidence: :best_effort,
          meta: meta
        }

      _unknown ->
        %SourceWatermark{unknown_watermark(request, source_binding) | meta: meta}
    end
  end

  defp watermarks_supported?(%{data_source: %{capabilities: capabilities}})
       when is_map(capabilities) do
    Map.get(capabilities, :watermarks?, Map.get(capabilities, "watermarks?")) == true
  end

  defp watermarks_supported?(_source_binding), do: false

  defp source_binding_id(%{binding: %{binding_id: binding_id}}), do: binding_id
  defp source_binding_id(_source_binding), do: nil

  defp data_source_id(_request, %{data_source: %{data_source_id: data_source_id}}),
    do: data_source_id

  defp data_source_id(request, _source_binding),
    do: context_value(request.data_context, :data_source_id)

  defp dataset(%{dataset: dataset}), do: dataset
  defp dataset(_source_binding), do: nil

  defp realm(_request, %{realm: realm}), do: realm
  defp realm(request, _source_binding), do: context_value(request.data_context, :realm) || :flight

  defp replay_run_id(%PlannedSourceRequest{} = request) do
    DataContext.source_value(request.data_context, request.logical_source, :replay_run_id) ||
      context_value(request.time_context, :replay_run_id)
  end

  defp supported_capability(%PlannedSourceRequest{} = request) do
    case sampling_mode(request) do
      :latest -> :latest_value
      :decimated_envelope -> :native_decimated_envelope
      _other -> bounded_history_capability(request)
    end
  end

  defp bounded_history_capability(%PlannedSourceRequest{} = request) do
    case time_axis(request) do
      :generation_time -> :bounded_generation_time_history
      _axis -> :bounded_receipt_time_history
    end
  end

  defp sampling_mode(%PlannedSourceRequest{sampling: sampling}) do
    sampling
    |> context_value(:mode)
    |> normalize_atom()
  end

  defp time_axis(%PlannedSourceRequest{time_context: time_context}) do
    time_context
    |> context_value(:axis)
    |> normalize_atom()
  end

  defp context_value(context, key) when is_map(context) and is_atom(key) do
    with :error <- Map.fetch(context, key),
         :error <- Map.fetch(context, Atom.to_string(key)) do
      nil
    else
      {:ok, value} -> value
    end
  end

  defp context_value(_context, _key), do: nil

  defp native_decimation?(%{data_source: %{capabilities: capabilities}}) do
    capability_value(capabilities, :native_decimation?) == true
  end

  defp native_decimation?(_source_binding), do: false

  defp capability_value(capabilities, key) when is_map(capabilities) and is_atom(key) do
    Map.get(capabilities, key, Map.get(capabilities, Atom.to_string(key)))
  end

  defp capability_value(_capabilities, _key), do: nil

  defp normalize_atom(value) when is_atom(value), do: value

  defp normalize_atom(value) when is_binary(value) do
    value
    |> String.trim()
    |> String.downcase()
    |> String.replace("-", "_")
    |> String.to_existing_atom()
  rescue
    ArgumentError -> value
  end

  defp normalize_atom(value), do: value
end
