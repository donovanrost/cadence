defmodule Cadence.Workspace.OrganizationAudit.DashboardConfigEvents do
  @moduledoc """
  A mission's dashboard configuration audit lines (`Workspace.DashboardDefinitions.list_config_audit/2`),
  already audit events. Owned by Workspace (dashboards).
  """

  @behaviour Cadence.Contribution.Audit.Source

  alias Cadence.Workspace.DashboardDefinitions

  @impl true
  def entries_since(organization_id, {:mission, mission_id}, _since),
    do: DashboardDefinitions.list_config_audit(organization_id, mission_id)

  def entries_since(_organization_id, :organization, _since), do: []
end
