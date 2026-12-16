defmodule CadenceWeb.Console.Workspace.DashboardReadiness do
  @moduledoc """
  The publish-readiness check every dashboard-publishing call carries (DEC-ORCH-12.6).

  Creating, saving, restoring, duplicating and publishing a dashboard make a version current, and
  the version has to pass readiness first: the planner plans every placement against the
  mission's sources. The planner belongs to Reads and Management may not call it, so the console
  hands each publishing use case the check as `publish_readiness:`. This is the one place that
  builds it; a controller or console module that publishes passes `opts/2` and never writes the
  function itself.
  """

  alias Cadence.Workspace.DashboardDefinitions.Contracts.{Document, ValidationResult}
  alias Cadence.Workspace.Dashboards.PublishReadiness

  @type check :: (Document.t() -> ValidationResult.t())

  @doc "`[publish_readiness: fun]` for the organization's mission, ready to merge into call opts."
  @spec opts(binary(), binary()) :: [publish_readiness: check()]
  def opts(organization_id, mission_id),
    do: [publish_readiness: check(organization_id, mission_id)]

  @doc "The readiness check for one organization's mission: a function of the document."
  @spec check(binary(), binary()) :: check()
  def check(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    fn %Document{} = document ->
      PublishReadiness.validate(organization_id, mission_id, document)
    end
  end
end
