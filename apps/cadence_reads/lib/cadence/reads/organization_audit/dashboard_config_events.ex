defmodule Cadence.Reads.OrganizationAudit.DashboardConfigEvents do
  @moduledoc """
  A mission's dashboard configuration audit lines (`Management.Dashboards.list_config_audit/2`),
  already audit events. Owned by Workspace (dashboards).
  """

  @behaviour Cadence.Reads.OrganizationAudit.Contracts.Source

  alias Cadence.Management.Dashboards

  @impl true
  def entries_since(organization_id, {:mission, mission_id}, _since),
    do: Dashboards.list_config_audit(organization_id, mission_id)

  def entries_since(_organization_id, :organization, _since), do: []
end
