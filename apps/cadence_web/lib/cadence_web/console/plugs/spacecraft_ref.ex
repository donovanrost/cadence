defmodule CadenceWeb.Console.Plugs.SpacecraftRef do
  @moduledoc """
  A spacecraft path segment (or the `spacecraft_id` query or the `target` filter of a list read, R50c, R117) is an id or
  `scid:<n>` (R50a): the console knows a spacecraft by SCID
  (it is what the URL and the operator say), so the detail screen asks for it directly instead of
  looking the id up first.

  Runs after `MissionScope`. When `:spacecraft_id` or `target` is `scid:<n>` it is resolved in the mission with
  one indexed read of the fleet directory and replaced by the spacecraft's id in the params, so no
  controller changes. A SCID no spacecraft holds, or text after `scid:` that is not a number, is
  `spacecraft_not_found`. Any other value passes through untouched (an id never starts with
  `scid:`).
  """

  import Plug.Conn

  alias Cadence.Fleet.Directory
  alias CadenceWeb.Console.Problem

  def init(opts), do: opts

  # `spacecraft_id` (a path segment or a list's query) and `target` (the Commands list's filter, R117)
  # both name a spacecraft; so do `plane_of` (the fleet page of that craft's plane) and `sisters_of` (the
  # alarms of its plane on its alarm's point), R120, which let the sisters panel read at setup.
  @keys ~w(spacecraft_id target plane_of sisters_of)

  def call(conn, _opts) do
    Enum.reduce_while(@keys, conn, fn key, conn ->
      case resolve_param(conn, key) do
        :unchanged -> {:cont, conn}
        {:ok, id} -> {:cont, put_param(conn, key, id)}
        :error -> {:halt, conn |> Problem.respond(:spacecraft_not_found) |> halt()}
      end
    end)
  end

  defp resolve_param(%Plug.Conn{params: params} = conn, key) do
    case params do
      %{^key => "scid:" <> text} -> resolve(conn, text)
      _other -> :unchanged
    end
  end

  defp resolve(conn, text) do
    with {scid, ""} when scid >= 0 <- Integer.parse(text),
         %{^scid => ref} <-
           Directory.spacecraft_by_scids(
             conn.assigns.current_scope.organization_id,
             conn.assigns.current_mission.mission_id,
             [scid]
           ) do
      {:ok, ref.spacecraft_id}
    else
      _unknown -> :error
    end
  end

  # The id replaces the ref wherever the request put it: the path segment, the query, or both.
  defp put_param(conn, key, value) do
    path_params =
      if Map.has_key?(conn.path_params, key),
        do: Map.put(conn.path_params, key, value),
        else: conn.path_params

    %{conn | path_params: path_params, params: Map.put(conn.params, key, value)}
  end
end
