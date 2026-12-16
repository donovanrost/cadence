defmodule CadenceWeb.Console.Commanding.CommandEncodingController do
  @moduledoc """
  A command group's Approve context, one request per screen block however many targets and
  stacked commands it has: the M24 encode preview (`GET /command-groups/:id/encodings`, the
  payload release would send for each stacked command, from each request's own model revision)
  and the A1 brief (`GET /command-groups/:id/briefs`, each argument's current value and the prior
  requests, for a page of the group's targets: `?cursor=` (the previous page's `next_cursor`), `?limit=`, `?positions=`).
  Contract: docs/apogee/api/commanding.md.
  """

  use CadenceWeb, :controller

  alias Cadence.Commanding.Queue
  alias CadenceWeb.Console.Fleet.ConfigJSON
  alias CadenceWeb.Console.Problem

  def encodings(conn, %{"command_group_id" => id}) do
    case Queue.preview_group_encoding(
           conn.assigns.current_scope,
           conn.assigns.current_mission.mission_id,
           id
         ) do
      {:ok, encodings} -> json(conn, %{data: %{encodings: ConfigJSON.encode(encodings)}})
      {:error, error} -> refuse(conn, error)
    end
  end

  def briefs(conn, %{"command_group_id" => id} = params) do
    case Queue.command_group_brief(
           conn.assigns.current_scope,
           conn.assigns.current_mission.mission_id,
           id,
           offset: integer(params["cursor"], 0),
           limit: integer(params["limit"], 40),
           positions: positions(params["positions"])
         ) do
      {:ok, %{targets: targets} = briefs} ->
        json(conn, %{
          data: %{positions: ConfigJSON.encode(briefs.positions)},
          meta: %{
            total: targets.total,
            next_cursor: targets.next_offset && Integer.to_string(targets.next_offset)
          }
        })

      {:error, error} ->
        refuse(conn, error)
    end
  end

  defp refuse(conn, :command_group_not_found), do: Problem.respond(conn, :command_group_not_found)
  defp refuse(conn, :forbidden), do: Problem.respond(conn, :forbidden)

  defp integer(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} -> n
      _other -> default
    end
  end

  defp integer(_value, default), do: default

  defp positions(value) when is_binary(value) and value != "" do
    value |> String.split(",", trim: true) |> Enum.flat_map(&List.wrap(position(&1)))
  end

  defp positions(_value), do: nil

  defp position(text) do
    case Integer.parse(String.trim(text)) do
      {n, ""} when n >= 0 -> n
      _other -> nil
    end
  end
end
