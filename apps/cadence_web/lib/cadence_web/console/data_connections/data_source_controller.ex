defmodule CadenceWeb.Console.DataConnections.DataSourceController do
  @moduledoc """
  D1, `GET /api/v1/missions/:mission_id/data-sources`. Contract:
  docs/apogee/api/setup.md.
  """

  use CadenceWeb, :controller

  alias Cadence.DataConnections.DataSourceDirectory
  alias CadenceWeb.Console.DataConnections.DataSourceWritesController
  alias CadenceWeb.Console.Fleet.ConfigJSON

  def index(conn, _params) do
    sources =
      DataSourceDirectory.list(
        conn.assigns.current_scope.organization_id,
        conn.assigns.current_mission.mission_id
      )

    permissions =
      DataSourceWritesController.permissions(
        conn.assigns.current_scope,
        conn.assigns.current_mission.mission_id
      )

    json(conn, %{data: ConfigJSON.encode(%{sources: sources, permissions: permissions})})
  end
end
