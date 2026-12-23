defmodule Cadence.Workspace.AlarmPage do
  @moduledoc """
  The alarm episodes screen's read (QA-5003): `Telemetry.AlarmEpisodes` (the page, each episode's
  spacecraft with name, SCID and plane) plus the contact facts of the page's spacecraft from
  `Contacts.ReservationContactSummary.for_spacecraft/4`, so the console reads no fleet page for
  the Next contact column. Contacts is not Telemetry's to read; Workspace composes the two.

  `in_contact` and `next_aos_at` are `nil` when the mission tracks no reservations (not tracked is
  not the same as no contact). Nothing here filters or orders by a contact fact: they decorate the
  rows of one page by id.
  """

  alias Cadence.Contacts.ReservationContactSummary
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Telemetry.AlarmEpisodes

  @spec list(Scope.t(), String.t(), map()) :: {:ok, map()} | {:error, term()}
  def list(%Scope{} = scope, mission_id, filters) do
    with {:ok, page} <- AlarmEpisodes.list(scope, mission_id, filters) do
      {:ok, %{page | episodes: decorate(scope.organization_id, mission_id, page.episodes)}}
    end
  end

  @spec get(Scope.t(), String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def get(%Scope{} = scope, mission_id, episode_id) do
    with {:ok, episode} <- AlarmEpisodes.get(scope, mission_id, episode_id) do
      [decorated] = decorate(scope.organization_id, mission_id, [episode])
      {:ok, decorated}
    end
  end

  defp decorate(_org, _mission, []), do: []

  defp decorate(org, mission, episodes) do
    ids =
      episodes
      |> Enum.flat_map(fn episode ->
        if episode.spacecraft, do: [episode.spacecraft.id], else: []
      end)
      |> Enum.uniq()

    contacts = ReservationContactSummary.for_spacecraft(org, mission, ids, DateTime.utc_now())

    Enum.map(episodes, fn
      %{spacecraft: nil} = episode ->
        episode

      %{spacecraft: craft} = episode ->
        facts =
          if contacts.tracked?,
            do: Map.get(contacts.by_spacecraft, craft.id, %{in_contact: false, next_aos_at: nil}),
            else: %{in_contact: nil, next_aos_at: nil}

        %{episode | spacecraft: Map.merge(craft, facts)}
    end)
  end
end
