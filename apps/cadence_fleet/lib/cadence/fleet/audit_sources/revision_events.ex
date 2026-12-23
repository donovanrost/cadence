defmodule Cadence.Fleet.AuditSources.RevisionEvents do
  @moduledoc """
  The missions' applied configuration revisions for the organization audit (`kind: "config"`):
  "Applied r6 · 2 changes" or "Rolled back to r4". Owned by Fleet (`Fleet.ChangeSets`).
  One read of the applied revisions of all the organization's missions, from `since`.
  """

  @behaviour Cadence.Contribution.Audit.Source

  alias Cadence.Contribution.Audit.Event
  alias Cadence.Fleet.ChangeSets

  @impl true
  def entries_since(organization_id, {:missions, mission_ids}, since) do
    organization_id
    |> ChangeSets.applied_revisions(mission_ids, since)
    |> Enum.map(&event/1)
  end

  def entries_since(_organization_id, :organization, _since), do: []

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
      reason: revision.reason,
      mission_id: revision.mission_id
    )
  end

  defp changes(1), do: "1 change"
  defp changes(n), do: "#{n || 0} changes"
end
