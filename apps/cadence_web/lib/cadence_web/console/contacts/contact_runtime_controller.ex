defmodule CadenceWeb.Console.Contacts.ContactRuntimeController do
  @moduledoc """
  Live realized-contact and path runtime snapshots. A snapshot is a read: it starts nothing
  (#1291), so a mission runtime, contact or path that isn't running answers 404 saying which.
  """

  use CadenceWeb, :controller

  alias Cadence.MissionRuntime.Engine
  alias Cadence.Platform.Policy
  alias CadenceWeb.Console.Contacts.ContactRuntimeJSON
  alias CadenceWeb.Console.Problem

  def runtime(conn, %{"realized_contact_id" => contact_id}) do
    mission_id = conn.assigns.current_mission.mission_id

    case authorize(conn, mission_id) do
      :ok ->
        mission_id
        |> Engine.realized_contact_snapshot(contact_id)
        |> respond(conn, &ContactRuntimeJSON.realized_contact_runtime_snapshot/1)

      {:error, reason} ->
        Problem.respond(conn, reason)
    end
  end

  def path_runtime(conn, %{"realized_contact_id" => contact_id, "path_id" => path_id}) do
    mission_id = conn.assigns.current_mission.mission_id

    case authorize(conn, mission_id) do
      :ok ->
        mission_id
        |> Engine.path_runtime_snapshot(contact_id, path_id)
        |> respond(conn, &ContactRuntimeJSON.path_runtime_snapshot/1)

      {:error, reason} ->
        Problem.respond(conn, reason)
    end
  end

  defp authorize(conn, mission_id) do
    scope = conn.assigns.current_scope

    Policy.authorize(scope, :manage_mission, %{
      organization_id: scope.organization_id,
      mission_id: mission_id
    })
  end

  defp respond({:ok, snapshot}, conn, render), do: json(conn, %{data: render.(snapshot)})
  defp respond({:error, reason}, conn, _render), do: Problem.respond(conn, problem(reason))

  # What isn't running says so; anything else (a runtime too busy to answer, or gone mid-read) is
  # unavailable, never a raw runtime reason.
  defp problem(:mission_runtime_not_running), do: :mission_runtime_not_running
  defp problem(:realized_contact_runtime_not_running), do: :realized_contact_runtime_not_running
  defp problem({:path_runtime_not_running, _path_id}), do: :path_runtime_not_running
  defp problem(_reason), do: :runtime_snapshot_unavailable
end
