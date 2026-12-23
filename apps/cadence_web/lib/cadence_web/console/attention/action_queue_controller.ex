defmodule CadenceWeb.Console.Attention.ActionQueueController do
  @moduledoc "`GET /api/v1/missions/:mission_id/action-queue`. Contract: docs/apogee/api/ops.md."

  use CadenceWeb, :controller

  alias Cadence.Attention.Issues
  alias Cadence.Contacts.AttentionObject
  alias Cadence.Platform.ReadMemo
  alias CadenceWeb.Console.Attention.ActionQueueJSON
  alias CadenceWeb.Console.Problem

  def show(conn, _params) do
    scope = conn.assigns.current_scope
    mission_id = conn.assigns.current_mission.mission_id

    # One memo for the load and the names of what resolved, so the stations and providers they
    # share with the sources are read once.
    result =
      ReadMemo.with_memo(fn ->
        with {:ok, loaded} <- Issues.load(scope, mission_id, members: true),
             do: {:ok, loaded, resolved(scope, mission_id, loaded)}
      end)

    case result do
      {:ok, loaded, resolved} -> json(conn, %{data: ActionQueueJSON.queue(loaded, resolved)})
      {:error, reason} -> Problem.respond(conn, reason)
    end
  end

  # The fade-out entries, named: stations and providers are looked up only when something resolved.
  defp resolved(_scope, _mission_id, %{resolved: []}), do: []

  defp resolved(scope, mission_id, %{resolved: resolved}) do
    names = AttentionObject.lookups(scope.organization_id, mission_id)
    Enum.map(resolved, &AttentionObject.resolved(&1, names))
  end
end
