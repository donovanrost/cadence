defmodule Cadence.Telemetry.AlarmContext do
  @moduledoc """
  What a spacecraft's alarm screens read after they know which point they are about (QA-9401):
  Investigate, History and the phone alarm tab each learned the point from a first read (the active
  alarm, the newest cleared episode, the selected episode) and only then read its history, intervals
  and episode. This module is that first read and the rest in one call, so the console makes one
  request where it made two or three in series (DEC-R120-1).

  Two subjects:

    * `:alarm` (Investigate, the phone): the spacecraft's picked active alarm (`AlarmList.pick/4`),
      the open episode behind it with its events, else the newest cleared episode (`resolved`); then
      the traced point's history over the window the caller gives and its limit intervals; with
      `sisters: true` the number of the plane's other spacecraft alarming on the point.
    * `:episode` (History): the selected episode (`Alarms.History.pick/4`: the named one, else the
      newest-opened open one, else the newest), the history and intervals over its window (two hours
      either side, never past now), and the same alarm's earlier occurrences.

  The first statement picks; the rest need only the point (or the episode), so they run together
  (two at a time, so one request holds at most two of the ten pooled connections; the request
  process itself holds none while they run),
  each the same call the individual read makes. A section that fails is `{:error, reason}` for the
  caller to name; the pick failing fails the read. Callers authorize through the mission scope; the
  episode reads authorize again as they do for their own endpoints.
  """

  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Telemetry.AlarmActions
  alias Cadence.Telemetry.AlarmEpisodes
  alias Cadence.Telemetry.AlarmHistory
  alias Cadence.Telemetry.AlarmList
  alias Cadence.Telemetry.LimitViews
  alias Cadence.Telemetry.PointHistory
  alias Cadence.Telemetry.PointInfo

  @pad_s 7_200
  @max_concurrency 2
  @task_timeout 30_000

  @type window :: %{
          from: DateTime.t(),
          to: DateTime.t(),
          max_points: pos_integer(),
          spacecraft_id: binary()
        }

  @doc """
  The context of `spacecraft_id`. `opts`: `:subject` (`:alarm` default or `:episode`), `:window`
  (`:alarm`: the caller's `from`, `to`, `max_points`), `:alarm`, `:point` (hints), `:episode` (a hint),
  `:sisters` (boolean), `:max_points` (`:episode`), `:now`.
  """
  @spec load(Scope.t(), binary(), binary(), map()) :: {:ok, map()} | {:error, term()}
  def load(%Scope{} = scope, mission_id, spacecraft_id, opts) do
    case Map.get(opts, :subject, :alarm) do
      :episode -> episode_context(scope, mission_id, spacecraft_id, opts)
      _alarm -> alarm_context(scope, mission_id, spacecraft_id, opts)
    end
  end

  # -- subject: alarm ----------------------------------------------------------

  defp alarm_context(scope, mission_id, spacecraft_id, opts) do
    org = scope.organization_id

    case AlarmList.pick(org, mission_id, spacecraft_id, opts) do
      nil -> resolved_context(scope, mission_id, spacecraft_id, opts)
      alarm -> active_context(scope, mission_id, spacecraft_id, alarm, opts)
    end
  end

  defp active_context(scope, mission_id, spacecraft_id, alarm, opts) do
    org = scope.organization_id
    point_id = alarm.point_id
    window = Map.fetch!(opts, :window)

    results =
      run(
        episode: fn -> AlarmEpisodes.get_open(scope, mission_id, spacecraft_id, point_id) end,
        history: fn -> history(org, mission_id, point_id, window) end,
        intervals: fn -> intervals(org, mission_id, point_id, window) end,
        sisters: fn ->
          if opts[:sisters] do
            AlarmList.sister_total(org, mission_id, spacecraft_id, point_id)
            |> with_sparks(org, mission_id, spacecraft_id, point_id, opts)
          end
        end
      )

    with {:ok, episode} <- open_episode(results.episode) do
      {:ok,
       %{
         subject: :alarm,
         spacecraft_id: spacecraft_id,
         alarm: alarm,
         point: %{id: point_id, name: alarm.point_name, unit: Map.get(alarm, :unit)},
         episode: episode,
         resolved: nil,
         trend: trend(org, mission_id, results, point_id, window),
         sisters: sisters(results.sisters)
       }}
    end
  end

  # An alarm row whose episode is not open (the two stores move apart for an instant) is an alarm
  # without an episode, as the console's own lookup finds it.
  defp open_episode({:ok, {:ok, episode}}), do: {:ok, episode}
  defp open_episode({:ok, {:error, :episode_not_found}}), do: {:ok, nil}
  defp open_episode({:ok, {:error, reason}}), do: {:error, reason}
  defp open_episode(_task_failed), do: {:error, :alarms_unavailable}

  defp resolved_context(scope, mission_id, spacecraft_id, opts) do
    org = scope.organization_id

    with {:ok, resolved} <- AlarmEpisodes.newest_cleared(scope, mission_id, spacecraft_id) do
      if resolved do
        window = Map.fetch!(opts, :window)
        point_id = resolved.point.id

        results =
          run(
            history: fn -> history(org, mission_id, point_id, window) end,
            intervals: fn -> intervals(org, mission_id, point_id, window) end
          )

        {:ok,
         %{
           subject: :alarm,
           spacecraft_id: spacecraft_id,
           alarm: nil,
           point: resolved.point,
           episode: nil,
           resolved: resolved,
           trend: trend(org, mission_id, results, point_id, window),
           sisters: nil
         }}
      else
        {:ok,
         %{
           subject: :alarm,
           spacecraft_id: spacecraft_id,
           alarm: nil,
           point: nil,
           episode: nil,
           resolved: nil,
           trend: nil,
           sisters: nil
         }}
      end
    end
  end

  # The panel's sparklines (`sparks: true`): the point over the last six hours for the first twelve
  # sisters, one store statement (`PointHistory.load_many/5`), what the console reads for them.
  @spark_craft 12
  @spark_points 24
  @spark_window_s 6 * 3_600

  defp with_sparks(%{plane: plane, total: total} = counted, org, mission_id, sid, point_id, opts)
       when is_integer(plane) and total > 0 do
    if opts[:sparks] do
      now = DateTime.truncate(DateTime.utc_now(), :millisecond)
      window = %{from: DateTime.add(now, -@spark_window_s), to: now, max_points: @spark_points}
      ids = AlarmList.sister_ids(org, mission_id, sid, point_id, plane, @spark_craft)

      sparks =
        case ids == [] || PointHistory.load_many(org, mission_id, point_id, ids, window) do
          true -> nil
          {:ok, series} -> %{window: window, point_id: point_id, series: series}
          {:error, _reason} -> nil
        end

      Map.put(counted, :sparks, sparks)
    else
      counted
    end
  end

  defp with_sparks(counted, _org, _mission_id, _sid, _point_id, _opts), do: counted

  defp sisters({:ok, %{plane: _plane, total: _total} = counted}), do: counted
  defp sisters(_none), do: nil

  # -- subject: episode --------------------------------------------------------

  defp episode_context(scope, mission_id, spacecraft_id, opts) do
    org = scope.organization_id
    now = Map.get_lazy(opts, :now, &DateTime.utc_now/0)

    with {:ok, picked} <-
           AlarmActions.pick_history_episode(
             scope,
             mission_id,
             spacecraft_id,
             opts[:episode],
             now
           ) do
      case picked do
        nil ->
          {:ok,
           %{
             subject: :episode,
             spacecraft_id: spacecraft_id,
             episode_id: nil,
             window: nil,
             trend: nil,
             occurrences: nil
           }}

        episode ->
          point_id = episode.point.id
          window = episode_window(episode, now, spacecraft_id, Map.get(opts, :max_points, 400))

          results =
            run(
              history: fn -> history(org, mission_id, point_id, window) end,
              intervals: fn -> intervals(org, mission_id, point_id, window) end,
              occurrences: fn ->
                AlarmHistory.episode(scope, mission_id, episode.id, %{limit: 200, scope: :alarm})
              end
            )

          {:ok,
           %{
             subject: :episode,
             spacecraft_id: spacecraft_id,
             episode_id: episode.id,
             window: window,
             trend: trend(org, mission_id, results, point_id, window),
             occurrences: section(results.occurrences)
           }}
      end
    end
  end

  @doc """
  The chart window of an episode: two hours before it opened to two hours after it cleared (or
  now), never past now. The console's `windowOf` for a later selection is this rule.
  """
  @spec episode_window(map(), DateTime.t(), binary(), pos_integer()) :: window()
  def episode_window(episode, now, spacecraft_id, max_points) do
    ended = episode.cleared_at || now

    %{
      from: episode.opened_at |> DateTime.add(-@pad_s) |> DateTime.truncate(:millisecond),
      to:
        [DateTime.add(ended, @pad_s), now]
        |> Enum.min(DateTime)
        |> DateTime.truncate(:millisecond),
      max_points: max_points,
      spacecraft_id: spacecraft_id
    }
  end

  # -- sections ----------------------------------------------------------------

  defp trend(org, mission_id, results, point_id, window) do
    %{
      point_id: point_id,
      window: window,
      info: PointInfo.fetch(org, mission_id, point_id),
      history: section(results.history),
      intervals: section(results.intervals)
    }
  end

  defp section({:ok, {:ok, value}}), do: {:ok, value}
  defp section({:ok, {:error, reason}}), do: {:error, reason}
  defp section(_task_failed), do: {:error, :unavailable}

  # The same call `GET .../history` makes: the point's kind decides buckets or value changes.
  defp history(org, mission_id, point_id, window) do
    info = PointInfo.fetch(org, mission_id, point_id)

    query =
      window
      |> Map.take([:from, :to, :max_points, :spacecraft_id])
      |> Map.merge(%{kind: info.kind, time_axis: :generation_time})

    PointHistory.load(org, mission_id, point_id, query)
  end

  # The same call `GET .../intervals` makes.
  defp intervals(org, mission_id, point_id, window) do
    {:ok,
     LimitViews.definition_bands(org, mission_id, point_id,
       from_time: window.from,
       to_time: window.to,
       spacecraft_id: window.spacecraft_id
     )}
  end

  defp guarded(fun) do
    fun.()
  rescue
    _error -> {:error, :unavailable}
  catch
    :exit, _reason -> {:error, :unavailable}
  end

  # The independent statements, together; a task that dies or times out is a failed section.
  defp run(tasks) do
    results =
      tasks
      |> Task.async_stream(fn {key, fun} -> {key, guarded(fun)} end,
        max_concurrency: @max_concurrency,
        timeout: @task_timeout,
        on_timeout: :kill_task,
        ordered: true
      )
      |> Enum.zip(tasks)
      |> Map.new(fn
        {{:ok, {key, value}}, _task} -> {key, {:ok, value}}
        {{:exit, _reason}, {key, _fun}} -> {key, :failed}
      end)

    Map.merge(
      %{history: :failed, intervals: :failed, sisters: :failed, occurrences: :failed},
      results
    )
  end
end
