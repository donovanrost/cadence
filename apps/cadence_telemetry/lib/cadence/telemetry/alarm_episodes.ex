defmodule Cadence.Telemetry.AlarmEpisodes do
  @moduledoc """
  Console read of alarm episodes (`docs/apogee/domain/alarm-lifecycle.md` §4): one fetch renders
  the list. Each episode carries its spacecraft (`id, name, scid, plane`), point (`id, name, unit`) and,
  for ground limits, the thresholds of the limit definition in effect.

  `point.unit` comes from the catalog declarations of the active binding set
  (`Cadence.Telemetry.PointInfo`); it is `nil` when the catalog has no unit for the point.
  """

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.SpacecraftMetadata
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Telemetry.AlarmActions
  alias Cadence.Telemetry.AlarmEpisodes.{People, Triggers}
  alias Cadence.Telemetry.Alarms, as: DataAlarms
  alias Cadence.Telemetry.Limits
  alias Cadence.Telemetry.PointInfo

  @doc """
  One page of episodes with the summary and `next_cursor` (U69 A6d; `nil` on the last page).
  `filters[:cursor]` is a previous page's `next_cursor`.
  """
  @spec list(Scope.t(), String.t(), map()) ::
          {:ok, %{episodes: [map()], summary: map(), next_cursor: binary() | nil}}
          | {:error, term()}
  def list(%Scope{} = scope, mission_id, filters \\ %{}) do
    with {:ok, after_key} <- DataAlarms.decode_cursor(Map.get(filters, :cursor)),
         filters = filters |> Map.delete(:cursor) |> Map.put(:after, after_key),
         {:ok, page} <- AlarmActions.page_episodes(scope, mission_id, filters),
         {:ok, summary} <- AlarmActions.summary(scope, mission_id) do
      {:ok,
       %{
         episodes: enrich(scope.organization_id, mission_id, page.episodes),
         summary: put_change_spacecraft(scope.organization_id, mission_id, summary),
         next_cursor: DataAlarms.encode_cursor(page.next)
       }}
    end
  end

  @spec get(Scope.t(), String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def get(%Scope{} = scope, mission_id, episode_id) do
    with {:ok, episode} <- AlarmActions.get_episode(scope, mission_id, episode_id) do
      [enriched] = enrich(scope.organization_id, mission_id, [episode])
      {:ok, enriched}
    end
  end

  @doc """
  QA-13201: one page of an episode's events older than `filters[:cursor]` (the episode detail's
  `events_older_cursor`, or a previous page's `next_cursor`), oldest first within the page, named
  and sampled as the detail's events are. `next_cursor` is `nil` at the start of the history.
  """
  @spec events_page(Scope.t(), String.t(), String.t(), map()) ::
          {:ok, %{events: [map()], next_cursor: binary() | nil}} | {:error, term()}
  def events_page(%Scope{} = scope, mission_id, episode_id, filters \\ %{}) do
    with {:ok, before_key} <- DataAlarms.decode_event_cursor(Map.get(filters, :cursor)),
         filters = filters |> Map.delete(:cursor) |> Map.put(:before, before_key),
         {:ok, page} <- AlarmActions.page_episode_events(scope, mission_id, episode_id, filters) do
      [named] = People.put(scope.organization_id, [%{events: page.events}])

      {:ok,
       %{
         events:
           Triggers.put_events(scope.organization_id, mission_id, page.source, named.events),
         next_cursor: DataAlarms.encode_event_cursor(page.next)
       }}
    end
  end

  @doc "The open episode of a spacecraft on a point with its events, enriched as `get/3`."
  @spec get_open(Scope.t(), String.t(), String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def get_open(%Scope{} = scope, mission_id, spacecraft_id, point_id) do
    with {:ok, episode} <-
           AlarmActions.get_open_episode(scope, mission_id, spacecraft_id, point_id) do
      [enriched] = enrich(scope.organization_id, mission_id, [episode])
      {:ok, enriched}
    end
  end

  @doc """
  The spacecraft's newest cleared episode (`nil` when it has none), enriched as in `list/3` but
  without the mission summary the list carries.
  """
  @spec newest_cleared(Scope.t(), String.t(), String.t()) :: {:ok, map() | nil} | {:error, term()}
  def newest_cleared(%Scope{} = scope, mission_id, spacecraft_id) do
    filters = %{state: "cleared", spacecraft_id: spacecraft_id, limit: 1}

    with {:ok, page} <- AlarmActions.page_episodes(scope, mission_id, filters) do
      case enrich(scope.organization_id, mission_id, page.episodes) do
        [episode] -> {:ok, episode}
        [] -> {:ok, nil}
      end
    end
  end

  # The newest change names its craft too (the header line), so the console reads no fleet page.
  defp put_change_spacecraft(
         organization_id,
         mission_id,
         %{latest_change: %{} = change} = summary
       ) do
    craft =
      organization_id
      |> spacecraft(mission_id, [%{spacecraft_id: change.spacecraft_id}])
      |> Map.get(change.spacecraft_id)

    %{summary | latest_change: Map.put(change, :spacecraft, craft)}
  end

  defp put_change_spacecraft(_organization_id, _mission_id, summary), do: summary

  defp enrich(organization_id, mission_id, episodes) do
    spacecraft = spacecraft(organization_id, mission_id, episodes)
    thresholds = thresholds(organization_id, mission_id, episodes)
    points = if episodes == [], do: %{}, else: PointInfo.by_id(organization_id, mission_id)

    episodes
    |> Enum.map(fn episode ->
      episode
      |> Map.put(:spacecraft, Map.get(spacecraft, episode.spacecraft_id))
      |> Map.put(:point, Map.put(episode.point, :unit, unit(points, episode.point.id)))
      |> Map.put(:thresholds, Map.get(thresholds, definition_key(episode)))
    end)
    # U68 R5: the producing definition and the triggering sample.
    |> then(&Triggers.put(organization_id, mission_id, &1))
    # #469: people named only as members of the organization, checked now.
    |> then(&People.put(organization_id, &1))
    |> Enum.map(&put_older_cursor/1)
  end

  # The key of the oldest event held, as the opaque cursor of the page before it.
  defp put_older_cursor(%{events_older: key} = episode) do
    episode
    |> Map.delete(:events_older)
    |> Map.put(:events_older_cursor, DataAlarms.encode_event_cursor(key))
  end

  defp put_older_cursor(episode), do: episode

  defp spacecraft(organization_id, mission_id, episodes) do
    episodes
    |> Enum.map(& &1.spacecraft_id)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.chunk_every(100)
    |> Enum.reduce(%{}, fn ids, acc ->
      {:ok, found} = Spacecraft.fetch_spacecrafts(organization_id, mission_id, ids)

      Enum.reduce(found, acc, fn {id, sc}, inner ->
        Map.put(inner, id, %{
          id: id,
          name: sc.display_name,
          scid: sc.scid,
          plane: SpacecraftMetadata.integer(sc.metadata, "plane")
        })
      end)
    end)
  end

  defp thresholds(organization_id, mission_id, episodes) do
    episodes
    |> Enum.map(&definition_key/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Map.new(fn {id, version} = key ->
      case Limits.fetch_limit_definition(organization_id, mission_id, id, version) do
        {:ok, definition} -> {key, definition.thresholds}
        {:error, _reason} -> {key, nil}
      end
    end)
  end

  defp unit(points, point_id),
    do: points |> Map.get(point_id, PointInfo.unknown()) |> Map.get(:unit)

  defp definition_key(%{source: :ground_limit, context: context}) do
    case context do
      %{"limit_definition_id" => id, "limit_definition_version" => version}
      when is_binary(id) and is_integer(version) ->
        {id, version}

      _other ->
        nil
    end
  end

  defp definition_key(_episode), do: nil
end
