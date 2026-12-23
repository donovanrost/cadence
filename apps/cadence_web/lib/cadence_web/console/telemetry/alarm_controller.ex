defmodule CadenceWeb.Console.Telemetry.AlarmController do
  @moduledoc "`GET /api/v1/missions/:mission_id/alarms`. Contract: docs/apogee/api/ops.md."

  use CadenceWeb, :controller

  import Cadence.Platform.Params, only: [blank_to_nil: 1]

  alias Cadence.Telemetry.AlarmList
  alias CadenceWeb.Console.Problem
  alias CadenceWeb.Console.Telemetry.AlarmJSON

  @states ~w(active nominal all)
  @severities ~w(critical caution)

  def index(conn, params) do
    case filters(params) do
      {:ok, filters} -> list(conn, params, filters)
      {:error, details} -> Problem.respond(conn, :invalid_params, details)
    end
  end

  defp list(conn, params, filters) do
    organization_id = conn.assigns.current_scope.organization_id
    mission_id = conn.assigns.current_mission.mission_id
    {filters, scoped} = sisters(filters, params, organization_id, mission_id)

    case AlarmList.load(organization_id, mission_id, filters) do
      {:ok, list} ->
        data = AlarmJSON.list(list)
        data = if scoped, do: Map.put(data, :scoped_point_id, scoped), else: data
        json(conn, %{data: data, meta: %{next_cursor: list.next_cursor}})

      {:error, :invalid_cursor} ->
        Problem.respond(conn, :invalid_params, %{cursor: "is not a valid cursor"})
    end
  end

  # `sisters_of=<spacecraft>` (R120): the craft's plane, the point of its alarm (`alarm` and `point`
  # name which, as the alarm context does), the craft itself left out. A craft with no alarm or no
  # plane has no sisters: an empty plane (-1) matches nothing.
  defp sisters(filters, %{"sisters_of" => craft} = params, organization_id, mission_id)
       when is_binary(craft) and craft != "" do
    hints = %{alarm: blank_to_nil(params["alarm"]), point: blank_to_nil(params["point"])}

    case AlarmList.sister_scope(organization_id, mission_id, craft, hints) do
      {:ok, %{plane: plane, point_id: point_id}} ->
        {Map.merge(filters, %{plane: plane, point_id: point_id, exclude_spacecraft_id: craft}),
         point_id}

      :none ->
        {Map.merge(filters, %{plane: -1, exclude_spacecraft_id: craft}), ""}
    end
  end

  defp sisters(filters, _params, _organization_id, _mission_id), do: {filters, nil}

  defp filters(params) do
    state = Map.get(params, "state", "active")
    severity = Map.get(params, "severity")

    errors =
      %{}
      |> put_error(state not in @states, :state, "must be one of #{Enum.join(@states, ", ")}")
      |> put_error(
        not is_nil(severity) and severity not in @severities,
        :severity,
        "must be one of #{Enum.join(@severities, ", ")}"
      )

    {plane, errors} = integer_param(params, "plane", 0..9_999, errors)
    {limit, errors} = integer_param(params, "limit", 1..200, errors)

    if errors == %{} do
      {:ok,
       %{
         state: state,
         severity: severity,
         spacecraft_id: blank_to_nil(params["spacecraft_id"]),
         query: blank_to_nil(params["q"]),
         point_id: blank_to_nil(params["point_id"]),
         exclude_spacecraft_id: blank_to_nil(params["exclude_spacecraft_id"]),
         plane: plane,
         limit: limit,
         cursor: blank_to_nil(params["cursor"])
       }}
    else
      {:error, errors}
    end
  end

  # An optional integer in `range`; a bad one is an error naming the range.
  defp integer_param(params, key, range, errors) do
    case params[key] do
      blank when blank in [nil, ""] ->
        {nil, errors}

      value when is_binary(value) ->
        case parse_in(value, range) do
          {:ok, n} -> {n, errors}
          :error -> {nil, out_of_range(errors, key, range)}
        end

      _other ->
        {nil, Map.put(errors, key, "must be an integer")}
    end
  end

  defp parse_in(value, range) do
    with {n, ""} <- Integer.parse(value),
         true <- n in range do
      {:ok, n}
    else
      _bad -> :error
    end
  end

  defp out_of_range(errors, key, range),
    do: Map.put(errors, key, "must be an integer from #{range.first} to #{range.last}")

  defp put_error(errors, true, key, message), do: Map.put(errors, key, message)
  defp put_error(errors, false, _key, _message), do: errors
end
