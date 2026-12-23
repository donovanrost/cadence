defmodule CadenceWeb.Console.Telemetry.AlarmContextController do
  @moduledoc """
  `GET /api/v1/missions/:mission_id/spacecraft/:spacecraft_id/alarm-context` (QA-9401): what the
  Investigate, History and phone alarm screens read once they know the point, in one request
  (`Cadence.Telemetry.AlarmContext`). `spacecraft_id` is an id or `scid:<n>` (`SpacecraftRef`).

  Params: `subject` (`alarm`, the default, or `episode`); for `alarm` the trend window as the
  history read takes it (`from`, `to`, `max_points`) and the hints `alarm` and `point`, and
  `sisters=1`; for `episode` the hint `episode` and `max_points`.
  """

  use CadenceWeb, :controller

  import Cadence.Platform.Params, only: [blank_to_nil: 1]

  alias Cadence.Telemetry.AlarmContext
  alias CadenceWeb.Console.{Problem, WindowParams}
  alias CadenceWeb.Console.Telemetry.AlarmContextJSON

  @max_points 2_000
  @default_points 400

  def show(conn, %{"spacecraft_id" => spacecraft_id} = params) do
    with {:ok, opts} <- options(params, spacecraft_id),
         {:ok, context} <-
           AlarmContext.load(
             conn.assigns.current_scope,
             conn.assigns.current_mission.mission_id,
             spacecraft_id,
             opts
           ) do
      json(conn, %{data: AlarmContextJSON.render(context)})
    else
      {:error, {:invalid_params, details}} ->
        Problem.respond(conn, :invalid_params, details)

      {:error, reason} when reason in [:forbidden, :mission_not_found] ->
        Problem.respond(conn, reason)

      {:error, _reason} ->
        Problem.respond(conn, :alarms_unavailable)
    end
  end

  defp options(%{"subject" => "episode"} = params, _spacecraft_id) do
    with {:ok, max_points} <- max_points(params["max_points"]) do
      {:ok,
       %{subject: :episode, episode: blank_to_nil(params["episode"]), max_points: max_points}}
    end
  end

  defp options(%{"subject" => subject}, _spacecraft_id) when subject not in ["", "alarm"],
    do: {:error, {:invalid_params, %{subject: "must be alarm or episode"}}}

  defp options(params, spacecraft_id) do
    with {:ok, window} <- WindowParams.parse(params, max_points: true) do
      {:ok,
       %{
         subject: :alarm,
         window: %{window | spacecraft_id: spacecraft_id},
         alarm: blank_to_nil(params["alarm"]),
         point: blank_to_nil(params["point"]),
         sisters: params["sisters"] in ["1", "true", "panel"],
         sparks: params["sisters"] == "panel"
       }}
    end
  end

  defp max_points(nil), do: {:ok, @default_points}

  defp max_points(value) do
    case Integer.parse(to_string(value)) do
      {n, ""} when n > 0 and n <= @max_points ->
        {:ok, n}

      _other ->
        {:error, {:invalid_params, %{max_points: "must be an integer from 1 to #{@max_points}"}}}
    end
  end
end
