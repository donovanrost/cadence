defmodule Cadence.Workspace.Dashboards.ReadinessFixtures do
  @moduledoc false

  alias Cadence.Workspace.DashboardDefinitions.Contracts.Document
  alias Cadence.Workspace.Dashboards.PublishReadiness

  @doc """
  The `publish_readiness:` function the publishing use cases take: the real readiness check for
  the organization and mission, as the web layer passes it.
  """
  def check(organization_id, mission_id) do
    fn %Document{} = document ->
      PublishReadiness.validate(organization_id, mission_id, document)
    end
  end
end
