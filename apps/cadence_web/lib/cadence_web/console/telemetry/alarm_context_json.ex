defmodule CadenceWeb.Console.Telemetry.AlarmContextJSON do
  @moduledoc """
  Wire shape of the alarm context (`GET .../spacecraft/:id/alarm-context`, QA-9401). Every section
  is the body of the read it stands in for: `alarm` is a `/alarms` row, `episode` and `resolved`
  are `/alarm-episodes/:id` bodies, `trend.history` and `trend.intervals` are the point history and
  limit interval bodies, `occurrences` is `/alarm-episodes/:id/history`. A trend section that
  could not be read is `null` and named in `trend.unavailable`.
  """

  alias CadenceWeb.Console.Telemetry.{
    AlarmEpisodeJSON,
    AlarmHistoryJSON,
    AlarmJSON,
    PointJSON
  }

  @spec render(map()) :: map()
  def render(%{subject: :alarm} = ctx) do
    %{
      spacecraft_id: ctx.spacecraft_id,
      alarm: ctx.alarm && AlarmJSON.alarm(ctx.alarm),
      point: ctx.point && Map.take(ctx.point, [:id, :name, :unit]),
      episode: ctx.episode && AlarmEpisodeJSON.episode(ctx.episode),
      resolved: ctx.resolved && AlarmEpisodeJSON.episode(ctx.resolved),
      trend: trend(ctx.trend),
      sisters: sisters(ctx.sisters)
    }
  end

  def render(%{subject: :episode} = ctx) do
    %{
      spacecraft_id: ctx.spacecraft_id,
      episode_id: ctx.episode_id,
      window: ctx.window && %{from: ctx.window.from, to: ctx.window.to},
      trend: trend(ctx.trend),
      occurrences: occurrences(ctx.occurrences)
    }
  end

  defp sisters(nil), do: nil

  defp sisters(%{plane: plane, total: total} = counted) do
    %{plane: plane, total: total, sparks: sparks(Map.get(counted, :sparks))}
  end

  defp sparks(nil), do: nil

  defp sparks(%{window: window, point_id: point_id, series: series}),
    do: PointJSON.histories(point_id, window, series)

  defp occurrences({:ok, history}), do: AlarmHistoryJSON.episode(history)
  defp occurrences(_none), do: nil

  defp trend(nil), do: nil

  defp trend(%{point_id: point_id, window: window, info: info} = trend) do
    shown = %{
      spacecraft_id: window.spacecraft_id,
      from: window.from,
      to: window.to,
      time_axis: :generation_time
    }

    history = history(trend.history, point_id, shown, info)
    intervals = intervals(trend.intervals, point_id, shown)

    %{
      history: history,
      intervals: intervals,
      unavailable:
        Enum.flat_map([history: history, intervals: intervals], fn
          {name, nil} -> [Atom.to_string(name)]
          _present -> []
        end)
    }
  end

  defp history({:ok, history}, point_id, window, info),
    do: PointJSON.history(point_id, window, history, info)

  defp history(_failed, _point_id, _window, _info), do: nil

  defp intervals({:ok, bands}, point_id, window),
    do: PointJSON.limit_intervals(point_id, window, bands)

  defp intervals(_failed, _point_id, _window), do: nil
end
