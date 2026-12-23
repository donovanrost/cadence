defmodule Cadence.Workspace.OrganizationAudit.Sources do
  @moduledoc """
  Runs the registered organization audit sources (`Contracts.Source`, listed in
  `config :cadence_workspace, :organization_audit_sources`, in the order the log merges them).

  `collect/2` asks every source once for all of the organization's missions and once for the
  organization itself, drops what is before `since`, gives a mission's events its mission (from the
  `mission_id` each carries, named as the organization names it now, kept live by the screen), and
  returns each with where it sits in the merge: the mission's position, the source's position and the event's position in that source's
  answer. `OrganizationAudit.Projection` stores that, so events at one instant read in the order
  the merge always gave them.
  """

  alias Cadence.Platform.Missions

  @organization_position 1_000_000

  @type entry :: %{
          key: binary(),
          scope_mission_id: binary() | nil,
          mission_pos: non_neg_integer(),
          source_pos: non_neg_integer(),
          seq: non_neg_integer(),
          event: map()
        }

  @doc "The configured sources, in merge order."
  @spec modules() :: [module()]
  def modules, do: Application.fetch_env!(:cadence_workspace, :organization_audit_sources)

  @doc "Every entry at or after `since` (all of them for nil)."
  @spec collect(binary(), DateTime.t() | nil) :: [entry()]
  def collect(organization_id, since) do
    sources = Enum.with_index(modules())
    missions = Missions.list_missions(organization_id)
    ids = Enum.map(missions, & &1.mission_id)

    by_source =
      for {source, source_pos} <- sources do
        grouped =
          organization_id
          |> source.entries_since({:missions, ids}, since)
          |> Enum.filter(&since?(&1, since))
          |> Enum.map(&mission_id!(&1, source))
          |> Enum.group_by(& &1.mission_id)

        {source, source_pos, grouped}
      end

    mission_entries =
      for {mission, mission_pos} <- Enum.with_index(missions),
          ref = %{id: mission.mission_id, name: mission.display_name},
          {source, source_pos, grouped} <- by_source,
          entry <-
            entries(
              {source, source_pos},
              Map.get(grouped, mission.mission_id, []),
              {mission.mission_id, mission_pos, ref}
            ),
          do: entry

    organization_entries =
      for {source, source_pos} <- sources,
          events =
            organization_id
            |> source.entries_since(:organization, since)
            |> Enum.filter(&since?(&1, since)),
          entry <- entries({source, source_pos}, events, {nil, @organization_position, nil}),
          do: entry

    mission_entries ++ organization_entries
  end

  defp mission_id!(%{mission_id: id} = event, _source) when is_binary(id), do: event

  defp mission_id!(event, source) do
    raise ArgumentError,
          "#{inspect(source)} returned an event without a mission_id: #{inspect(event.id)}"
  end

  # One source's events for one scope, in the order the source gave them, each with where it sits
  # in the merge. A mission's events with a mission id the organization no longer lists never get
  # here (they have no entry in `grouped`).
  defp entries({source, source_pos}, events, {scope_mission_id, mission_pos, ref}) do
    events
    |> Enum.map(fn event ->
      event |> Map.delete(:mission_id) |> Map.update(:mission, ref, &(&1 || ref))
    end)
    |> Enum.with_index()
    |> Enum.map_reduce(%{}, fn {event, seq}, seen ->
      nth = Map.get(seen, event.id, 0)

      entry = %{
        key: "#{inspect(source)}|#{scope_mission_id}|#{event.id}|#{nth}",
        scope_mission_id: scope_mission_id,
        mission_pos: mission_pos,
        source_pos: source_pos,
        seq: seq,
        event: event
      }

      {entry, Map.put(seen, event.id, nth + 1)}
    end)
    |> elem(0)
  end

  defp since?(_event, nil), do: true
  defp since?(event, since), do: not DateTime.before?(event.at, since)
end
