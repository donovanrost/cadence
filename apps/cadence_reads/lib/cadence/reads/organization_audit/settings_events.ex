defmodule Cadence.Reads.OrganizationAudit.SettingsEvents do
  @moduledoc """
  Settings changes for the organization audit (`kind: "config"`): one entry per saved revision
  of a section, for the organization's defaults (`mission_id` nil) or a mission's override.

  A system write may rewrite several of a mission's sections. Those revisions make one entry for
  the mission (ux), by the system
  (`actor` nil), with no target, at its last write.
  """

  @behaviour Cadence.Reads.OrganizationAudit.Contracts.Source

  alias Cadence.Platform.Missions
  alias Cadence.Platform.ScopedSettings
  alias Cadence.Reads.OrganizationAudit.ApprovalSettingLines

  @settings [
    {"cadence.governance", "Governance"},
    {"cadence.configuration", "Configuration"},
    {"cadence.pass_review", "Pass review"}
  ]

  @impl true
  def entries_since(organization_id, {:mission, mission_id}, _since),
    do: list(organization_id, mission_id)

  def entries_since(organization_id, :organization, _since), do: list(organization_id, nil)

  # Every revision (a section's history is short), so the "migrated" line sums the same ones as
  # ever; the projection drops what is older than `since`. The events carry no mission: the
  # projection names the mission of the scope they were read for.
  defp list(organization_id, mission_id) do
    entries =
      for {section, title} <- @settings,
          entry <- ScopedSettings.history(organization_id, mission_id, section, limit: :all) do
        {:ok, at, _offset} = DateTime.from_iso8601(entry.saved_at)
        Map.merge(entry, %{at: at, section: section, title: title})
      end

    {migrated, changed} = Enum.split_with(entries, &is_map(&1.migration))
    where = if mission_id, do: "", else: " (organization default)"

    names = names(organization_id, mission_id, changed)
    mission = mission_ref(organization_id, mission_id, changed)

    Enum.map(changed, &changed(&1, where, mission, names)) ++
      migrated(migrated, mission_id)
  end

  # #430: an organization approval-setting change lists the missions it moved, named under this
  # organization (read only when an entry has any).
  defp names(organization_id, nil, entries) do
    if Enum.any?(entries, &match?(%{audit: %{"missions" => [_ | _]}}, &1)),
      do: Map.new(Missions.list_missions(organization_id), &{&1.mission_id, &1.display_name}),
      else: %{}
  end

  defp names(_organization_id, _mission_id, _entries), do: %{}

  # An approval-setting line names its mission as the organization names it now (read only when an
  # entry has a line to word).
  defp mission_ref(organization_id, mission_id, entries) when is_binary(mission_id) do
    if Enum.any?(entries, &is_map(&1.audit)) do
      organization_id
      |> Missions.list_missions()
      |> Enum.find(&(&1.mission_id == mission_id))
      |> case do
        nil -> %{id: mission_id, name: nil}
        mission -> %{id: mission_id, name: mission.display_name}
      end
    end
  end

  defp mission_ref(_organization_id, _mission_id, _entries), do: nil

  # #233: an approval setting change says which way it went, with the raw before and after.
  defp changed(%{section: "cadence.governance", audit: audit} = entry, where, mission, names)
       when is_map(audit) do
    case ApprovalSettingLines.line(audit, mission, names) do
      {action, change} ->
        entry |> changed_entry(where) |> Map.merge(%{action: action, change: change})

      nil ->
        changed_entry(entry, where)
    end
  end

  defp changed(entry, where, _mission, _names), do: changed_entry(entry, where)

  defp changed_entry(entry, where) do
    %{
      id: "config:settings:#{entry.section}:#{DateTime.to_unix(entry.at, :microsecond)}",
      at: entry.at,
      # Named by the organization's own Audit rule (OrganizationAudit, #470), from the id.
      actor: %{kind: "user", id: entry.actor_id, name: nil},
      kind: "config",
      action: "Changed #{entry.title} settings#{where}",
      target: %{kind: "settings", id: entry.section, label: entry.title},
      mission: nil,
      reason: nil
    }
  end

  defp migrated([], _mission_id), do: []

  defp migrated(entries, mission_id) do
    at = entries |> Enum.map(& &1.at) |> Enum.max(DateTime)
    governance_kept? = Enum.any?(entries, &(&1.migration["governance_kept"] == true))

    [
      %{
        id: "config:settings_migration:#{mission_id}:#{DateTime.to_unix(at, :microsecond)}",
        at: at,
        actor: nil,
        kind: "config",
        action: ScopedSettings.migration_note(governance_kept?),
        target: nil,
        mission: nil,
        reason: nil
      }
    ]
  end
end
