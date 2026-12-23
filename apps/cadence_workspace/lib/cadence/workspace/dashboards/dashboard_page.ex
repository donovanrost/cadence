defmodule Cadence.Workspace.Dashboards.DashboardPage do
  @moduledoc """
  Authorized read model for the Ops dashboard page.

  Every save makes a new current version (`Cadence.Workspace.DashboardDefinitions.CurrentVersions`),
  so everyone sees the same dashboard. A legacy dashboard that was never made
  current is shown to authors from its latest version and reported unavailable
  to everyone else.

  The runtime spacecraft scope comes from the browser, so it is admitted only
  when it names an active spacecraft of this mission, by a point lookup (never "is it in the list I
  loaded", so a spacecraft past any rank is a valid scope). `scope_options` is the first page of the
  mission's spacecraft by name (plus the selected one); `search_scope/3` pages the rest by name or SCID
  for a picker that searches.
  """
  alias Cadence.Fleet.Directory
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy
  alias Cadence.Workspace.DashboardDefinitions
  alias Cadence.Workspace.DashboardDefinitions.Contracts.DashboardSummary
  alias Cadence.Workspace.Dashboards.Workspace

  # The options a dashboard read carries: enough for a short list, never the fleet.
  @first_page 10

  @type view :: %{
          version: 2,
          author: boolean(),
          summary: DashboardSummary.t(),
          saved: map(),
          snapshot: map() | nil,
          scope_options: [%{id: binary(), name: binary(), scid: non_neg_integer() | nil}]
        }

  @type scope_page :: %{
          spacecraft: [%{id: binary(), name: binary(), scid: non_neg_integer() | nil}],
          matched: non_neg_integer(),
          next_cursor: binary() | nil
        }

  @spec load(Scope.t(), binary(), binary(), map()) :: {:ok, view()} | {:error, atom()}
  def load(%Scope{} = scope, mission, dashboard, runtime) when is_map(runtime) do
    with {:ok, summary} <- active_summary(scope, mission, dashboard),
         {:ok, options} <- scope_options(scope, mission, runtime),
         {:ok, author, snapshot} <- snapshot(scope, mission, dashboard, summary, runtime) do
      {:ok,
       %{
         version: 2,
         author: author,
         summary: summary,
         saved: saved(summary),
         snapshot: snapshot,
         scope_options: options
       }}
    else
      {:error, :invalid_scope} -> {:error, :invalid_scope}
      {:error, :not_found} -> {:error, :not_found}
      _ -> {:error, :unavailable}
    end
  rescue
    _ -> {:error, :unavailable}
  catch
    _, _ -> {:error, :unavailable}
  end

  def load(_, _, _, _), do: {:error, :unavailable}

  # Unknown, archived or another mission's dashboard.
  defp active_summary(scope, mission, dashboard) do
    case DashboardDefinitions.fetch_summary(scope.organization_id, mission, dashboard) do
      {:ok, %DashboardSummary{lifecycle_state: "active"} = summary} -> {:ok, summary}
      _missing_or_archived -> {:error, :not_found}
    end
  end

  # Everyone resolves the current version. Only a legacy dashboard that was never made
  # current has none, and then only authors see its latest version (Workspace refuses :edit
  # to everyone else). The summary says which it is, so a published dashboard is loaded once.
  defp snapshot(scope, mission, dashboard, %DashboardSummary{published_version: nil}, runtime) do
    case Workspace.load(scope, mission, dashboard, :edit, runtime: runtime) do
      {:ok, snapshot} -> {:ok, true, snapshot}
      _not_an_author -> unpublished(scope, mission, dashboard)
    end
  end

  defp snapshot(scope, mission, dashboard, %DashboardSummary{}, runtime) do
    with {:ok, snapshot} <- Workspace.load(scope, mission, dashboard, :view, runtime: runtime) do
      {:ok, snapshot.author, snapshot}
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
    with :ok <- authorize(scope, mission),
         {:ok, page} <-
           Directory.search_spacecraft(scope.organization_id, mission, limit: @first_page) do
      options = Enum.map(page.spacecraft, &option/1)

      case get_in(runtime, [:scope_context, :spacecraft_id]) do
        nil -> {:ok, options}
        selected -> with_selected(scope, mission, options, selected)
      end
    end
  end

  # The selected spacecraft is a lookup by id: valid when it is an active spacecraft of the mission,
  # on the first page or not.
  defp with_selected(scope, mission, options, selected) do
    if Enum.any?(options, &(&1.id == selected)) do
      {:ok, options}
    else
      case Directory.fetch_spacecraft(scope.organization_id, mission, selected) do
        {:ok, %{lifecycle_state: :active} = ref} -> {:ok, options ++ [option(ref)]}
        _unknown_or_archived -> {:error, :invalid_scope}
      end
    end
  end

  @doc """
  One page of the mission's active spacecraft for a scope picker: name contains `q` or SCID starts
  with it, by name then id. Options as `Directory.search_spacecraft/3` (`:q`, `:limit`, `:cursor`).
  """
  @spec search_scope(Scope.t(), binary(), keyword()) ::
          {:ok, scope_page()} | {:error, :invalid_cursor | term()}
  def search_scope(%Scope{} = scope, mission, opts) do
    with :ok <- authorize(scope, mission),
         {:ok, page} <- Directory.search_spacecraft(scope.organization_id, mission, opts) do
      {:ok, %{page | spacecraft: Enum.map(page.spacecraft, &option/1)}}
    end
  end

  defp authorize(scope, mission) do
    Policy.authorize(scope, :operate_mission, %{
      organization_id: scope.organization_id,
      mission_id: mission
    })
  end

  defp option(ref), do: %{id: ref.spacecraft_id, name: ref.display_name, scid: ref.scid}
end
