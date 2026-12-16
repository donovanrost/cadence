defmodule Cadence.Workspace.Dashboards.Sources.OperationalObservables.AggregateProducts do
  @moduledoc """
  Composes source-family frames for aggregate operational products.

  Each registered kind retains ownership of its reads and presentation. This module owns
  only observable selection and the stable ordering of the aggregate frames, which is the
  kinds' registration order (`Kinds`).
  """

  alias Cadence.Contribution.Dashboards.{Frame, PlannedSourceRequest}
  alias Cadence.Contribution.Dashboards.ObservableKind
  alias Cadence.Workspace.Dashboards.Sources.OperationalObservables.Kinds

  @spec resolve(
          ObservableKind.aggregate(),
          PlannedSourceRequest.t(),
          binary(),
          binary(),
          map(),
          keyword(),
          keyword()
        ) :: [Frame.t()]
  def resolve(
        aggregate,
        %PlannedSourceRequest{} = request,
        organization_id,
        mission_id,
        source_context,
        adapter_opts,
        opts
      ) do
    aggregate
    |> Kinds.aggregate_products()
    |> Enum.filter(&requested?(request, &1.observables))
    |> Enum.flat_map(fn product ->
      frames =
        product.resolve.(request, organization_id, mission_id, source_context, adapter_opts, opts)

      frames(product, frames)
    end)
  end

  defp frames(%{frames: :one}, frame), do: [frame]
  defp frames(%{frames: :many}, frames), do: frames

  defp requested?(%PlannedSourceRequest{} = request, observable_ids) do
    Enum.any?(request.observables, &(&1 in observable_ids))
  end
end
