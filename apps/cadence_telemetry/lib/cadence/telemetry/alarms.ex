defmodule Cadence.Telemetry.Alarms do
  @moduledoc """
  The data plane's boundary for alarm episodes: the raw episode reads, the operator lifecycle
  (acknowledge, assign, hand off, note), the history of past episodes, and the cursor a page of
  episodes continues from.

  Episodes are opened and cleared inside the data plane (`Cadence.Telemetry.Alarms.Episodes`). Control
  authorizes the operator's request and calls this module; `Cadence.Telemetry.AlarmEpisodes` adds
  spacecraft and threshold detail for the console.
  """

  alias Cadence.Telemetry.Alarms.{
    EpisodeCursor,
    EpisodeRow,
    EventCursor,
    History,
    Lifecycle,
    Notify,
    Queries
  }

  @type filters :: Queries.filters()
  @type history_filter :: History.filter()
  @type cursor_key :: EpisodeCursor.key()

  @doc "A mission's episodes in the list's order."
  @spec list_episodes(String.t(), filters()) :: [map()]
  def list_episodes(mission_id, filters \\ %{}), do: Queries.list(mission_id, filters)

  @doc "One page of episodes and the key after its last row (nil on the last page)."
  @spec page_episodes(String.t(), filters()) :: %{episodes: [map()], next: cursor_key() | nil}
  def page_episodes(mission_id, filters \\ %{}), do: Queries.page(mission_id, filters)

  @doc "One episode with its events."
  @spec get_episode(String.t(), String.t()) :: {:ok, map()} | {:error, :episode_not_found}
  def get_episode(mission_id, episode_id), do: Queries.get(mission_id, episode_id)

  @doc "One page of an episode's older events (QA-13201) and the key to continue from."
  @spec page_episode_events(String.t(), String.t(), map()) ::
          {:ok, %{source: atom(), events: [map()], next: EventCursor.key() | nil}}
          | {:error, :episode_not_found}
  def page_episode_events(mission_id, episode_id, filters \\ %{}),
    do: Queries.page_events(mission_id, episode_id, filters)

  @doc "Encodes an events page's continuation key as an opaque cursor."
  @spec encode_event_cursor(EventCursor.key() | nil) :: binary() | nil
  def encode_event_cursor(key), do: EventCursor.encode(key)

  @doc "Decodes an opaque events cursor into a continuation key."
  @spec decode_event_cursor(binary() | nil) ::
          {:ok, EventCursor.key() | nil} | {:error, :invalid_cursor}
  def decode_event_cursor(cursor), do: EventCursor.decode(cursor)

  @doc "The open episode of one spacecraft on one point, with its events."
  @spec get_open_episode(String.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, :episode_not_found}
  def get_open_episode(mission_id, spacecraft_id, point_id),
    do: Queries.get_open(mission_id, spacecraft_id, point_id)

  @doc "The episode History opens on (`Alarms.History.pick/4`)."
  @spec pick_history_episode(String.t(), String.t(), String.t() | nil, DateTime.t()) ::
          map() | nil
  def pick_history_episode(mission_id, spacecraft_id, episode_id, now),
    do: History.pick(mission_id, spacecraft_id, episode_id, now)

  @doc "Active episode counts by severity and status."
  @spec episode_summary(String.t()) :: map()
  def episode_summary(mission_id), do: Queries.summary(mission_id)

  @doc "An episode row in the shape the console reads."
  @spec episode_view(EpisodeRow.t()) :: map()
  def episode_view(%EpisodeRow{} = episode), do: Queries.view(episode)

  @doc "People's actions on a mission's alarm episodes in `[from, to)`, newest first.  `limit: :all` is every action."
  @spec list_actions(String.t(), DateTime.t(), DateTime.t(), pos_integer() | :all) :: [map()]
  def list_actions(mission_id, from, to, limit \\ 500),
    do: Queries.list_actions(mission_id, from, to, limit)

  @doc "`list_actions/4` for several missions of an organization in one read; each action carries its `mission_id`."
  @spec list_actions_many(String.t(), [String.t()], DateTime.t(), DateTime.t()) :: [map()]
  def list_actions_many(organization_id, mission_ids, from, to),
    do: Queries.list_actions_many(organization_id, mission_ids, from, to)

  @doc "A point's raised ground-limit alarms."
  @spec active_limit_alarms(String.t(), String.t()) :: [
          %{episode_id: String.t(), severity: String.t()}
        ]
  def active_limit_alarms(mission_id, point_id),
    do: Queries.active_limit_alarms(mission_id, point_id)

  @doc "How long episodes are kept, in days; nil while they are never pruned."
  @spec history_retention_days() :: pos_integer() | nil
  def history_retention_days, do: History.retention_days()

  @doc "The episode's history filter: same spacecraft and subject (`:alarm`) or point (`:point`)."
  @spec history_filter_for(String.t(), String.t(), :alarm | :point) ::
          {:ok, history_filter()} | {:error, :episode_not_found}
  def history_filter_for(mission_id, episode_id, scope),
    do: History.filter_for(mission_id, episode_id, scope)

  @doc "One page of past occurrences, newest opened first, and the cursor of the next page."
  @spec history_page(
          String.t(),
          history_filter(),
          {DateTime.t(), String.t()} | nil,
          pos_integer(),
          DateTime.t()
        ) :: %{items: [map()], next_before: {DateTime.t(), String.t()} | nil}
  def history_page(mission_id, filter, before, limit, now),
    do: History.page(mission_id, filter, before, limit, now)

  @doc "Counts of past episodes, the first one's open time and the median duration."
  @spec history_stats(String.t(), history_filter(), DateTime.t()) :: map()
  def history_stats(mission_id, filter, now), do: History.stats(mission_id, filter, now)

  @doc "Acknowledges an active episode."
  @spec acknowledge(String.t(), String.t(), map(), String.t() | nil) ::
          {:ok, EpisodeRow.t()} | {:error, term()}
  def acknowledge(mission_id, episode_id, actor, note),
    do: Lifecycle.acknowledge(mission_id, episode_id, actor, note)

  @doc "Assigns an active episode."
  @spec assign(String.t(), String.t(), map(), map() | nil, String.t() | nil) ::
          {:ok, EpisodeRow.t()} | {:error, term()}
  def assign(mission_id, episode_id, actor, assignee, note),
    do: Lifecycle.assign(mission_id, episode_id, actor, assignee, note)

  @doc "Hands an active episode off, with a required note."
  @spec hand_off(String.t(), String.t(), map(), map() | nil, String.t()) ::
          {:ok, EpisodeRow.t()} | {:error, term()}
  def hand_off(mission_id, episode_id, actor, assignee, note),
    do: Lifecycle.hand_off(mission_id, episode_id, actor, assignee, note)

  @doc "Adds a note to an episode."
  @spec add_note(String.t(), String.t(), map(), String.t()) ::
          {:ok, EpisodeRow.t()} | {:error, term()}
  def add_note(mission_id, episode_id, actor, note),
    do: Lifecycle.add_note(mission_id, episode_id, actor, note)

  @doc "Publishes `:alarms_changed` for every mission id given."
  @spec missions_changed([String.t()]) :: :ok
  def missions_changed(mission_ids), do: Notify.missions_changed(mission_ids)

  @doc "Encodes a page's continuation key as an opaque cursor."
  @spec encode_cursor(cursor_key() | nil) :: binary() | nil
  def encode_cursor(key), do: EpisodeCursor.encode(key)

  @doc "Decodes an opaque cursor into a continuation key."
  @spec decode_cursor(binary() | nil) :: {:ok, cursor_key() | nil} | {:error, :invalid_cursor}
  def decode_cursor(cursor), do: EpisodeCursor.decode(cursor)
end
