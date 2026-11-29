defmodule CadenceWeb.Console.CatalogCompositionController do
  @moduledoc "Mission composition reads in the console API."

  use CadenceWeb, :controller

  alias Cadence.Configuration.Access
  alias Cadence.Reads.CatalogCompositionPages
  alias CadenceWeb.Console.{ConfigJSON, Problem}

  def layers(conn, params), do: page(conn, params, :layers, &CatalogCompositionPages.layers/3)

  def index(conn, params),
    do: page(conn, params, :compositions, &CatalogCompositionPages.compositions/3)

  def rekey(conn, params), do: page(conn, params, :identities, &CatalogCompositionPages.rekey/3)

  def show(conn, %{"composition_id" => id}) do
    read(conn, fn org, mission ->
      with {:ok, composition} <- CatalogCompositionPages.composition(org, mission, id) do
        {:ok, %{data: ConfigJSON.encode(composition)}}
      end
    end)
  end

  defp page(conn, params, key, load) do
    read(conn, fn org, mission ->
      with {:ok, result} <- load.(org, mission, params) do
        {:ok,
         %{
           data: %{key => ConfigJSON.encode(Map.fetch!(result, key))},
           meta: %{total: result.total, next_cursor: result.next_cursor}
         }}
      end
    end)
  end

  defp read(conn, load) do
    mission = conn.assigns.current_mission

    if Access.allowed?(conn.assigns.current_scope, mission, :stage) do
      case load.(mission.organization_id, mission.mission_id) do
        {:ok, payload} -> json(conn, payload)
        {:error, {code, details}} -> Problem.respond(conn, code, details)
        {:error, code} -> Problem.respond(conn, code)
      end
    else
      Problem.respond(conn, :forbidden)
    end
  end
end
