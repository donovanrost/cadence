defmodule CadenceWeb.Console.SourceTelemetryController do
  @moduledoc """
  Telemetry whose source is not a spacecraft (#698): `GET …/telemetry/sources` (the sources with data),
  `…/telemetry/sources/:kind/:source_id/points` (one source's observables and their latest values) and
  `…/points/:observable_id/history`. Organization and mission come from the session; the source is
  checked against the mission's own stores. Contract: docs/apogee/api/ops.md.
  """

  use CadenceWeb, :controller

  alias Cadence.Reads.SourceTelemetry
  alias Cadence.Reads.SourceTelemetry.History
  alias CadenceWeb.Console.{Problem, WindowParams}

  @kinds SourceTelemetry.kinds()

  def index(conn, params) do
    with {:ok, window} <- window(params),
         {:ok, kind} <- optional_kind(params["kind"]),
         {:ok, limit} <- limit(params["limit"], 100),
         {:ok, page} <-
           SourceTelemetry.sources(org(conn), mission(conn), %{
             from: window.from,
             to: window.to,
             kind: kind,
             limit: limit,
             cursor: blank_to_nil(params["cursor"])
           }) do
      json(conn, %{
        data: %{from: window.from, to: window.to, sources: page.sources},
        meta: %{next_cursor: page.next_cursor}
      })
    else
      {:error, :invalid_cursor} ->
        Problem.respond(conn, :invalid_params, %{cursor: "is not a valid cursor"})

      {:error, details} ->
        Problem.respond(conn, :invalid_params, details)
    end
  end

  def points(conn, %{"kind" => kind, "source_id" => source_id} = params) do
    with {:ok, kind} <- kind(kind),
         {:ok, window} <- window(params),
         {:ok, points} <-
           SourceTelemetry.points(org(conn), mission(conn), kind, source_id, window) do
      json(conn, %{
        data: Map.merge(points, %{kind: kind, id: source_id, from: window.from, to: window.to})
      })
    else
      {:error, :source_not_found} -> Problem.respond(conn, :source_not_found)
      {:error, details} -> Problem.respond(conn, :invalid_params, details)
    end
  end

  def history(
        conn,
        %{"kind" => kind, "source_id" => source_id, "observable_id" => observable} = params
      ) do
    with {:ok, kind} <- kind(kind),
         {:ok, window} <- window(params),
         {:ok, limit} <- limit(params["limit"], 5_000),
         {:ok, history} <-
           History.load(org(conn), mission(conn), kind, source_id, observable, %{
             from: window.from,
             to: window.to,
             limit: limit
           }) do
      json(conn, %{
        data: Map.merge(history, %{kind: kind, id: source_id, from: window.from, to: window.to})
      })
    else
      {:error, :source_not_found} -> Problem.respond(conn, :source_not_found)
      {:error, :observable_not_found} -> Problem.respond(conn, :observable_not_found)
      {:error, details} -> Problem.respond(conn, :invalid_params, details)
    end
  end

  defp org(conn), do: conn.assigns.current_scope.organization_id
  defp mission(conn), do: conn.assigns.current_mission.mission_id

  defp window(params) do
    case WindowParams.parse(params, default_span_s: SourceTelemetry.default_window_s()) do
      {:ok, window} -> {:ok, Map.take(window, [:from, :to])}
      {:error, {:invalid_params, details}} -> {:error, details}
    end
  end

  defp optional_kind(blank) when blank in [nil, ""], do: {:ok, nil}
  defp optional_kind(value), do: kind(value)

  defp kind(value) when value in @kinds, do: {:ok, value}
  defp kind(_other), do: {:error, %{kind: "must be one of #{Enum.join(@kinds, ", ")}"}}

  defp limit(blank, _max) when blank in [nil, ""], do: {:ok, nil}

  defp limit(value, max) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} when n in 1..max//1 -> {:ok, n}
      _bad -> {:error, %{limit: "must be an integer from 1 to #{max}"}}
    end
  end

  defp limit(_other, _max), do: {:error, %{limit: "must be an integer"}}

  defp blank_to_nil(value) when is_binary(value) and value != "", do: value
  defp blank_to_nil(_value), do: nil
end
