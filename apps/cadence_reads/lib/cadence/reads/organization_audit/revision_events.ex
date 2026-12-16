defmodule Cadence.Reads.OrganizationAudit.RevisionEvents do
  @moduledoc """
  A mission's applied configuration revisions for the organization audit (`kind: "config"`):
  "Applied r6 · 2 changes" or "Rolled back to r4". Owned by Fleet (`Management.Configuration`).
  Pages back through the ledger newest first until a page reaches back past `since`.
  """

  @behaviour Cadence.Reads.OrganizationAudit.Contracts.Source

  alias Cadence.Management.Configuration
  alias Cadence.Reads.OrganizationAudit.Event

  @page 200

  @impl true
  def entries_since(organization_id, {:mission, mission_id}, since),
    do: organization_id |> revisions(mission_id, since, nil) |> Enum.map(&event/1)

  def entries_since(_organization_id, :organization, _since), do: []

  defp revisions(organization_id, mission_id, since, before) do
    opts = if before, do: [limit: @page, before: before], else: [limit: @page]
    page = Configuration.list_revisions(organization_id, mission_id, opts)
    oldest = List.last(page)

    applied = Enum.filter(page, & &1.applied_at)

    if length(page) < @page or reaches_back?(oldest, since),
      do: applied,
      else: applied ++ revisions(organization_id, mission_id, since, oldest.revision)
  end

  defp reaches_back?(_oldest, nil), do: false
  defp reaches_back?(%{applied_at: nil}, _since), do: false
  defp reaches_back?(%{applied_at: at}, since), do: DateTime.compare(at, since) == :lt

  defp event(revision) do
    action =
      if revision.rolls_back_to,
        do: "Rolled back to r#{revision.rolls_back_to}",
        else: "Applied r#{revision.revision} · #{changes(revision.entry_count)}"

    Event.new("config", revision.applied_at, revision.applied_by, action,
      target: %{
        kind: "revision",
        id: Integer.to_string(revision.revision),
        label: "r#{revision.revision}"
      },
      reason: revision.reason
    )
  end

  defp changes(1), do: "1 change"
  defp changes(n), do: "#{n || 0} changes"
end
