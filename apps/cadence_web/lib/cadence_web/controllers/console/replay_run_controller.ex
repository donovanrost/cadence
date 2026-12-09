defmodule CadenceWeb.Console.ReplayRunController do
  @moduledoc """
  `GET /api/v1/missions/:mission_id/replay-runs` (#697): the mission's replay runs, newest first, for
  the picker a Telemetry chart reads a replay through. Organization and mission scoped from the
  session. Contract: docs/apogee/api/ops.md.
  """

  use CadenceWeb, :controller

  alias Cadence.Reads.{Replay, TelemetryRealm}
  alias CadenceWeb.Console.{Problem, WireValue}

  @default_limit 25
  @max_limit 100

  def index(conn, params) do
    case limit(params["limit"]) do
      {:ok, limit} ->
        runs =
          Replay.list_runs(
            conn.assigns.current_scope.organization_id,
            conn.assigns.current_mission.mission_id,
            limit: limit
          )

        json(conn, %{data: %{runs: Enum.map(runs, &run/1)}})

      {:error, details} ->
        Problem.respond(conn, :invalid_params, details)
    end
  end

  defp run(run) do
    %{
      id: run.replay_run_id,
      label: TelemetryRealm.label(run),
      status: to_string(run.status),
      started_at: run.started_at,
      completed_at: run.completed_at,
      binding_set_version: run.binding_set_version,
      evidence_count: run.replayed_evidence_count,
      packet_count: run.replayed_packet_count,
      sample_count: run.replayed_sample_count,
      failure: if(run.status == :failed, do: WireValue.encode(run.failure_reason))
    }
  end

  defp limit(blank) when blank in [nil, ""], do: {:ok, @default_limit}

  defp limit(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} when n in 1..@max_limit -> {:ok, n}
      _bad -> {:error, %{limit: "must be an integer from 1 to #{@max_limit}"}}
    end
  end

  defp limit(_other), do: {:error, %{limit: "must be an integer"}}
end
