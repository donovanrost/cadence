defmodule Cadence.Workspace.Dashboards.DashboardPage do
  @moduledoc """
  Authorized read model for the Ops dashboard page.

  Every save makes a new current version (`Cadence.Workspace.DashboardDefinitions.CurrentVersions`),
  so everyone sees the same dashboard. A legacy dashboard that was never made
  current is shown to authors from its latest version and reported unavailable
  to everyone else.

  The runtime spacecraft scope comes from the browser, so it is admitted only
  when it names a spacecraft of this mission.
  """
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy
  alias Cadence.Workspace.DashboardDefinitions
  alias Cadence.Workspace.DashboardDefinitions.Contracts.DashboardSummary
  alias Cadence.Workspace.Dashboards.Workspace

  @max_scope_options 1_000

  @type view :: %{
          version: 2,
          author: boolean(),
          saved: map(),
          snapshot: map() | nil,
          scope_options: [map()]
        }

  @spec load(Scope.t(), binary(), binary(), map()) :: {:ok, view()} | {:error, atom()}
  def load(%Scope{} = scope, mission, dashboard, runtime) when is_map(runtime) do
    with {:ok, options} <- scope_options(scope, mission, runtime),
         {:ok, author, snapshot} <- snapshot(scope, mission, dashboard, runtime),
         {:ok, summary} <-
           DashboardDefinitions.fetch_summary(scope.organization_id, mission, dashboard) do
      {:ok,
       %{
         version: 2,
         author: author,
         saved: saved(summary),
         snapshot: snapshot,
         scope_options: options
       }}
    else
      {:error, :invalid_scope} -> {:error, :invalid_scope}
      _ -> {:error, :unavailable}
    end
  rescue
    _ -> {:error, :unavailable}
  catch
    _, _ -> {:error, :unavailable}
  end

  def load(_, _, _, _), do: {:error, :unavailable}

  # Everyone resolves the current version. Only a legacy dashboard that was never
  # made current falls back to its latest version, and only for authors
  # (Workspace refuses :edit to everyone else).
  defp snapshot(scope, mission, dashboard, runtime) do
    case Workspace.load(scope, mission, dashboard, :view, runtime: runtime) do
      {:ok, snapshot} ->
        {:ok, snapshot.author, snapshot}

      _ ->
        case Workspace.load(scope, mission, dashboard, :edit, runtime: runtime) do
          {:ok, snapshot} -> {:ok, true, snapshot}
          _ -> unpublished(scope, mission, dashboard)
        end
    end
  end

  defp unpublished(scope, mission, dashboard) do
    case Workspace.publication_requirement(scope, mission, dashboard) do
      {:ok, requirement} -> {:ok, requirement.author, nil}
      error -> error
    end
  end

  defp saved(%DashboardSummary{} = summary) do
    %{
      version: summary.published_version || summary.latest_version || summary.document_version,
      updated_at: summary.updated_at && DateTime.to_iso8601(summary.updated_at)
    }
  end

  defp scope_options(scope, mission, runtime) do
    resource = %{organization_id: scope.organization_id, mission_id: mission}

    with :ok <- Policy.authorize(scope, :operate_mission, resource) do
      spacecraft =
        scope.organization_id
        |> Spacecraft.list_spacecraft(mission)
        |> Enum.take(@max_scope_options)
        |> Enum.map(&%{id: &1.spacecraft_id, name: &1.display_name || &1.spacecraft_id})

      selected = get_in(runtime, [:scope_context, :spacecraft_id])

      if is_nil(selected) or Enum.any?(spacecraft, &(&1.id == selected)),
        do: {:ok, spacecraft},
        else: {:error, :invalid_scope}
    end
  end
end
