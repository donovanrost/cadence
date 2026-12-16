defmodule CadenceWeb.Console.Attention.ActionQueueController do
  @moduledoc "`GET /api/v1/missions/:mission_id/action-queue`. Contract: docs/apogee/api/ops.md."

  use CadenceWeb, :controller

  alias Cadence.Attention.Issues
  alias Cadence.Contacts.AttentionObject
  alias CadenceWeb.Console.Attention.ActionQueueJSON
  alias CadenceWeb.Console.Problem

  def show(conn, _params) do
    scope = conn.assigns.current_scope
    mission_id = conn.assigns.current_mission.mission_id

    case Issues.load(scope, mission_id, members: true) do
      {:ok, loaded} ->
        json(conn, %{data: ActionQueueJSON.queue(loaded, resolved(scope, mission_id, loaded))})

      {:error, reason} ->
        Problem.respond(conn, reason)
    end
  end

  # The fade-out entries, named: stations and providers are looked up only when something resolved.
  defp resolved(_scope, _mission_id, %{resolved: []}), do: []

  defp resolved(scope, mission_id, %{resolved: resolved}) do
    names = AttentionObject.lookups(scope.organization_id, mission_id)
    Enum.map(resolved, &AttentionObject.resolved(&1, names))
  end
end
