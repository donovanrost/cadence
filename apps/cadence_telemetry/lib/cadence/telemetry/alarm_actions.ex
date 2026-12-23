defmodule Cadence.Telemetry.AlarmActions do
  @moduledoc """
  Operator facade for the minimal alarm lifecycle (DECISIONS #6, #17): acknowledge, assign,
  hand off and note alarm episodes, plus episode reads. Episodes themselves are opened and
  auto-cleared in the data plane (`Cadence.Telemetry.Alarms.Episodes`). The console read with spacecraft
  and thresholds is `Cadence.Telemetry.AlarmEpisodes`. Design: `docs/apogee/domain/alarm-lifecycle.md`.

  Commands need a user who can operate the mission (exposed to the console as
  `alarm.acknowledge` / `alarm.assign`). Every command publishes `:alarms_changed` after commit.
  """

  alias Cadence.Platform.Accounts
  alias Cadence.Platform.Audited
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Missions.Contracts.Mission
  alias Cadence.Platform.Policy
  alias Cadence.Telemetry.Alarms, as: DataAlarms

  @spec list_episodes(Scope.t(), String.t(), DataAlarms.filters()) ::
          {:ok, [map()]} | {:error, term()}
  def list_episodes(%Scope{} = scope, mission_id, filters \\ %{}) do
    with {:ok, mission} <- authorize(scope, mission_id, :read),
         do: {:ok, DataAlarms.list_episodes(mission.mission_id, filters)}
  end

  @doc "U69 A6d: one page of episodes and the key after it (`Cadence.Telemetry.Alarms.page_episodes/2`)."
  @spec page_episodes(Scope.t(), String.t(), DataAlarms.filters()) ::
          {:ok, %{episodes: [map()], next: term()}} | {:error, term()}
  def page_episodes(%Scope{} = scope, mission_id, filters \\ %{}) do
    with {:ok, mission} <- authorize(scope, mission_id, :read),
         do: {:ok, DataAlarms.page_episodes(mission.mission_id, filters)}
  end

  @spec get_episode(Scope.t(), String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def get_episode(%Scope{} = scope, mission_id, episode_id) do
    with {:ok, mission} <- authorize(scope, mission_id, :read),
         do: DataAlarms.get_episode(mission.mission_id, episode_id)
  end

  @doc "QA-13201: one page of an episode's older events (`Cadence.Telemetry.Alarms.page_episode_events/3`)."
  @spec page_episode_events(Scope.t(), String.t(), String.t(), map()) ::
          {:ok, %{source: atom(), events: [map()], next: term()}} | {:error, term()}
  def page_episode_events(%Scope{} = scope, mission_id, episode_id, filters \\ %{}) do
    with {:ok, mission} <- authorize(scope, mission_id, :read),
         do: DataAlarms.page_episode_events(mission.mission_id, episode_id, filters)
  end

  @doc "The open episode of a spacecraft on a point, with its events (Investigate's context)."
  @spec get_open_episode(Scope.t(), String.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, term()}
  def get_open_episode(%Scope{} = scope, mission_id, spacecraft_id, point_id) do
    with {:ok, mission} <- authorize(scope, mission_id, :read),
         do: DataAlarms.get_open_episode(mission.mission_id, spacecraft_id, point_id)
  end

  @doc "The episode History opens on for a spacecraft (`Cadence.Telemetry.Alarms.History.pick/4`)."
  @spec pick_history_episode(Scope.t(), String.t(), String.t(), String.t() | nil, DateTime.t()) ::
          {:ok, map() | nil} | {:error, term()}
  def pick_history_episode(%Scope{} = scope, mission_id, spacecraft_id, episode_id, now) do
    with {:ok, mission} <- authorize(scope, mission_id, :read),
         do:
           {:ok,
            DataAlarms.pick_history_episode(mission.mission_id, spacecraft_id, episode_id, now)}
  end

  @doc """
  A spacecraft's past episodes for Investigate's History tab (`Cadence.Telemetry.Alarms.history_page/5`):
  `%{stats, page}`, optionally for one point. `opts`: `point_id`, `before`, `limit`, `now`.
  """
  @spec spacecraft_history(Scope.t(), String.t(), String.t(), map()) ::
          {:ok, map()} | {:error, term()}
  def spacecraft_history(%Scope{} = scope, mission_id, spacecraft_id, opts) do
    with {:ok, mission} <- authorize(scope, mission_id, :read) do
      filter = %{spacecraft_id: spacecraft_id, point_id: Map.get(opts, :point_id)}
      {:ok, history(mission.mission_id, filter, opts)}
    end
  end

  @doc """
  An episode with the same alarm's (`scope: :alarm`) or point's (`:point`) earlier episodes:
  `%{episode, stats, page}`. `opts` as `spacecraft_history/4`, plus `scope`.
  """
  @spec episode_history(Scope.t(), String.t(), String.t(), map()) ::
          {:ok, map()} | {:error, term()}
  def episode_history(%Scope{} = scope, mission_id, episode_id, opts) do
    with {:ok, mission} <- authorize(scope, mission_id, :read),
         {:ok, episode} <- DataAlarms.get_episode(mission.mission_id, episode_id),
         {:ok, filter} <-
           DataAlarms.history_filter_for(
             mission.mission_id,
             episode_id,
             Map.get(opts, :scope, :alarm)
           ) do
      {:ok, Map.put(history(mission.mission_id, filter, opts), :episode, episode)}
    end
  end

  defp history(mission_id, filter, opts) do
    now = Map.get_lazy(opts, :now, &DateTime.utc_now/0)

    %{
      stats: DataAlarms.history_stats(mission_id, filter, now),
      page:
        DataAlarms.history_page(
          mission_id,
          filter,
          Map.get(opts, :before),
          Map.get(opts, :limit, 50),
          now
        )
    }
  end

  @spec summary(Scope.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def summary(%Scope{} = scope, mission_id) do
    with {:ok, mission} <- authorize(scope, mission_id, :read),
         do: {:ok, DataAlarms.episode_summary(mission.mission_id)}
  end

  @spec acknowledge(Scope.t(), String.t(), String.t(), String.t() | nil) ::
          {:ok, map()} | {:error, term()}
  def acknowledge(%Scope{} = scope, mission_id, episode_id, note \\ nil) do
    command(scope, mission_id, &DataAlarms.acknowledge(&1, episode_id, &2, note))
  end

  @doc "Assigns the episode to an organization member (`nil` unassigns). Doesn't acknowledge."
  @spec assign(Scope.t(), String.t(), String.t(), String.t() | nil, String.t() | nil) ::
          {:ok, map()} | {:error, term()}
  def assign(%Scope{} = scope, mission_id, episode_id, user_id, note \\ nil) do
    with {:ok, mission} <- authorize(scope, mission_id, :act),
         {:ok, assignee} <- assignee(mission.organization_id, user_id) do
      command(scope, mission_id, &DataAlarms.assign(&1, episode_id, &2, assignee, note))
    end
  end

  @doc "Hands the episode to `to` (or leaves it unassigned for the next shift) with a required note."
  @spec hand_off(Scope.t(), String.t(), String.t(), %{to: String.t() | nil, note: String.t()}) ::
          {:ok, map()} | {:error, term()}
  def hand_off(%Scope{} = scope, mission_id, episode_id, %{note: note} = params) do
    with {:ok, mission} <- authorize(scope, mission_id, :act),
         {:ok, assignee} <- assignee(mission.organization_id, Map.get(params, :to)) do
      command(scope, mission_id, &DataAlarms.hand_off(&1, episode_id, &2, assignee, note))
    end
  end

  @spec add_note(Scope.t(), String.t(), String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def add_note(%Scope{} = scope, mission_id, episode_id, note) do
    command(scope, mission_id, &DataAlarms.add_note(&1, episode_id, &2, note))
  end

  @doc "Console capabilities for alarm actions in this mission."
  @spec permissions(Scope.t(), String.t()) :: {:ok, [String.t()]} | {:error, term()}
  def permissions(%Scope{} = scope, mission_id) do
    case authorize(scope, mission_id, :act) do
      {:ok, _mission} -> {:ok, ["alarm.acknowledge", "alarm.assign"]}
      {:error, :forbidden} -> {:ok, []}
      error -> error
    end
  end

  defp command(scope, mission_id, fun) do
    with {:ok, mission} <- authorize(scope, mission_id, :act),
         {:ok, episode} <- fun.(mission.mission_id, actor(scope)) do
      DataAlarms.missions_changed([mission.mission_id])
      Audited.publish(mission.organization_id, "alarms", mission.mission_id)
      {:ok, DataAlarms.episode_view(episode)}
    end
  end

  defp authorize(%Scope{organization_id: organization_id} = scope, mission_id, action)
       when is_binary(organization_id) and is_binary(mission_id) do
    with {:ok, %Mission{} = mission} <- fetch_mission(organization_id, mission_id),
         :ok <- human(scope, action),
         :ok <- operate(scope, mission) do
      {:ok, mission}
    end
  end

  defp authorize(%Scope{}, _mission_id, _action), do: {:error, :mission_not_found}

  defp fetch_mission(organization_id, mission_id) do
    case Missions.fetch_mission(organization_id, mission_id) do
      {:ok, mission} -> {:ok, mission}
      {:error, _reason} -> {:error, :mission_not_found}
    end
  end

  defp human(%Scope{actor_kind: :user}, :act), do: :ok
  defp human(%Scope{}, :act), do: {:error, :forbidden}
  defp human(%Scope{}, :read), do: :ok

  defp operate(scope, mission) do
    case Policy.authorize(scope, :operate_mission, %{
           organization_id: mission.organization_id,
           mission_id: mission.mission_id
         }) do
      :ok -> :ok
      {:error, _reason} -> {:error, :forbidden}
    end
  end

  defp assignee(_organization_id, nil), do: {:ok, nil}

  defp assignee(organization_id, user_id) when is_binary(user_id) do
    # #469: a member's display name, never an email (reads name them again at read time).
    with {:ok, _membership} <- Accounts.fetch_user_membership(user_id, organization_id),
         {:ok, user} <- Accounts.fetch_user(user_id) do
      {:ok, %{"id" => user.user_id, "name" => member_name(organization_id, user.user_id)}}
    else
      _missing -> {:error, :assignee_not_member}
    end
  end

  defp assignee(_organization_id, _user_id), do: {:error, :assignee_not_member}

  # #469: stored without an email; the name only while a member (reads name it again).
  defp actor(%Scope{user: user} = scope),
    do: %{
      "kind" => "user",
      "id" => user.user_id,
      "name" => member_name(scope.organization_id, user.user_id)
    }

  defp member_name(organization_id, user_id),
    do: Map.get(Accounts.member_display_names(organization_id, [user_id]), user_id)
end
