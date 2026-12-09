defmodule CadenceWeb.Console.RealmParams do
  @moduledoc """
  `realm` and `replay_run_id` on the Telemetry sample reads (#697): the history, the raw observations
  and the points' latest values. The realm defaults to `flight`; a replay names its run, which must
  be this mission's (another tenant's run is `404 replay_run_not_found`). Contract:
  docs/apogee/api/ops.md.
  """

  alias Cadence.Reads.TelemetryRealm

  @spec resolve(Plug.Conn.t(), map()) ::
          {:ok, TelemetryRealm.t()}
          | {:error, {:invalid_params, map()} | :replay_run_not_found}
  def resolve(conn, params) do
    TelemetryRealm.resolve(
      conn.assigns.current_scope.organization_id,
      conn.assigns.current_mission.mission_id,
      params["realm"],
      params["replay_run_id"]
    )
  end

  @doc "The descriptor a response carries (`source`)."
  @spec source(TelemetryRealm.t()) :: map()
  def source(realm), do: TelemetryRealm.source(realm)
end
