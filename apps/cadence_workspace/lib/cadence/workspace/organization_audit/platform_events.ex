defmodule Cadence.Workspace.OrganizationAudit.PlatformEvents do
  @moduledoc """
  The platform team's acts in this organization (`kind: "platform"`). Owned by Platform
  (`Platform.PlatformAudit`). The organization's events at or after `since` (all for nil).
  """

  @behaviour Cadence.Contribution.Audit.Source

  alias Cadence.Workspace.Administration.PlatformAudit

  @all 2_000_000_000

  @impl true
  def entries_since(organization_id, :organization, since),
    do: PlatformAudit.for_organization(organization_id, @all, since)

  def entries_since(_organization_id, {:missions, _mission_ids}, _since), do: []
end
