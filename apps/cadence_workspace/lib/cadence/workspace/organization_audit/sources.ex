defmodule Cadence.Workspace.OrganizationAudit.Sources do
  @moduledoc """
  Runs the registered organization audit sources (`Contracts.Source`, listed in
  `config :cadence_workspace, :organization_audit_sources`, in the order the log merges them).

  `collect/2` asks every source for every mission of the organization and for the organization
  itself, drops what is before `since`, gives a mission's events its mission (named as the
  organization names it now, kept live by the screen), and returns each with where it sits in the
  merge: the mission's position, the source's position and the event's position in that source's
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

    mission_entries =
      for {mission, mission_pos} <- Enum.with_index(missions),
          ref = %{id: mission.mission_id, name: mission.display_name},
          entry <-
            run(sources, organization_id, {:mission, mission.mission_id}, since, mission_pos, ref),
          do: entry

    mission_entries ++
      run(sources, organization_id, :organization, since, @organization_position, nil)
  end

  defp run(sources, organization_id, scope, since, mission_pos, ref) do
    scope_mission_id = scope_mission_id(scope)

    Enum.flat_map(sources, fn {source, source_pos} ->
      organization_id
      |> source.entries_since(scope, since)
      |> Enum.filter(&since?(&1, since))
      |> Enum.map(&%{&1 | mission: &1.mission || ref})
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
    end)
  end

  defp scope_mission_id({:mission, id}), do: id
  defp scope_mission_id(:organization), do: nil

  defp since?(_event, nil), do: true
  defp since?(event, since), do: not DateTime.before?(event.at, since)
end
