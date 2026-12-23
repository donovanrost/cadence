defmodule Cadence.Telemetry.AlarmEpisodes.QueueSource do
  @moduledoc """
  Alarm and flight-event issues of the operator's queue, from active alarm episodes (both sources,
  DECISIONS #17). An attention source of the telemetry area.

  A **flight event** (docs/apogee/domain/flight-events.md) is a `catalog_monitoring` episode that
  a state rule opened (`MODE = SAFE`): the episode context's `rule_kind` is `enumerated`,
  `boolean` or `string`. Episodes opened before the rule kind was recorded fall back to the value:
  a non-numeric `last_value` is a state. Every other episode is an alarm.

  Per kind, each spacecraft contributes its worst active episode (critical first, then
  unacknowledged, then most recently opened). Alarms are grouped by identical cause `{source,
  severity, point, source_state}`; flight events by `{severity, point name, value}`, by name
  because fleets on different catalog revisions (#65) have different ids for the same point.
  Critical issues are P1, caution issues P2. An issue is `acknowledged?` when every member's episode
  has been acknowledged (the merge sorts those after the others in their priority), and a flight
  event is `lead?`: a mode change usually explains the alarms after it. U11 ranking.

  The wire keys are `fields`: `point`, `condition`, `source`, `acknowledged` (the count of
  acknowledged members), `event` (flight events) and `member_extras`, each member's episode facts by
  spacecraft id. `meta/1` says whether the list of active episodes was cut at the read's limit.
  Nothing here closes an issue by hand: an alarm's acknowledgement is its own endpoint.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  alias Cadence.Attention.Issues.Contracts.{Issue, Query}
  alias Cadence.Fleet.Directory
  alias Cadence.Platform.ReadMemo
  alias Cadence.Telemetry.AlarmEpisodes

  @source "alarm_episodes"
  @episode_limit 200
  @severity_rank %{critical: 2, caution: 1}
  @state_rules ~w(enumerated boolean string)

  @impl true
  def source, do: @source

  @impl true
  def actions, do: []

  @impl true
  def meta(%Query{} = query), do: %{alarms_truncated: elem(episodes(query), 1)}

  @impl true
  def issues(%Query{} = query) do
    {episodes, _truncated?} = episodes(query)

    build(episodes, in_fleet(query, episodes))
  end

  # The ids of `episodes` that are active spacecraft of the mission (an archived craft's episodes
  # stay out of the queue): the episodes' own ids are read, not the fleet.
  defp in_fleet(query, episodes) do
    ids = episodes |> Enum.map(& &1.spacecraft_id) |> Enum.uniq()

    case Directory.spacecraft_by_ids(query.organization_id, query.mission_id, ids) do
      {:ok, found} ->
        for {id, %{lifecycle_state: :active}} <- found, into: MapSet.new(), do: id

      {:error, _reason} ->
        MapSet.new()
    end
  end

  @doc "Pure: the issues of `episodes`, those of craft in the `in_fleet` set of ids."
  @spec build([map()], MapSet.t()) :: [Issue.t()]
  def build(episodes, in_fleet) do
    {flight, alarms} =
      episodes
      |> Enum.filter(&queued?(&1, in_fleet))
      |> Enum.split_with(&flight_event?/1)

    grouped(alarms, &{&1.source, &1.severity, &1.point.id, &1.source_state}, &alarm/2) ++
      grouped(flight, &{&1.severity, point_name(&1), &1.last_value}, &flight/2)
  end

  # The viewer's active episodes, read once per load; a read that fails is no episodes.
  defp episodes(%Query{scope: scope, mission_id: mission_id} = query) do
    {:ok, result} =
      ReadMemo.fetch({__MODULE__, :episodes, query.organization_id, mission_id}, fn ->
        case AlarmEpisodes.list(scope, mission_id, %{state: "active", limit: @episode_limit}) do
          {:ok, %{episodes: episodes, summary: summary}} ->
            {:ok, {episodes, summary.active > length(episodes)}}

          {:error, _reason} ->
            {:ok, {[], false}}
        end
      end)

    result
  end

  # Whether an episode is a flight event rather than an alarm (see the moduledoc).
  defp flight_event?(%{source: :catalog_monitoring} = episode) do
    case (Map.get(episode, :context) || %{})["rule_kind"] do
      nil -> state_value?(episode.last_value)
      kind -> kind in @state_rules
    end
  end

  defp flight_event?(_episode), do: false

  defp state_value?(value), do: not is_nil(value) and not is_number(value)

  defp grouped(episodes, key, build) do
    episodes
    |> Enum.group_by(& &1.spacecraft_id)
    |> Enum.map(fn {_id, own} -> Enum.max_by(own, &rank/1) end)
    |> Enum.group_by(key)
    |> Enum.map(fn {key, worst} -> build.(key, worst) end)
  end

  defp alarm({source, severity, point_id, condition}, worst) do
    worst
    |> common(severity, "alarm:#{source}:#{severity}:#{point_id}:#{condition}", :alarm)
    |> put_fields(%{
      source: source,
      point: point(point_id, hd(worst)),
      condition: condition
    })
  end

  defp flight({severity, name, value}, worst) do
    first = hd(worst)
    value_json = Jason.encode!(value)

    issue =
      common(worst, severity, "flight_event:#{severity}:#{name}:#{value_json}", :flight_event)

    put_fields(%{issue | lead?: true}, %{
      source: :catalog_monitoring,
      point: point(first.point.id, first),
      condition: first.source_state,
      event: %{value_json: value_json, entered_at: issue.since}
    })
  end

  defp common(worst, severity, id, kind) do
    sorted = Enum.sort_by(worst, & &1.opened_at, &earlier?/2)
    acknowledged = Enum.count(worst, &(&1.status == :acknowledged))

    %Issue{
      source: @source,
      key: id,
      id: id,
      kind: kind,
      priority: if(severity == :critical, do: 1, else: 2),
      state: severity,
      cause_key: id,
      since: worst |> Enum.map(& &1.opened_at) |> min_datetime(),
      acknowledged?: acknowledged == length(worst),
      count: length(worst),
      spacecraft_ids: Enum.map(sorted, & &1.spacecraft_id),
      fields: %{acknowledged: acknowledged, member_extras: Map.new(sorted, &extras/1)}
    }
  end

  defp put_fields(%Issue{} = issue, fields),
    do: %{issue | fields: Map.merge(issue.fields, fields)}

  defp point(point_id, episode),
    do: %{
      id: point_id,
      name: Map.get(episode.point, :name),
      subsystem: nil,
      unit: Map.get(episode.point, :unit)
    }

  defp point_name(episode), do: Map.get(episode.point, :name) || episode.point.id

  defp queued?(episode, in_fleet) do
    episode.status in [:new, :acknowledged] and Map.has_key?(@severity_rank, episode.severity) and
      MapSet.member?(in_fleet, episode.spacecraft_id)
  end

  defp rank(episode) do
    {Map.fetch!(@severity_rank, episode.severity), if(episode.status == :new, do: 1, else: 0),
     episode.opened_at && DateTime.to_unix(episode.opened_at, :microsecond)}
  end

  # For a flight event, `first_crossed_at` is when the spacecraft entered the state: the episode
  # opens at the triggering sample's generation time (spacecraft time), not when it was processed.
  defp extras(episode) do
    {episode.spacecraft_id,
     %{
       value: episode.last_value,
       first_crossed_at: episode.opened_at,
       episode_id: episode.id,
       status: episode.status,
       acknowledged_by: Map.get(episode, :acknowledged_by),
       assignee: episode.assignee
     }}
  end

  defp earlier?(nil, _b), do: false
  defp earlier?(_a, nil), do: true
  defp earlier?(a, b), do: DateTime.compare(a, b) != :gt

  defp min_datetime(datetimes) do
    case Enum.reject(datetimes, &is_nil/1) do
      [] -> nil
      present -> Enum.min(present, DateTime)
    end
  end
end
