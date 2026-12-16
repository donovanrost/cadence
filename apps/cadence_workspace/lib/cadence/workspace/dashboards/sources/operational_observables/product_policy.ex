defmodule Cadence.Workspace.Dashboards.Sources.OperationalObservables.ProductPolicy do
  @moduledoc """
  Defines source-backed operational observable products and sampling contracts.

  This module validates operational source requests, selects the concrete
  product for a sampling mode, and publishes the backing metadata consumed by
  capability planning. The products and observable ids come from the registered kinds
  (`Kinds`); it names none of them.
  """

  alias Cadence.Contribution.Dashboards.PlannedSourceRequest
  alias Cadence.Workspace.DashboardDefinitions.Contracts.OperationalObservable
  alias Cadence.Workspace.Dashboards.ResolveWarning
  alias Cadence.Workspace.Dashboards.Sources.OperationalObservables.Kinds

  @spec backed_observable_ids() :: [binary()]
  def backed_observable_ids, do: Kinds.observables()

  @spec backed_observable?(term()) :: boolean()
  def backed_observable?(observable_id) when is_binary(observable_id),
    do: observable_id in backed_observable_ids()

  def backed_observable?(_observable_id), do: false

  @spec source_backing_contracts() :: [map()]
  def source_backing_contracts do
    [:latest, :event_history, :raw_series]
    |> Enum.flat_map(fn sampling ->
      Enum.map(Kinds.contract_products(sampling), &contract/1) ++ aggregate_contracts(sampling)
    end)
  end

  @spec metric_history_contracts() :: [map()]
  def metric_history_contracts do
    Enum.map(Kinds.contract_products(:raw_series), fn product ->
      %{
        observables: product.observables,
        product: product.product,
        product_family: product.product_family
      }
    end)
  end

  @spec metric_history_product_family(term()) :: atom()
  def metric_history_product_family(observable_id) when is_binary(observable_id) do
    case Enum.find(Kinds.products(:raw_series), &(observable_id in &1.observables)) do
      %{product_family: product_family} -> product_family
      nil -> :operational_metric
    end
  end

  def metric_history_product_family(_observable_id), do: :operational_metric

  defp contract(product) do
    %{
      observables: product.observables,
      product: product.product,
      product_family: product.product_family,
      sampling: product.sampling,
      shape: product.shape
    }
  end

  defp aggregate_contracts(sampling) do
    for {aggregate, %{sampling: ^sampling} = spec} <- Kinds.aggregates() do
      %{
        observables: Kinds.aggregate_observables(aggregate),
        product: aggregate,
        product_family: spec.product_family,
        sampling: sampling,
        shape: spec.shape
      }
    end
  end

  @spec validate(PlannedSourceRequest.t()) ::
          {:ok, atom()} | {:warning, ResolveWarning.t()}
  def validate(%PlannedSourceRequest{} = request) do
    with :ok <- ensure_operational_source(request),
         :ok <- ensure_supported_observables(request) do
      supported_product(request)
    end
  end

  defp ensure_operational_source(%PlannedSourceRequest{logical_source: :operational_observables}),
    do: :ok

  defp ensure_operational_source(%PlannedSourceRequest{} = request) do
    {:warning,
     warning(
       request,
       :unsupported_logical_source,
       :error,
       "Operational observables adapter cannot resolve source",
       %{logical_source: request.logical_source}
     )}
  end

  defp ensure_supported_observables(%PlannedSourceRequest{observables: []}), do: :ok

  defp ensure_supported_observables(%PlannedSourceRequest{} = request) do
    unsupported_observables = Enum.reject(request.observables, &OperationalObservable.known?/1)

    case unsupported_observables do
      [] ->
        :ok

      observables ->
        {:warning,
         warning(
           request,
           :unsupported_operational_observable,
           :warning,
           "Operational observables source cannot resolve requested observable",
           %{observables: observables, supported_observables: OperationalObservable.ids()}
         )}
    end
  end

  defp supported_product(%PlannedSourceRequest{} = request) do
    case sampling_mode(request) do
      :constellation_health -> constellation_health_product(request)
      :latest -> latest_product(request)
      :event_history -> event_history_product(request)
      :raw_series -> metric_history_product(request)
      mode -> unsupported_sampling_warning(request, mode)
    end
  end

  defp constellation_health_product(%PlannedSourceRequest{observables: []}),
    do: {:ok, :constellation_health}

  defp constellation_health_product(%PlannedSourceRequest{} = request),
    do: unsupported_sampling_warning(request, :constellation_health)

  defp latest_product(%PlannedSourceRequest{} = request) do
    observables = request.observables

    case Kinds.product_for(:latest, observables) do
      %{product: product} ->
        {:ok, product}

      nil ->
        if backed_by?(observables, Kinds.aggregate_observables(:operational_latest)) do
          {:ok, :operational_latest}
        else
          unsupported_backing_warning(request, observables)
        end
    end
  end

  defp event_history_product(%PlannedSourceRequest{} = request) do
    observables = request.observables

    case Kinds.product_for(:event_history, observables) do
      %{product: product} ->
        {:ok, product}

      nil ->
        state_history_observables = Kinds.aggregate_observables(:operational_state_history)

        if backed_by?(observables, state_history_observables) do
          {:ok, :operational_state_history}
        else
          {:warning,
           warning(
             request,
             :unsupported_operational_observable_history,
             :warning,
             "Operational observables source can only resolve state-valued event history",
             %{
               requested_mode: :event_history,
               observables: observables,
               supported_observables: state_history_observables
             }
           )}
        end
    end
  end

  defp metric_history_product(%PlannedSourceRequest{} = request) do
    observables = request.observables

    case Kinds.product_for(:raw_series, observables) do
      %{product: product} ->
        {:ok, product}

      nil ->
        metric_history_observables = Kinds.aggregate_observables(:operational_metric_history)

        if backed_by?(observables, metric_history_observables) do
          {:ok, :operational_metric_history}
        else
          {:warning,
           warning(
             request,
             :unsupported_operational_observable_history,
             :warning,
             "Operational observables source can only resolve metric-valued raw series",
             %{
               requested_mode: :raw_series,
               observables: observables,
               supported_observables: metric_history_observables
             }
           )}
        end
    end
  end

  defp unsupported_sampling_warning(%PlannedSourceRequest{} = request, mode) do
    {:warning,
     warning(
       request,
       :unsupported_sampling,
       :warning,
       "Operational observables source cannot resolve requested sampling mode",
       %{
         requested_mode: mode,
         supported_modes: [:constellation_health, :latest, :event_history, :raw_series]
       }
     )}
  end

  defp backed_by?(observables, backed_observables)
       when is_list(observables) and observables != [] do
    Enum.all?(observables, &(&1 in backed_observables))
  end

  defp backed_by?(_observables, _backed_observables), do: false

  defp unsupported_backing_warning(%PlannedSourceRequest{} = request, observables) do
    {:warning,
     warning(
       request,
       :unsupported_operational_observable_backing,
       :warning,
       "Operational observables source has no backing adapter for requested observable",
       %{
         requested_mode: sampling_mode(request),
         observables: observables,
         supported_observables: backed_observable_ids()
       }
     )}
  end

  defp sampling_mode(%PlannedSourceRequest{sampling: sampling}) do
    sampling
    |> context_value(:mode)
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

  defp normalize_atom(value) when is_atom(value), do: value
  defp normalize_atom(value) when is_binary(value), do: String.to_existing_atom(value)
  defp normalize_atom(_value), do: nil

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
