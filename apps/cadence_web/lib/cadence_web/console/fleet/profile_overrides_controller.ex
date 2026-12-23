defmodule CadenceWeb.Console.Fleet.ProfileOverridesController do
  @moduledoc """
  `GET /api/v1/missions/:mission_id/profiles/:profile_id/overrides`: the profile's overrides, a
  page at a time by spacecraft name, id and path (`?cursor=`, `?limit=` 1-200, default 100;
  `?spacecraft_id=` for one spacecraft's), with the whole count in `meta.total`. Contract:
  docs/apogee/api/setup.md.
  """

  use CadenceWeb, :controller

  alias Cadence.Workspace.ProfileDetail
  alias CadenceWeb.Console.Fleet.ConfigJSON
  alias CadenceWeb.Console.Problem

  def index(conn, %{"profile_id" => profile_id} = params) do
    opts = [
      cursor: params["cursor"],
      limit: limit(params["limit"]),
      spacecraft_id: spacecraft_id(params["spacecraft_id"])
    ]

    case ProfileDetail.overrides_page(
           conn.assigns.current_scope.organization_id,
           conn.assigns.current_mission.mission_id,
           profile_id,
           opts
         ) do
      {:ok, page} ->
        json(conn, %{
          data: %{overrides: ConfigJSON.encode(page.overrides)},
          meta: %{total: page.total, next_cursor: page.next_cursor}
        })

      {:error, :spacecraft_type_not_found} ->
        Problem.respond(conn, :profile_not_found)

      {:error, :invalid_cursor} ->
        Problem.respond(conn, :invalid_params, %{cursor: "is not a valid cursor"})
    end
  end

  defp limit(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} -> n
      _other -> nil
    end
  end

  defp limit(_value), do: nil

  defp spacecraft_id(value) when is_binary(value) and value != "", do: value
  defp spacecraft_id(_value), do: nil
end
