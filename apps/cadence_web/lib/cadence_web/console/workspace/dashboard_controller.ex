defmodule CadenceWeb.Console.Workspace.DashboardController do
  @moduledoc """
  Dashboards for the console (owner: api-ops). Contract: docs/apogee/api/dashboards.md.

  D5 `show`: one dashboard's current version resolved for the viewer, through
  `Workspace.Dashboards.DashboardPage.load/4` with the runtime admitted by `OpsWorkspaceURL`
  (`from`/`to`, `spacecraft_id`). The snapshot is `WorkspaceSnapshot`'s map, unchanged.
  """

  use CadenceWeb, :controller
  alias Cadence.Workspace.Dashboards.DashboardPage
  alias CadenceWeb.Console.Problem
  alias CadenceWeb.Console.Workspace.DashboardRuntime

  def show(conn, %{"dashboard_id" => dashboard_id} = params) do
    scope = conn.assigns.current_scope
    mission_id = conn.assigns.current_mission.mission_id

    with {:ok, runtime} <- DashboardRuntime.admit(params),
         {:ok, view} <- DashboardPage.load(scope, mission_id, dashboard_id, runtime) do
      json(conn, %{data: body(view)})
    else
      {:error, :not_found} ->
        Problem.respond(conn, :not_found)

      {:error, :invalid_range} ->
        Problem.respond(conn, :invalid_params, %{field: "range"})

      {:error, :invalid_scope} ->
        Problem.respond(conn, :invalid_params, %{field: "spacecraft_id"})

      {:error, _unavailable} ->
        Problem.respond(conn, :dashboard_unavailable)
    end
  end

  @doc """
  The mission's spacecraft a dashboard can be scoped to, a page at a time, for a picker that
  searches: `q` (name contains it, or SCID starts with it), `limit` (1 to 50, default 20), `cursor`.
  `matched` is every match, so the picker can say "20 of 312".
  """
  def scope_spacecraft(conn, params) do
    scope = conn.assigns.current_scope
    mission_id = conn.assigns.current_mission.mission_id
    opts = [q: params["q"], limit: limit(params["limit"]), cursor: params["cursor"]]

    case DashboardPage.search_scope(scope, mission_id, opts) do
      {:ok, page} ->
        json(conn, %{
          data: %{spacecraft: page.spacecraft, matched: page.matched},
          meta: %{next_cursor: page.next_cursor}
        })

      {:error, :invalid_cursor} ->
        Problem.respond(conn, :invalid_params, %{cursor: "is not a valid cursor"})

      {:error, _unauthorized} ->
        Problem.respond(conn, :forbidden)
    end
  end

  defp limit(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} -> n
      _other -> nil
    end
  end

  defp limit(_value), do: nil

  defp body(%{summary: summary} = view) do
    %{
      dashboard: %{
        id: summary.dashboard_id,
        name: summary.name,
        description: summary.description,
        tags: summary.tags || [],
        current_version: view.saved.version,
        updated_at: view.saved.updated_at
      },
      can_edit: view.author,
      scope_options: view.scope_options,
      snapshot: view.snapshot,
      resolved_at: DateTime.utc_now()
    }
  end
end
