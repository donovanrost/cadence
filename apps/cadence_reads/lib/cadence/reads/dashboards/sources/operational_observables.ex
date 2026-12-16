defmodule Cadence.Reads.Dashboards.Sources.OperationalObservables do
  @moduledoc """
  Dashboard adapter for operational rollups that are already projected inside
  Cadence.

  The source names no observable kind. Each kind (constellation health, contact phase, link RF,
  connection, transport bitrate, command queue depth, ...) belongs to the product area that owns
  its data and is registered in `config :cadence_reads, :operational_observable_kinds`; the
  source, `ProductPolicy`, `RevisionPolicy` and `AggregateProducts` read it through `Kinds`.
  """

  alias Cadence.Reads.Dashboards.{
    Frame,
    PlannedSourceRequest,
    ResolveWarning,
    SourceFacts,
    SourceResult
  }

  alias Cadence.Management.Dashboards.Contracts.{DataContext, OperationalObservable}

  alias Cadence.Data.SourceState.Contracts.SourceCapabilities

  alias Cadence.Reads.Dashboards.Sources.OperationalObservables.{
    AggregateProducts,
    Kinds,
    ProductPolicy,
    RevisionPolicy
  }

  @type connection_snapshots_fun :: (binary(), binary(), keyword() -> [map() | struct()])
  @type transport_metric_snapshots_fun :: (binary(), binary(), keyword() -> [map() | struct()])
  @spec backed_observable_ids() :: [binary()]
  defdelegate backed_observable_ids(), to: ProductPolicy

  @spec backed_observable?(term()) :: boolean()
  defdelegate backed_observable?(observable_id), to: ProductPolicy

  @spec source_backing_contracts() :: [map()]
  defdelegate source_backing_contracts(), to: ProductPolicy

  @spec capabilities() :: SourceCapabilities.t()
  def capabilities do
    registry_metadata =
      OperationalObservable.metadata()
      |> Map.put(:source_backed_observable_ids, backed_observable_ids())
      |> Map.put(:metric_history_contracts, ProductPolicy.metric_history_contracts())
      |> Map.put(:source_backing_contracts, source_backing_contracts())

    SourceCapabilities.new(%{
      logical_source: :operational_observables,
      supported_sampling: [:constellation_health, :latest, :event_history, :raw_series],
      supported_products: supported_products(),
      supported_time_axes: [:occurred_at],
      supported_value_types: [:raw, :engineering],
      supported_shapes: [:matrix, :events, :wide],
      supports_watermarks?: false,
      completeness: :known,
      metadata: registry_metadata
    })
  end

  @spec facts(PlannedSourceRequest.t(), keyword()) ::
          {:ok, SourceFacts.t()} | {:error, ResolveWarning.t()}
  def facts(%PlannedSourceRequest{} = request, opts \\ []) when is_list(opts) do
    source_binding = Keyword.get(opts, :source_binding)

    with {:ok, product} <- ProductPolicy.validate(request),
         {:ok, mission_id} <- required_request_context(request, :mission_id),
         {:ok, organization_id} <- required_request_context(request, :organization_id) do
      {:ok,
       SourceFacts.new(%{
         source_binding: source_binding && source_binding.binding,
         data_source: source_binding && source_binding.data_source,
         data_revision:
           Keyword.get(opts, :data_revision) ||
             RevisionPolicy.data_revision(
               product,
               request.observables,
               organization_id,
               mission_id,
               adapter_opts(request, source_binding),
               opts,
               Kinds.default_revision_funs()
             ),
         correction_cursor: Keyword.get(opts, :correction_cursor),
         backfill_cursor: Keyword.get(opts, :backfill_cursor),
         source_health: Keyword.get(opts, :source_health, :healthy),
         meta: %{
           logical_source: :operational_observables,
           source_binding_id: source_binding_id(source_binding),
           data_source_id: data_source_id(request, source_binding)
         }
       })}
    else
      {:warning, warning} -> {:error, warning}
    end
  end

  defp supported_products do
    Enum.map(Kinds.products(), & &1.product) ++ Map.keys(Kinds.aggregates())
  end

  @spec resolve(PlannedSourceRequest.t(), keyword()) :: SourceResult.t()
  def resolve(%PlannedSourceRequest{} = request, opts \\ []) when is_list(opts) do
    source_binding = Keyword.get(opts, :source_binding)

    with {:ok, product} <- ProductPolicy.validate(request),
         {:ok, mission_id} <- required_request_context(request, :mission_id),
         {:ok, organization_id} <- required_request_context(request, :organization_id) do
      resolve_supported_product(
        request,
        source_binding,
        product,
        organization_id,
        mission_id,
        opts
      )
    else
      {:warning, warning} ->
        SourceResult.new(%{
          request_id: request.request_id,
          warnings: [warning],
          meta: %{
            logical_source: request.logical_source,
            source_binding_id: source_binding_id(source_binding),
            data_source_id: data_source_id(request, source_binding),
            supported_capability: nil,
            returned_frame_count: 0,
            degraded?: true
          }
        })
    end
  end

  defp resolve_supported_product(
         request,
         source_binding,
         product,
         organization_id,
         mission_id,
         opts
       ) do
    frames =
      resolve_frames(
        product,
        request,
        organization_id,
        mission_id,
        frame_source_context(request, source_binding),
        adapter_opts(request, source_binding),
        opts
      )

    source_result(request, source_binding, product, frames)
  end

  defp resolve_frames(
         product,
         request,
         organization_id,
         mission_id,
         source_context,
         adapter_opts,
         opts
       ) do
    if Map.has_key?(Kinds.aggregates(), product) do
      AggregateProducts.resolve(
        product,
        request,
        organization_id,
        mission_id,
        source_context,
        adapter_opts,
        opts
      )
    else
      registered = Kinds.product(product)

      frames =
        registered.resolve.(
          request,
          organization_id,
          mission_id,
          source_context,
          adapter_opts,
          opts
        )

      case registered.frames do
        :one -> [frames]
        :many -> frames
      end
    end
  end

  defp source_result(%PlannedSourceRequest{} = request, source_binding, capability, frames) do
    warnings = frame_warnings(request, source_binding, capability, frames)

    SourceResult.new(%{
      request_id: request.request_id,
      frames: frames,
      warnings: warnings,
      watermarks: [],
      meta: %{
        logical_source: :operational_observables,
        source_binding_id: source_binding_id(source_binding),
        data_source_id: data_source_id(request, source_binding),
        supported_capability: capability,
        returned_frame_count: length(frames),
        degraded?: warnings != []
      }
    })
  end

  defp frame_warnings(request, source_binding, capability, frames) do
    frames
    |> frame_warning_codes()
    |> Enum.map(fn code ->
      warning(
        request,
        code,
        frame_warning_severity(code),
        frame_warning_message(code),
        %{
          logical_source: :operational_observables,
          source_binding_id: source_binding_id(source_binding),
          data_source_id: data_source_id(request, source_binding),
          supported_capability: capability,
          frame_ids: frame_ids_for_warning_code(frames, code),
          observable_ids: observable_ids_for_warning_code(frames, code)
        }
      )
    end)
  end

  defp frame_warning_codes(frames) do
    frames
    |> Enum.flat_map(&warning_codes/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp warning_codes(%Frame{meta: meta}) when is_map(meta) do
    case attr(meta, :warning_codes) do
      codes when is_list(codes) -> codes
      code when is_atom(code) -> [code]
      _other -> []
    end
  end

  defp warning_codes(_frame), do: []

  defp frame_warning_severity(:watermark_unknown), do: :info
  defp frame_warning_severity(:stale_data), do: :warning
  defp frame_warning_severity(:missing_snapshot), do: :warning
  defp frame_warning_severity(_code), do: :warning

  defp frame_warning_message(:watermark_unknown),
    do: "Operational observable freshness is unknown"

  defp frame_warning_message(:missing_snapshot), do: "Operational observable snapshot is missing"
  defp frame_warning_message(:stale_data), do: "Operational observable data is stale"
  defp frame_warning_message(_code), do: "Operational observable frame is degraded"

  defp frame_ids_for_warning_code(frames, code) do
    frames
    |> Enum.filter(&(code in warning_codes(&1)))
    |> Enum.map(& &1.frame_id)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp observable_ids_for_warning_code(frames, code) do
    frames
    |> Enum.filter(&(code in warning_codes(&1)))
    |> Enum.flat_map(&frame_observable_ids/1)
    |> Enum.uniq()
  end

  defp frame_observable_ids(%Frame{meta: meta}) when is_map(meta) do
    cond do
      is_binary(attr(meta, :observable_id)) ->
        [attr(meta, :observable_id)]

      is_list(attr(meta, :observable_ids)) ->
        attr(meta, :observable_ids)

      true ->
        []
    end
  end

  defp frame_observable_ids(_frame), do: []

  defp frame_source_context(%PlannedSourceRequest{} = request, source_binding) do
    %{
      source_binding_id: source_binding_id(source_binding),
      dataset: dataset(source_binding),
      realm: realm(request, source_binding),
      data_source_id: data_source_id(request, source_binding),
      replay_run_id: replay_run_id(request)
    }
  end

  defp adapter_opts(%PlannedSourceRequest{} = request, source_binding) do
    [
      realm: realm(request, source_binding),
      data_source_id: data_source_id(request, source_binding),
      source_binding_id: source_binding_id(source_binding),
      replay_run_id: replay_run_id(request),
      dataset: dataset(source_binding),
      from: request_time_bound(request, [:from, :start, :start_time]),
      to: request_time_bound(request, [:to, :end, :end_time])
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp required_request_context(%PlannedSourceRequest{} = request, key) do
    case Map.get(request, key) do
      value when is_binary(value) and value != "" ->
        {:ok, value}

      _missing ->
        {:warning,
         warning(request, :"missing_#{key}", :error, "Missing request context", %{key: key})}
    end
  end

  defp realm(%PlannedSourceRequest{data_context: data_context}, source_binding) do
    context_value(data_context, :realm) || context_value(source_binding, :realm)
  end

  defp replay_run_id(%PlannedSourceRequest{} = request) do
    DataContext.source_value(request.data_context, request.logical_source, :replay_run_id) ||
      context_value(request.time_context, :replay_run_id)
  end

  defp dataset(source_binding), do: context_value(source_binding, :dataset)

  defp source_binding_id(%{binding: %{binding_id: binding_id}}), do: binding_id
  defp source_binding_id(_source_binding), do: nil

  defp data_source_id(%PlannedSourceRequest{} = request, source_binding) do
    resolved_data_source_id(source_binding) ||
      DataContext.source_value(request.data_context, request.logical_source, :data_source_id)
  end

  defp resolved_data_source_id(%{data_source: %{data_source_id: data_source_id}}),
    do: data_source_id

  defp resolved_data_source_id(_source_binding), do: nil

  defp context_value(nil, _key), do: nil

  defp context_value(map, key) when is_map(map) and is_atom(key) do
    Map.get(map, key, Map.get(map, Atom.to_string(key)))
  end

  defp attr(value, key) when is_map(value) and is_atom(key) do
    Map.get(value, key, Map.get(value, Atom.to_string(key)))
  end

  defp attr(_value, _key), do: nil

  defp first_context_value(context, keys) do
    Enum.find_value(keys, &context_value(context, &1))
  end

  defp request_time_bound(%PlannedSourceRequest{} = request, keys) do
    request.time_context
    |> first_context_value(keys)
    |> normalize_time_bound()
  end

  defp normalize_time_bound(nil), do: nil
  defp normalize_time_bound(%DateTime{} = value), do: value

  defp normalize_time_bound(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> datetime
      {:error, _reason} -> nil
    end
  end

  defp normalize_time_bound(_value), do: nil

  defp warning(%PlannedSourceRequest{} = request, code, severity, message, details) do
    %ResolveWarning{
      code: code,
      severity: severity,
      scope: :dashboard,
      message: message,
      details: Map.put(details, :source_request_id, request.request_id)
    }
  end
end
