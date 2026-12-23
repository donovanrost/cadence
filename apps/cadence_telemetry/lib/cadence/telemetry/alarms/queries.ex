defmodule Cadence.Telemetry.Alarms.Queries do
  @moduledoc """
  Episode reads in their raw form. `Cadence.Telemetry.AlarmEpisodes` adds spacecraft, threshold
  and other cross-context detail for the console.

  Active episodes are ordered for the action queue: critical before caution, New before
  acknowledged, then the most recently opened first. Cleared episodes come newest-cleared first.
  """

  import Ecto.Query

  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Alarms.{EpisodeCursor, EpisodeEventRow, EpisodeRow, EventCursor}

  @max_limit 200
  # QA-13201: the events an episode detail carries (the newest); older ones come from `page_events/3`.
  @events_shown 100
  @sources %{"catalog_monitoring" => :catalog_monitoring, "ground_limit" => :ground_limit}
  @event_kinds Map.new(EpisodeEventRow.kinds(), &{&1, String.to_atom(&1)})

  @type filters :: %{
          optional(:state) => String.t(),
          optional(:severity) => String.t(),
          optional(:spacecraft_id) => String.t(),
          optional(:source) => String.t(),
          optional(:assignee_id) => String.t(),
          optional(:limit) => pos_integer()
        }

  @human_kinds ~w(acknowledged assigned unassigned note handed_off)

  @doc """
  People's actions on the mission's alarm episodes in `[from, to)` (acknowledge, assign,
  hand off, note), newest first, for the audit log. Raises, escalations and clears are the
  system's, so they're left out.
  """
  @spec list_actions(String.t(), DateTime.t(), DateTime.t(), pos_integer() | :all) :: [map()]
  def list_actions(mission_id, from, to, limit \\ 500) do
    EpisodeEventRow
    |> join(:inner, [event], episode in EpisodeRow, on: episode.episode_id == event.episode_id)
    |> where(
      [event],
      event.mission_id == ^mission_id and event.kind in ^@human_kinds and event.at >= ^from and
        event.at < ^to
    )
    |> order_by([event], desc: event.at, desc: event.event_id)
    |> capped(limit)
    |> select([event, episode], %{
      kind: event.kind,
      actor: event.actor,
      at: event.at,
      episode_id: event.episode_id,
      point_name: episode.point_name,
      spacecraft_id: episode.spacecraft_id,
      payload: event.payload
    })
    |> Repo.all()
  end

  @doc """
  `list_actions/4` for several missions of an organization in one statement (the organization
  audit): every action in `[from, to)`, newest first, each with its `mission_id`.
  """
  @spec list_actions_many(String.t(), [String.t()], DateTime.t(), DateTime.t()) :: [map()]
  def list_actions_many(_organization_id, [], _from, _to), do: []

  def list_actions_many(organization_id, mission_ids, from, to) do
    EpisodeEventRow
    |> join(:inner, [event], episode in EpisodeRow, on: episode.episode_id == event.episode_id)
    |> where(
      [event],
      event.organization_id == ^organization_id and event.mission_id in ^mission_ids and
        event.kind in ^@human_kinds and event.at >= ^from and event.at < ^to
    )
    |> order_by([event], desc: event.at, desc: event.event_id)
    |> select([event, episode], %{
      mission_id: event.mission_id,
      kind: event.kind,
      actor: event.actor,
      at: event.at,
      episode_id: event.episode_id,
      point_name: episode.point_name,
      spacecraft_id: episode.spacecraft_id,
      payload: event.payload
    })
    |> Repo.all()
  end

  # `:all` is every action in the window (the organization audit holds all of them); a number is at
  # most that many, never more than 1,000.
  defp capped(query, :all), do: query
  defp capped(query, limit), do: limit(query, ^min(limit, 1_000))

  @spec list(String.t(), filters()) :: [map()]
  def list(mission_id, filters \\ %{}), do: page(mission_id, filters).episodes

  @doc """
  U69 A6d: one page in the list's order and the key after its last row (`nil` when it's the
  last page). `filters[:after]` is a key from a previous page (`Alarms.EpisodeCursor`).
  """
  @spec page(String.t(), filters()) :: %{episodes: [map()], next: EpisodeCursor.key() | nil}
  def page(mission_id, filters \\ %{}) do
    state = Map.get(filters, :state, "active")
    limit = filters |> Map.get(:limit, 50) |> min(@max_limit) |> max(1)

    rows =
      EpisodeRow
      |> where([e], e.mission_id == ^mission_id)
      |> state_filter(state)
      |> field_filter(:severity, Map.get(filters, :severity))
      |> field_filter(:spacecraft_id, Map.get(filters, :spacecraft_id))
      |> field_filter(:parameter_ref, Map.get(filters, :point_id))
      |> field_filter(:source, Map.get(filters, :source))
      |> assignee_filter(Map.get(filters, :assignee_id))
      |> EpisodeCursor.after_key(state, Map.get(filters, :after))
      |> ordered(state)
      |> limit(^(limit + 1))
      |> Repo.all()

    shown = Enum.take(rows, limit)

    next =
      if length(rows) > limit, do: EpisodeCursor.key(List.last(shown), state)

    %{episodes: Enum.map(shown, &view/1), next: next}
  end

  @spec get(String.t(), String.t()) :: {:ok, map()} | {:error, :episode_not_found}
  def get(mission_id, episode_id) do
    case Repo.get_by(EpisodeRow, mission_id: mission_id, episode_id: episode_id) do
      nil -> {:error, :episode_not_found}
      episode -> {:ok, with_events(episode)}
    end
  end

  @doc "How many of an episode's newest events a detail carries."
  @spec events_shown() :: pos_integer()
  def events_shown, do: @events_shown

  @doc """
  The open episode of one spacecraft on one point (what an alarm row stands for), with its events.
  When several are open it is the first of the active list's own order (critical, then
  unacknowledged, then newest opened), which is the one the console's `episodeFor` picks.
  """
  @spec get_open(String.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, :episode_not_found}
  def get_open(mission_id, spacecraft_id, point_id) do
    EpisodeRow
    |> where(
      [e],
      e.mission_id == ^mission_id and e.spacecraft_id == ^spacecraft_id and e.state == "active" and
        e.parameter_ref == ^point_id
    )
    |> ordered("active")
    |> limit(1)
    |> Repo.one()
    |> case do
      nil -> {:error, :episode_not_found}
      episode -> {:ok, with_events(episode)}
    end
  end

  # QA-13201: the newest K events, the episode's total, and the facts the console derives from the
  # whole history, so the detail is the same size for an episode of ten events and of ten thousand.
  # Three statements whatever the history: the newest K, the count, the last escalation.
  defp with_events(%EpisodeRow{} = episode) do
    events =
      EpisodeEventRow
      |> where([event], event.episode_id == ^episode.episode_id)
      |> order_by([event], desc: event.at, desc: event.event_id)
      |> limit(^@events_shown)
      |> Repo.all()
      |> Enum.reverse()

    total =
      Repo.aggregate(where(EpisodeEventRow, [e], e.episode_id == ^episode.episode_id), :count)

    episode
    |> view()
    |> Map.put(:events, Enum.map(events, &event_view/1))
    |> Map.put(:events_total, total)
    |> Map.put(:events_older, older_key(events, total))
    |> Map.put(:last_escalation, last_escalation(episode.episode_id))
  end

  # The key of the oldest event held, when older ones exist.
  defp older_key([%EpisodeEventRow{} = oldest | _newer] = events, total)
       when total > length(events),
       do: {oldest.at, oldest.event_id}

  defp older_key(_events, _total), do: nil

  # The newest escalation, and whether anyone acknowledged before it and after it (the console
  # words "Ack cleared" from these; the flag in the payload decides first).
  defp last_escalation(episode_id) do
    EpisodeEventRow
    |> where([e], e.episode_id == ^episode_id and e.kind == "escalated")
    |> order_by([e], desc: e.at, desc: e.event_id)
    |> limit(1)
    |> select([e], %{
      id: e.event_id,
      at: e.at,
      payload: e.payload,
      acknowledged_before:
        fragment(
          "EXISTS (SELECT 1 FROM telemetry.alarm_episode_events a WHERE a.episode_id = ? AND a.kind = 'acknowledged' AND (a.at, a.event_id) < (?, ?))",
          e.episode_id,
          e.at,
          e.event_id
        ),
      acknowledged_after:
        fragment(
          "EXISTS (SELECT 1 FROM telemetry.alarm_episode_events a WHERE a.episode_id = ? AND a.kind = 'acknowledged' AND (a.at, a.event_id) > (?, ?))",
          e.episode_id,
          e.at,
          e.event_id
        )
    })
    |> Repo.one()
    |> case do
      nil ->
        nil

      found ->
        %{
          id: found.id,
          at: found.at,
          to: text(found.payload["to"]),
          acknowledgement_cleared: boolean(found.payload["acknowledgement_cleared"]),
          acknowledged_before: found.acknowledged_before,
          acknowledged_after: found.acknowledged_after
        }
    end
  end

  defp text(value) when is_binary(value), do: value
  defp text(_value), do: nil

  defp boolean(value) when is_boolean(value), do: value
  defp boolean(_value), do: nil

  @doc """
  One page of an episode's events older than `filters[:before]` (an `EventCursor` key; the newest
  when `nil`), oldest first within the page, and the key to continue from (`nil` at the start of
  the history). `limit` is 1..200 (default 50).
  """
  @spec page_events(String.t(), String.t(), map()) ::
          {:ok, %{source: atom(), events: [map()], next: EventCursor.key() | nil}}
          | {:error, :episode_not_found}
  def page_events(mission_id, episode_id, filters \\ %{}) do
    limit = filters |> Map.get(:limit, 50) |> min(@max_limit) |> max(1)

    case Repo.get_by(EpisodeRow, mission_id: mission_id, episode_id: episode_id) do
      nil ->
        {:error, :episode_not_found}

      episode ->
        rows =
          EpisodeEventRow
          |> where([event], event.episode_id == ^episode_id)
          |> before_key(Map.get(filters, :before))
          |> order_by([event], desc: event.at, desc: event.event_id)
          |> limit(^(limit + 1))
          |> Repo.all()

        shown = rows |> Enum.take(limit) |> Enum.reverse()

        next =
          case {length(rows) > limit, shown} do
            {true, [oldest | _newer]} -> {oldest.at, oldest.event_id}
            _last_page -> nil
          end

        {:ok,
         %{
           source: Map.fetch!(@sources, episode.source),
           events: Enum.map(shown, &event_view/1),
           next: next
         }}
    end
  end

  defp before_key(query, nil), do: query

  defp before_key(query, {at, id}),
    do: where(query, [e], e.at < ^at or (e.at == ^at and e.event_id < ^id))

  @doc "A point's raised ground-limit alarms: the limit_definition change-set HOLD (#77, U43)."
  @spec active_limit_alarms(String.t(), String.t()) :: [
          %{episode_id: String.t(), severity: String.t()}
        ]
  def active_limit_alarms(mission_id, point_id) do
    EpisodeRow
    |> where(
      [e],
      e.mission_id == ^mission_id and e.source == "ground_limit" and e.parameter_ref == ^point_id and
        e.state == "active"
    )
    |> select([e], %{episode_id: e.episode_id, severity: e.severity})
    |> Repo.all()
  end

  @doc "Active episode counts by severity and status."
  @spec summary(String.t()) :: map()
  def summary(mission_id) do
    counts =
      EpisodeRow
      |> where([e], e.mission_id == ^mission_id and e.state == "active")
      |> group_by([e], [e.severity, is_nil(e.acknowledged_at)])
      |> select([e], {e.severity, is_nil(e.acknowledged_at), count(e.episode_id)})
      |> Repo.all()

    count = fn severity, new? ->
      Enum.reduce(counts, 0, fn
        {^severity, ^new?, n}, acc -> acc + n
        _row, acc -> acc
      end)
    end

    %{
      active: Enum.reduce(counts, 0, fn {_s, _n, n}, acc -> acc + n end),
      critical: %{new: count.("critical", true), acknowledged: count.("critical", false)},
      caution: %{new: count.("caution", true), acknowledged: count.("caution", false)},
      latest_change: latest_change(mission_id)
    }
  end

  @changes ~w(raised escalated deescalated cleared)

  # U69 A6: the mission's newest state change, whichever episode (partial index
  # alarm_episode_events_latest_change_idx). People's actions aren't changes.
  defp latest_change(mission_id) do
    from(ev in EpisodeEventRow,
      join: ep in EpisodeRow,
      on: ep.episode_id == ev.episode_id,
      where: ev.mission_id == ^mission_id and ev.kind in @changes,
      order_by: [desc: ev.at, desc: ev.event_id],
      limit: 1,
      select: %{
        at: ev.at,
        kind: ev.kind,
        spacecraft_id: ep.spacecraft_id,
        episode_id: ep.episode_id
      }
    )
    |> Repo.one()
  end

  @spec view(EpisodeRow.t()) :: map()
  def view(%EpisodeRow{} = episode) do
    %{
      id: episode.episode_id,
      source: Map.fetch!(@sources, episode.source),
      status: status(episode),
      cleared_unacknowledged: episode.cleared_unacknowledged,
      severity: severity(episode.severity),
      peak_severity: severity(episode.peak_severity),
      source_state: episode.source_state,
      spacecraft_id: episode.spacecraft_id,
      point: %{id: episode.parameter_ref, name: episode.point_name},
      context: episode.context,
      # The source record that opened it (a ground limit event id, a catalog transition id).
      opened_by_ref: episode.opened_by_ref,
      opened_at: episode.opened_at,
      cleared_at: episode.cleared_at,
      first_value: unwrap(episode.first_value),
      last_value: unwrap(episode.last_value),
      last_observed_at: episode.last_observed_at,
      last_evaluated_at: episode.last_evaluated_at,
      acknowledged_at: episode.acknowledged_at,
      acknowledged_by: actor(episode.acknowledged_by),
      assignee: assignee(episode.assignee),
      assigned_at: episode.assigned_at
    }
  end

  defp event_view(event) do
    %{
      id: event.event_id,
      kind: Map.fetch!(@event_kinds, event.kind),
      actor: actor(event.actor),
      at: event.at,
      payload: event.payload,
      source_ref: event.source_ref
    }
  end

  defp status(%EpisodeRow{state: "cleared"}), do: :cleared
  defp status(%EpisodeRow{acknowledged_at: nil}), do: :new
  defp status(%EpisodeRow{}), do: :acknowledged

  defp severity("critical"), do: :critical
  defp severity("caution"), do: :caution

  defp state_filter(query, "all"), do: query
  defp state_filter(query, "cleared"), do: where(query, [e], e.state == "cleared")
  defp state_filter(query, _active), do: where(query, [e], e.state == "active")

  defp field_filter(query, _field, nil), do: query
  defp field_filter(query, field, value), do: where(query, [e], field(e, ^field) == ^value)

  defp assignee_filter(query, nil), do: query

  defp assignee_filter(query, user_id),
    do: where(query, [e], fragment("?->>'id' = ?", e.assignee, ^user_id))

  defp ordered(query, "cleared"),
    do: order_by(query, [e], desc: e.cleared_at, asc: e.episode_id)

  defp ordered(query, _state) do
    order_by(query, [e],
      asc: fragment("CASE ? WHEN 'critical' THEN 0 ELSE 1 END", e.severity),
      desc: is_nil(e.acknowledged_at),
      desc: e.opened_at,
      asc: e.episode_id
    )
  end

  defp unwrap(%{"value" => value}), do: value
  defp unwrap(_value), do: nil

  defp actor(nil), do: nil
  defp actor(%{"kind" => kind, "id" => id} = doc), do: %{kind: kind, id: id, name: doc["name"]}

  defp assignee(nil), do: nil
  defp assignee(%{"id" => id} = doc), do: %{id: id, name: doc["name"]}
end
