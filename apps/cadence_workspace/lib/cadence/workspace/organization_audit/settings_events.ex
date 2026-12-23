defmodule Cadence.Workspace.OrganizationAudit.SettingsEvents do
  @moduledoc """
  Settings changes for the organization audit (`kind: "config"`): one entry per saved revision
  of a section, for the organization's defaults (`mission_id` nil) or a mission's override.

  A system write may rewrite several of a mission's sections. Those revisions make one entry for
  the mission (ux), by the system
  (`actor` nil), with no target, at its last write.
  """

  @behaviour Cadence.Contribution.Audit.Source

  alias Cadence.Platform.Missions
  alias Cadence.Platform.ScopedSettings
  alias Cadence.Workspace.OrganizationAudit.ApprovalSettingLines

  @settings [
    {"cadence.governance", "Governance"},
    {"cadence.configuration", "Configuration"},
    {"cadence.pass_review", "Pass review"}
  ]

  @impl true
  def entries_since(organization_id, {:missions, mission_ids}, since),
    do: list(organization_id, mission_ids, since)

  def entries_since(organization_id, :organization, since),
    do: list(organization_id, [nil], since)

  # One read of the sections' revisions of every scope asked for. Every migration revision comes
  # back whatever `since` is (the "migrated" line sums the same ones as ever); the projection
  # drops what is older than `since`. A scope's events keep the order a read of that scope alone
  # gave: its changes (sections in turn, newest first), then its migrated line. The events carry
  # no mission but `mission_id`: the projection names the mission of the scope.
  defp list(organization_id, scopes, since) do
    by_scope =
      organization_id
      |> ScopedSettings.history_many(scopes, Enum.map(@settings, &elem(&1, 0)), since)
      |> Enum.map(&entry/1)
      |> Enum.group_by(& &1.mission_id)

    names = names(organization_id, by_scope)

    Enum.flat_map(scopes, fn mission_id ->
      entries = by_scope |> Map.get(mission_id, []) |> Enum.sort_by(&section_pos/1)
      {migrated, changed} = Enum.split_with(entries, &is_map(&1.migration))
      where = if mission_id, do: "", else: " (organization default)"
      mission = mission_ref(mission_id, changed, names)

      Enum.map(changed, &changed(&1, where, mission, names)) ++ migrated(migrated, mission_id)
    end)
  end

  defp section_pos(entry), do: Enum.find_index(@settings, &(elem(&1, 0) == entry.section))

  # A scope's entry with its time and its section's title.
  defp entry(entry) do
    {:ok, at, _offset} = DateTime.from_iso8601(entry.saved_at)
    {section, title} = List.keyfind(@settings, entry.section_id, 0)
    Map.merge(entry, %{at: at, section: section, title: title})
  end

  # #430 and #233: an approval-setting line names the missions it moved, and its own mission, as
  # the organization names them now (read once, and only when an entry has a line to word).
  defp names(organization_id, by_scope) do
    if Enum.any?(by_scope, fn {_scope, entries} -> Enum.any?(entries, &is_map(&1.audit)) end),
      do: Map.new(Missions.list_missions(organization_id), &{&1.mission_id, &1.display_name}),
      else: %{}
  end

  defp mission_ref(nil, _entries, _names), do: nil

  defp mission_ref(mission_id, entries, names) do
    if Enum.any?(entries, &is_map(&1.audit)),
      do: %{id: mission_id, name: Map.get(names, mission_id)}
  end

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
      mission_id: entry.mission_id,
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
        mission_id: mission_id,
        reason: nil
      }
    ]
  end
end
