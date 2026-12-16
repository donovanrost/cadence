defmodule CadenceWeb.Console.Telemetry.ProtocolAnomalyController do
  @moduledoc """
  `GET /api/v1/missions/:mission_id/protocol-anomalies` (a newest-first page), `…/summary` (grouped
  by kind and cause) and `…/open-refusals` (#1211). Contract: docs/apogee/api/ops.md.
  """

  use CadenceWeb, :controller

  import Cadence.Platform.Params, only: [blank_to_nil: 1]

  alias Cadence.MissionRuntime.Protocol.Contracts.ProtocolAnomaly
  alias Cadence.MissionRuntime.ProtocolAnomalies
  alias Cadence.Telemetry.RelayRefusalAttention.OpenRefusals
  alias CadenceWeb.Console.{Problem, WindowParams}
  alias CadenceWeb.Console.Telemetry.ProtocolAnomalyJSON

  @kinds Enum.map(ProtocolAnomaly.kinds(), &Atom.to_string/1)
  @window_s 24 * 3600

  def index(conn, params) do
    with {:ok, filters} <- filters(params),
         {:ok, page} <- ProtocolAnomalies.list(org(conn), mission(conn), filters) do
      json(conn, %{
        data: ProtocolAnomalyJSON.list(page),
        meta: %{next_cursor: page.next_cursor}
      })
    else
      {:error, :invalid_cursor} ->
        Problem.respond(conn, :invalid_params, %{cursor: "is not a valid cursor"})

      {:error, details} ->
        Problem.respond(conn, :invalid_params, details)
    end
  end

  def summary(conn, params) do
    case window(params) do
      {:ok, window} ->
        json(conn, %{
          data:
            ProtocolAnomalyJSON.summary(
              ProtocolAnomalies.summary(org(conn), mission(conn), window)
            )
        })

      {:error, details} ->
        Problem.respond(conn, :invalid_params, details)
    end
  end

  def open_refusals(conn, _params) do
    json(conn, %{
      data: ProtocolAnomalyJSON.open_refusals(OpenRefusals.load(org(conn), mission(conn)))
    })
  end

  defp org(conn), do: conn.assigns.current_scope.organization_id
  defp mission(conn), do: conn.assigns.current_mission.mission_id

  defp window(params) do
    case WindowParams.parse(params, default_span_s: @window_s) do
      {:ok, window} -> {:ok, Map.take(window, [:from, :to])}
      {:error, {:invalid_params, details}} -> {:error, details}
    end
  end

  defp filters(params) do
    with {:ok, window} <- window(params),
         {:ok, kinds} <- kinds(params["kind"]),
         {:ok, limit} <- limit(params["limit"]) do
      {:ok,
       Map.merge(window, %{
         kinds: kinds,
         limit: limit,
         spacecraft_id: blank_to_nil(params["spacecraft_id"]),
         source_endpoint_id: blank_to_nil(params["source_endpoint_id"]),
         cursor: blank_to_nil(params["cursor"])
       })}
    end
  end

  # One or more kinds, comma-separated; each from the closed vocabulary.
  defp kinds(nil), do: {:ok, nil}
  defp kinds(""), do: {:ok, nil}

  defp kinds(value) when is_binary(value) do
    kinds = value |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

    case Enum.reject(kinds, &(&1 in @kinds)) do
      [] -> {:ok, kinds}
      unknown -> {:error, %{kind: "unknown kind: #{Enum.join(unknown, ", ")}"}}
    end
  end

  defp kinds(_other), do: {:error, %{kind: "must be a comma-separated list of kinds"}}

  defp limit(blank) when blank in [nil, ""], do: {:ok, nil}

  defp limit(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} when n in 1..200 -> {:ok, n}
      _bad -> {:error, %{limit: "must be an integer from 1 to 200"}}
    end
  end

  defp limit(_other), do: {:error, %{limit: "must be an integer"}}
end
