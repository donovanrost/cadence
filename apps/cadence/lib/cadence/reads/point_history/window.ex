defmodule Cadence.Reads.PointHistory.Window do
  @moduledoc """
  A point's raw samples over a window, bounded to the newest (`capped/6`): the read under every history shape that
  isn't the native decimation (the receipt axis #695, a boolean or text point's changes #696, a
  replay #697). Where they come from follows the realm: `flight`, `simulation` and `rehearsal` read the
  history store (whose rows carry `realm`; `flight` is the default), `replay` reads the run's own outputs
  (`Reads.Replay`, scoped by organization and mission).
  """

  alias Cadence.Reads.Replay
  alias Cadence.Reads.Telemetry, as: TelemetryReads

  @type axis :: :generation_time | :receipt_time

  @doc """
  The window bounded to `cap` samples, **keeping the newest**: read newest first with the limit, then
  put back in time order. `{samples, capped?}`, where `capped?` says the window held more than `cap`
  (a chart must show its current value, so the oldest end is what the cap drops).
  """
  @spec capped(binary(), binary(), binary(), map(), axis(), pos_integer()) ::
          {[struct()], boolean()}
  def capped(organization_id, mission_id, point_id, q, axis, cap) do
    samples = samples(organization_id, mission_id, point_id, q, axis, cap + 1)
    {samples |> Enum.take(cap) |> Enum.reverse(), length(samples) > cap}
  end

  # Newest first, at most `limit`.
  defp samples(organization_id, mission_id, point_id, q, axis, limit) do
    case q do
      %{realm: :replay, replay_run_id: run_id} when is_binary(run_id) ->
        Replay.telemetry_window(organization_id, mission_id, run_id,
          point_id: point_id,
          spacecraft_id: q[:spacecraft_id],
          from: q.from,
          to: q.to,
          time_axis: axis,
          limit: limit,
          order: :desc
        )

      _history_store ->
        TelemetryReads.sample_history(
          organization_id,
          mission_id,
          point_id,
          [spacecraft_id: q[:spacecraft_id], limit: limit, order: :desc] ++
            realm_opts(q[:realm]) ++ window_opts(axis, q.from, q.to)
        )
    end
  end

  @doc "The realm as the history store reads take it (`flight` is its default)."
  @spec realm_opts(atom() | nil) :: keyword()
  def realm_opts(nil), do: []
  def realm_opts(realm), do: [realm: realm]

  defp window_opts(:receipt_time, from, to), do: [from_receipt_time: from, to_receipt_time: to]

  defp window_opts(_generation, from, to),
    do: [time_axis: :generation_time, from_observed_at: from, to_observed_at: to]
end
