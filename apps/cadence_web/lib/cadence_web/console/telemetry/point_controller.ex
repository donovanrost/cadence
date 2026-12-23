defmodule CadenceWeb.Console.Telemetry.PointController do
  @moduledoc """
  Per-point reads for Investigate: decimated history (M10), the same window for several
  spacecraft in one read (`histories`, the sister sparks), and limit-definition
  intervals (M11). Contract: docs/apogee/api/ops.md.
  """

  use CadenceWeb, :controller

  alias Cadence.Telemetry.LimitViews, as: LimitReads
  alias Cadence.Telemetry.{PointHistory, PointInfo}
  alias CadenceWeb.Console.{Problem, WindowParams}
  alias CadenceWeb.Console.Telemetry.PointJSON

  def history(conn, %{"point_id" => point_id} = params) do
    info = PointInfo.fetch(org_id(conn), mission_id(conn), point_id)

    with {:ok, window} <- WindowParams.parse(params, max_points: true),
         {:ok, window} <- time_axis(window, params["time_axis"]),
         {:ok, window} <- one_craft(window, info.kind),
         {:ok, history} <-
           PointHistory.load(org_id(conn), mission_id(conn), point_id, window) do
      json(conn, %{data: PointJSON.history(point_id, window, history, info)})
    else
      {:error, {:invalid_params, details}} -> Problem.respond(conn, :invalid_params, details)
      {:error, _reason} -> Problem.respond(conn, :history_unavailable)
    end
  end

  @max_spacecraft 50

  def histories(conn, %{"point_id" => point_id} = params) do
    with {:ok, window} <- WindowParams.parse(params, max_points: true),
         {:ok, ids} <- spacecraft_ids(params["spacecraft_ids"]),
         {:ok, history} <-
           PointHistory.load_many(org_id(conn), mission_id(conn), point_id, ids, window) do
      json(conn, %{data: PointJSON.histories(point_id, window, history)})
    else
      {:error, {:invalid_params, details}} -> Problem.respond(conn, :invalid_params, details)
      {:error, _reason} -> Problem.respond(conn, :history_unavailable)
    end
  end

  defp spacecraft_ids(value) when is_binary(value) do
    ids = value |> String.split(",", trim: true) |> Enum.map(&String.trim/1) |> Enum.uniq()

    if ids != [] and length(ids) <= @max_spacecraft,
      do: {:ok, ids},
      else:
        {:error,
         {:invalid_params, %{spacecraft_ids: "must be 1 to #{@max_spacecraft} spacecraft ids"}}}
  end

  defp spacecraft_ids(_missing),
    do: {:error, {:invalid_params, %{spacecraft_ids: "is required"}}}

  # #696: a boolean or text point over time is one craft's value changes; two craft's interleaved
  # values mean nothing, so the spacecraft is required (a numeric or enum point keeps its buckets).
  defp one_craft(window, kind) when kind in [:boolean, :text] do
    if window.spacecraft_id,
      do: {:ok, Map.put(window, :kind, kind)},
      else:
        {:error,
         {:invalid_params,
          %{spacecraft_id: "is required to show a boolean or text point over time"}}}
  end

  defp one_craft(window, kind), do: {:ok, Map.put(window, :kind, kind)}

  # #695: `time_axis=receipt` buckets by receipt time (default generation, the native decimation).
  defp time_axis(window, blank) when blank in [nil, "", "generation"],
    do: {:ok, Map.put(window, :time_axis, :generation_time)}

  defp time_axis(window, "receipt"), do: {:ok, Map.put(window, :time_axis, :receipt_time)}

  defp time_axis(_window, _other),
    do: {:error, {:invalid_params, %{time_axis: "must be receipt or generation"}}}

  def limit_intervals(conn, %{"point_id" => point_id} = params) do
    case WindowParams.parse(params, max_span_s: nil) do
      {:ok, window} ->
        bands =
          LimitReads.definition_bands(org_id(conn), mission_id(conn), point_id,
            from_time: window.from,
            to_time: window.to,
            spacecraft_id: window.spacecraft_id
          )

        json(conn, %{data: PointJSON.limit_intervals(point_id, window, bands)})

      {:error, {:invalid_params, details}} ->
        Problem.respond(conn, :invalid_params, details)
    end
  end

  defp org_id(conn), do: conn.assigns.current_scope.organization_id
  defp mission_id(conn), do: conn.assigns.current_mission.mission_id
end
