defmodule Cadence.Workspace.Dashboards.ResolveRequestHydrator do
  @moduledoc """
  Persistence boundary that materializes dashboard library references.

  Hydration may read pinned dashboard-library versions from the repository.
  Planning consumes the resulting `HydratedResolveRequest` and does not perform
  this persistence step itself.
  """
  alias Cadence.Workspace.DashboardDefinitions
  alias Cadence.Workspace.DashboardDefinitions.Contracts.Document
  alias Cadence.Workspace.Dashboards.{DashboardResolveRequest, HydratedResolveRequest}

  @spec hydrate(DashboardResolveRequest.t()) :: HydratedResolveRequest.t()
  def hydrate(%DashboardResolveRequest{} = request) do
    request = DashboardResolveRequest.normalize(request)

    request
    |> hydrate_document()
    |> HydratedResolveRequest.new!()
  end

  defp hydrate_document(%DashboardResolveRequest{document: %Document{} = document} = request) do
    %DashboardResolveRequest{
      request
      | document: DashboardDefinitions.resolve_library_placements(document)
    }
  end

  defp hydrate_document(%DashboardResolveRequest{} = request), do: request
end
