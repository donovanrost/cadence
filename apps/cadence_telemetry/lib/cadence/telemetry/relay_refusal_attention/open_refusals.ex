defmodule Cadence.Telemetry.RelayRefusalAttention.OpenRefusals do
  @moduledoc """
  Which origin craft are refused through which relay *now* (#1211), for an attention item: the
  `relay_origin_unavailable` refusals the relay hand-off wrote (#1078 E1b, #1190).

  A (craft, relay endpoint) is **open** when its latest refusal is within the open window
  (`config :cadence_telemetry, :relay_refusal_open_window_s`, default 900: longer than the breaker's cooldown
  plus one retry window) **and** the craft has not been heard since that refusal (its newest receipt,
  the one the fleet read uses (`TelemetryReceipts`), is not after it), so it closes by itself once the craft's packets
  are handed over again.

  Derived from the rows, not from the breaker (which is node-local): a craft refused longer ago
  than the window reads as closed until its next refusal, even if its partition is still down, and
  "heard" is through any link. One grouped query and the receipts the Fleet read already keeps,
  however many spacecraft.
  """

  import Ecto.Query

  alias Cadence.MissionRuntime.ProtocolAnomalies.Names
  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.TelemetryReceipts

  @default_window_s 900
  @cap 200

  @spec load(binary(), binary()) :: map()
  def load(organization_id, mission_id) do
    now = DateTime.utc_now()

    window =
      Application.get_env(:cadence_telemetry, :relay_refusal_open_window_s, @default_window_s)

    since = DateTime.add(now, -window, :second)
    {received, status} = TelemetryReceipts.last_received_with_status(organization_id, mission_id)

    open =
      organization_id
      |> refusals(mission_id, since)
      |> Enum.reject(&heard_since?(&1, received))
      |> Enum.sort_by(& &1.last_refused_at, {:desc, DateTime})

    shown = Enum.take(open, @cap)

    names =
      Names.load(
        organization_id,
        mission_id,
        Enum.map(shown, & &1.spacecraft_id),
        Enum.map(shown, & &1.relay_endpoint_id)
      )

    %{
      observed_at: now,
      window_s: window,
      receipts: status,
      truncated: length(open) > @cap,
      refusals: Enum.map(shown, &row(&1, names))
    }
  end

  defp refusals(organization_id, mission_id, since) do
    Repo.all(
      from(a in "protocol_anomalies",
        prefix: "mission_runtime",
        where:
          a.organization_id == ^organization_id and a.mission_id == ^mission_id and
            a.anomaly_kind == "relay_origin_unavailable" and not is_nil(a.spacecraft_id) and
            a.recorded_at >= type(^since, :utc_datetime_usec),
        group_by: [a.spacecraft_id, a.source_endpoint_ref],
        select: %{
          spacecraft_id: a.spacecraft_id,
          relay_endpoint_id: a.source_endpoint_ref,
          refusals: count(a.anomaly_id),
          since: type(min(a.recorded_at), :utc_datetime_usec),
          last_refused_at: type(max(a.recorded_at), :utc_datetime_usec),
          cause:
            fragment(
              "(array_agg(coalesce(?->>'cause', ?->>'reason') ORDER BY ? DESC))[1]",
              a.metadata,
              a.metadata,
              a.recorded_at
            )
        }
      )
    )
  end

  defp heard_since?(%{spacecraft_id: craft, last_refused_at: refused_at}, received) do
    case Map.get(received, craft) do
      %DateTime{} = heard -> DateTime.compare(heard, refused_at) == :gt
      _never -> false
    end
  end

  defp row(refusal, names) do
    %{
      spacecraft: Names.spacecraft(names, refusal.spacecraft_id),
      relay: refusal.relay_endpoint_id && Names.endpoint(names, refusal.relay_endpoint_id),
      since: refusal.since,
      last_refused_at: refusal.last_refused_at,
      refusals: refusal.refusals,
      cause: refusal.cause
    }
  end
end
