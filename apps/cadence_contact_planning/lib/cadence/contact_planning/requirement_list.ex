defmodule Cadence.ContactPlanning.RequirementList do
  @moduledoc """
  Contact requirement reads for the planning screens that no write path uses: exact pinned
  versions. Moved out of
  `ContactPlanning.ContactRequirements` (Z1-S5c), statements unchanged; Reads may read its rows.
  """

  import Ecto.Query

  alias Cadence.ContactPlanning.ContactRequirements.Store.ContactRequirementVersionRow

  alias Cadence.Platform.BulkLookup

  @doc "Exact mission requirement versions keyed by `{requirement_id, version}`."
  def fetch_versions(org, mission, pins) do
    ContactRequirementVersionRow
    |> where([r], r.organization_id == ^org and r.mission_id == ^mission)
    |> BulkLookup.by_version(:contact_requirement_id, pins)
    |> Map.new(
      &{{&1.contact_requirement_id, &1.version}, ContactRequirementVersionRow.to_domain(&1)}
    )
  end
end
