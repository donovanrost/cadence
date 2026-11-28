defmodule CadenceWeb.Console.ObservationController do
  @moduledoc """
  `GET /api/v1/missions/:mission_id/telemetry/points/:point_id/observations` (#695): a point's raw
  observations, newest first, keyset-paged. Contract: docs/apogee/api/ops.md.
  """

  use CadenceWeb, :controller

  alias Cadence.Reads.{PointInfo, RawObservations}
  alias CadenceWeb.Console.{Problem, RealmParams, WindowParams}

  @axes %{"receipt" => :receipt_time, "generation" => :generation_time}
  @validity RawObservations.validity_states()

  def index(conn, %{"point_id" => point_id} = params) do
    org = conn.assigns.current_scope.organization_id
    mission = conn.assigns.current_mission.mission_id

    with {:ok, filters} <- filters(params),
         {:ok, realm} <- RealmParams.resolve(conn, params),
         filters = Map.merge(filters, %{realm: realm.realm, replay_run_id: realm.replay_run_id}),
         {:ok, page} <- RawObservations.load(org, mission, point_id, filters) do
      info = PointInfo.fetch(org, mission, point_id)

      json(conn, %{
        data: %{
          point_id: point_id,
          unit: info && info.unit,
          from: filters.from,
          to: filters.to,
          time_axis: if(filters.time_axis == :generation_time, do: "generation", else: "receipt"),
          source: RealmParams.source(realm),
          observations: page.observations
        },
        meta: %{next_cursor: page.next_cursor}
      })
    else
      {:error, :invalid_cursor} ->
        Problem.respond(conn, :invalid_params, %{cursor: "is not a valid cursor"})

      {:error, :unavailable} ->
        Problem.respond(conn, :history_unavailable)

      {:error, :replay_run_not_found} ->
        Problem.respond(conn, :replay_run_not_found)

      {:error, {:invalid_params, details}} ->
        Problem.respond(conn, :invalid_params, details)

      {:error, details} when is_map(details) ->
        Problem.respond(conn, :invalid_params, details)
    end
  end

  defp filters(params) do
    with {:ok, window} <- WindowParams.parse(params),
         {:ok, axis} <- axis(params["time_axis"]),
         {:ok, validity} <- validity(params["validity"]),
         {:ok, limit} <- limit(params["limit"]) do
      {:ok,
       %{
         from: window.from,
         to: window.to,
         spacecraft_id: window.spacecraft_id,
         time_axis: axis,
         validity: validity,
         limit: limit,
         cursor: blank_to_nil(params["cursor"])
       }}
    else
      {:error, {:invalid_params, details}} -> {:error, details}
      {:error, details} -> {:error, details}
    end
  end

  defp axis(blank) when blank in [nil, ""], do: {:ok, :receipt_time}

  defp axis(value) when is_binary(value) do
    case Map.fetch(@axes, value) do
      {:ok, axis} -> {:ok, axis}
      :error -> {:error, %{time_axis: "must be receipt or generation"}}
    end
  end

  defp axis(_other), do: {:error, %{time_axis: "must be receipt or generation"}}

  defp validity(blank) when blank in [nil, ""], do: {:ok, nil}

  defp validity(value) when is_binary(value) do
    states = value |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

    case Enum.reject(states, &(&1 in @validity)) do
      [] -> {:ok, Enum.uniq(states)}
      unknown -> {:error, %{validity: "unknown validity: #{Enum.join(unknown, ", ")}"}}
    end
  end

  defp validity(_other), do: {:error, %{validity: "must be a comma-separated list"}}

  defp limit(blank) when blank in [nil, ""], do: {:ok, nil}

  defp limit(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} when n in 1..200 -> {:ok, n}
      _bad -> {:error, %{limit: "must be an integer from 1 to 200"}}
    end
  end

  defp limit(_other), do: {:error, %{limit: "must be an integer"}}

  defp blank_to_nil(value) when is_binary(value) and value != "", do: value
  defp blank_to_nil(_value), do: nil
end
