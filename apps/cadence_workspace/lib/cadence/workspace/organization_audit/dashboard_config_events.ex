defmodule Cadence.Workspace.OrganizationAudit.DashboardConfigEvents do
  @moduledoc """
  The missions' dashboard configuration audit lines (`Workspace.DashboardDefinitions.list_config_audit/3`,
  one read for all of them), already audit events. Owned by Workspace (dashboards).
  """

  @behaviour Cadence.Contribution.Audit.Source

  alias Cadence.Workspace.DashboardDefinitions

  @impl true
  def entries_since(organization_id, {:missions, mission_ids}, since),
    do: DashboardDefinitions.list_config_audit(organization_id, mission_ids, since)

  def entries_since(_organization_id, :organization, _since), do: []
end
