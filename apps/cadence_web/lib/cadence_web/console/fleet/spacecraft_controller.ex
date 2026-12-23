defmodule CadenceWeb.Console.Fleet.SpacecraftController do
  @moduledoc """
  `GET /api/v1/missions/:mission_id/spacecraft` (#796) and `…/spacecraft/names` (#847). Contract:
  docs/apogee/api/setup.md.
  """

  use CadenceWeb, :controller

  alias Cadence.Fleet.SpacecraftNames
  alias Cadence.Workspace.SpacecraftDirectory
  alias CadenceWeb.Console.Problem

  @doc """
  The directory a page at a time (#796): `?cursor=`, `?limit=` (1-500, default 200) and `?q=` (name
  or profile name contains it, or the SCID starts with it), sorted by name then id. `{data:
  {spacecraft, summary, telemetry, scids_in_use, next_free_scid}, meta: {next_cursor}}`; `summary`
  counts the whole mission.
  """
  def index(conn, params) do
    opts = [cursor: params["cursor"], limit: limit(params["limit"]), q: params["q"]]

    case SpacecraftDirectory.page(org(conn), mission(conn), opts) do
      {:ok, page} ->
        {next_cursor, data} = Map.pop(page, :next_cursor)
        json(conn, %{data: data, meta: %{next_cursor: next_cursor}})

      {:error, :invalid_cursor} ->
        Problem.respond(conn, :invalid_params, %{cursor: "is not a valid cursor"})
    end
  end

  @doc """
  Spacecraft names and SCIDs (#847): `?ids=a,b` or `?scids=312,313` for at most 100 known craft
  (unknown ones are absent, archived ones are named), `?q=` a page of the active craft whose name
  contains it or whose SCID starts with it (`?limit=` 1-50, default 20, `?cursor=`; `matched` counts
  every match; no `q` is "all", paged, never the whole mission at once), sorted by name then id. All are `{data: {names: [{id, name, scid}]}, meta: {next_cursor}}`; a search adds
  `data.matched`.
  """
  def names(conn, %{"ids" => ids}) when is_binary(ids) do
    case SpacecraftNames.by_ids(org(conn), mission(conn), String.split(ids, ",", trim: true)) do
      {:ok, names} -> json(conn, %{data: %{names: names}, meta: %{next_cursor: nil}})
      {:error, {:invalid_params, details}} -> Problem.respond(conn, :invalid_params, details)
    end
  end

  def names(conn, %{"scids" => scids}) when is_binary(scids) do
    with {:ok, scids} <- scid_list(scids),
         {:ok, names} <- SpacecraftNames.by_scids(org(conn), mission(conn), scids) do
      json(conn, %{data: %{names: names}, meta: %{next_cursor: nil}})
    else
      {:error, {:invalid_params, details}} -> Problem.respond(conn, :invalid_params, details)
    end
  end

  def names(conn, params) do
    opts = [limit: limit(params["limit"]), cursor: params["cursor"]]
    q = if is_binary(params["q"]), do: params["q"], else: ""

    case SpacecraftNames.search(org(conn), mission(conn), q, opts) do
      {:ok, page} ->
        json(conn, %{
          data: %{names: page.names, matched: page.matched},
          meta: %{next_cursor: page.next_cursor}
        })

      {:error, :invalid_cursor} ->
        Problem.respond(conn, :invalid_params, %{cursor: "is not a valid cursor"})
    end
  end

  defp scid_list(text) do
    parsed = text |> String.split(",", trim: true) |> Enum.map(&Integer.parse/1)

    if Enum.all?(parsed, &match?({n, ""} when n >= 0, &1)),
      do: {:ok, Enum.map(parsed, &elem(&1, 0))},
      else: {:error, {:invalid_params, %{"scids" => "must be SCIDs"}}}
  end

  defp limit(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} -> n
      _other -> nil
    end
  end

  defp limit(_value), do: nil

  defp org(conn), do: conn.assigns.current_scope.organization_id
  defp mission(conn), do: conn.assigns.current_mission.mission_id
end
