defmodule CadenceWeb.Console.Fleet.FleetController do
  @moduledoc """
  The fleet reads of the console (R50a). Contract: docs/apogee/api/ops.md.

  - `GET /api/v1/missions/:mission_id/fleet`: the mission's envelope and one worst-first page.
  - `GET .../fleet/layout`: the compact row of every spacecraft, the one whole-fleet read.
  - `GET .../fleet/ids`: the ids a filter keeps, for a target set (at most 2,000).
  - `GET .../fleet/spacecraft/:spacecraft_id`: one full row with its previous and next spacecraft
    (the id may be `scid:<n>`, `CadenceWeb.Console.Plugs.SpacecraftRef`).
  """

  use CadenceWeb, :controller

  alias Cadence.Commanding.CommandCounts
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.SpacecraftMetadata
  alias Cadence.Telemetry.MonitoredParameters
  alias Cadence.Workspace.FleetStatus
  alias CadenceWeb.Console.Fleet.FleetJSON
  alias CadenceWeb.Console.Fleet.FleetParams
  alias CadenceWeb.Console.Problem

  @max_ids 2_000

  def show(conn, params) do
    scope = conn.assigns.current_scope
    mission = conn.assigns.current_mission

    with {:ok, opts} <- FleetParams.parse(params),
         opts = in_plane_of(opts, params, scope.organization_id, mission.mission_id),
         {:ok, fleet} <- FleetStatus.page(scope.organization_id, mission.mission_id, opts) do
      commands = CommandCounts.load(scope.organization_id, mission.mission_id, scope.user.user_id)

      json(conn, %{
        data:
          FleetJSON.page(
            fleet,
            commands,
            limits_configured?(conn),
            fleet.spacecraft,
            fleet.matched,
            fleet.matched_counts
          ),
        meta: %{next_cursor: fleet.next_cursor}
      })
    else
      {:error, :invalid_cursor} ->
        Problem.respond(conn, :invalid_params, %{cursor: "is not a valid cursor"})

      {:error, {:invalid_params, details}} ->
        Problem.respond(conn, :invalid_params, details)
    end
  end

  # `plane_of=<spacecraft>` (R120): the page of that craft's plane, so the sisters panel can read it
  # at setup, by SCID, without waiting for the craft's own row. A craft with no plane has no peers:
  # an empty plane (-1) matches none.
  defp in_plane_of(opts, %{"plane_of" => id}, organization_id, mission_id)
       when is_binary(id) and id != "" do
    plane =
      case Spacecraft.fetch_spacecrafts(organization_id, mission_id, [id]) do
        {:ok, %{^id => craft}} -> SpacecraftMetadata.integer(craft.metadata, "plane")
        _none -> nil
      end

    Keyword.put(opts, :plane, plane || -1)
  end

  defp in_plane_of(opts, _params, _organization_id, _mission_id), do: opts

  def layout(conn, _params) do
    scope = conn.assigns.current_scope
    fleet = FleetStatus.layout(scope.organization_id, conn.assigns.current_mission.mission_id)
    json(conn, %{data: FleetJSON.layout(fleet)})
  end

  def ids(conn, params) do
    case FleetParams.parse(params) do
      {:ok, opts} ->
        scope = conn.assigns.current_scope

        {ids, truncated?} =
          FleetStatus.ids(
            scope.organization_id,
            conn.assigns.current_mission.mission_id,
            opts,
            @max_ids
          )

        json(conn, %{data: %{ids: ids, truncated: truncated?}})

      {:error, {:invalid_params, details}} ->
        Problem.respond(conn, :invalid_params, details)
    end
  end

  def show_one(conn, %{"spacecraft_id" => spacecraft_id}) do
    scope = conn.assigns.current_scope
    mission = conn.assigns.current_mission

    with {:ok, neighbours} <-
           Spacecraft.neighbours(scope.organization_id, mission.mission_id, spacecraft_id),
         [row] <-
           FleetStatus.rows_for(scope.organization_id, mission.mission_id, [spacecraft_id],
             contacts: true
           ) do
      json(conn, %{
        data: %{
          spacecraft: FleetJSON.spacecraft(row),
          prev: neighbours.prev,
          next: neighbours.next
        }
      })
    else
      _not_an_active_spacecraft -> Problem.respond(conn, :spacecraft_not_found)
    end
  end

  defp limits_configured?(conn) do
    MonitoredParameters.configured?(
      conn.assigns.current_scope.organization_id,
      conn.assigns.current_mission.mission_id
    )
  end
end
