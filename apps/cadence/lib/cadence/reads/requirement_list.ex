defmodule Cadence.Reads.RequirementList do
  @moduledoc """
  Contact requirement reads for the planning screens that no write path uses: a mission's
  requirements at their current version, and exact pinned versions. Moved out of
  `Management.ContactRequirements` (Z1-S5c), statements unchanged; Reads may read its rows.
  """

  import Ecto.Query

  alias Cadence.Management.ContactRequirements.Contracts.{
    ContactRequirement,
    ContactRequirementVersion
  }

  alias Cadence.Management.ContactRequirements.Store.{
    ContactRequirementRow,
    ContactRequirementVersionRow
  }

  alias Cadence.Platform.BulkLookup
  alias Cadence.Platform.Repo

  @doc "Exact mission requirement versions keyed by `{requirement_id, version}`."
  def fetch_versions(org, mission, pins) do
    ContactRequirementVersionRow
    |> where([r], r.organization_id == ^org and r.mission_id == ^mission)
    |> BulkLookup.by_version(:contact_requirement_id, pins)
    |> Map.new(
      &{{&1.contact_requirement_id, &1.version}, ContactRequirementVersionRow.to_domain(&1)}
    )
  end

  @spec list(binary(), binary(), keyword()) ::
          [{ContactRequirement.t(), ContactRequirementVersion.t()}]
  def list(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    ContactRequirementRow
    |> join(:inner, [requirement], version in ContactRequirementVersionRow,
      on:
        version.organization_id == requirement.organization_id and
          version.mission_id == requirement.mission_id and
          version.contact_requirement_id == requirement.contact_requirement_id and
          version.version == requirement.current_version
    )
    |> where(
      [requirement],
      requirement.organization_id == ^organization_id and requirement.mission_id == ^mission_id
    )
    |> maybe_filter_lifecycle(opts[:lifecycle_state])
    |> order_by([requirement, version],
      asc: version.latest_end,
      desc: version.priority,
      asc: requirement.contact_requirement_id
    )
    |> select([requirement, version], {requirement, version})
    |> Repo.all()
    |> Enum.map(fn {requirement, version} ->
      {ContactRequirementRow.to_domain(requirement),
       ContactRequirementVersionRow.to_domain(version)}
    end)
  end

  defp maybe_filter_lifecycle(query, nil), do: query

  defp maybe_filter_lifecycle(query, lifecycle_state)
       when lifecycle_state in [:active, :closed, :canceled] do
    where(query, [requirement], requirement.lifecycle_state == ^Atom.to_string(lifecycle_state))
  end
end
