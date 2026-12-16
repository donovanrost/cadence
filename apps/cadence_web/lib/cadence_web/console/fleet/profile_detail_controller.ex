defmodule CadenceWeb.Console.Fleet.ProfileDetailController do
  @moduledoc "`GET /api/v1/missions/:mission_id/profiles/:profile_id`. Contract: docs/apogee/api/setup.md."

  use CadenceWeb, :controller

  alias Cadence.Workspace.ProfileDetail
  alias CadenceWeb.Console.Fleet.ConfigJSON
  alias CadenceWeb.Console.Problem

  def show(conn, %{"profile_id" => profile_id}) do
    case ProfileDetail.load(
           conn.assigns.current_scope.organization_id,
           conn.assigns.current_mission.mission_id,
           profile_id
         ) do
      {:ok, detail} -> json(conn, %{data: ConfigJSON.encode(detail)})
      {:error, :spacecraft_type_not_found} -> Problem.respond(conn, :profile_not_found)
    end
  end
end
