defmodule Cadence.Reads.OrganizationAudit.PlatformEvents do
  @moduledoc """
  The platform team's acts in this organization (`kind: "platform"`). Owned by Platform
  (`Platform.PlatformAudit`). Every event of the organization; the platform audit has no "since",
  so the projection drops the older ones.
  """

  @behaviour Cadence.Reads.OrganizationAudit.Contracts.Source

  alias Cadence.Reads.Administration.PlatformAudit

  @all 2_000_000_000

  @impl true
  def entries_since(organization_id, :organization, _since),
    do: PlatformAudit.for_organization(organization_id, @all)

  def entries_since(_organization_id, {:mission, _mission_id}, _since), do: []
end
