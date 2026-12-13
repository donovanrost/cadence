defmodule Cadence.Management.ContactRequirements.PlanReads do
  @moduledoc """
  The requirement reads the plan side needs: the approval-time lock, a plan version's exact
  requirement versions, and the run store's pinned and windowed requirement queries. They are
  statements moved verbatim out of `ContactPlanApprovals`, `ContactPlans` and `FleetPlanningRuns`
  when requirement rows became a feature of their own (Z1-S5a); the callers keep the logic around them.
  """

  import Ecto.Query

  alias Cadence.Management.ContactRequirements.Store.{
    ContactRequirementRow,
    ContactRequirementVersionRow
  }

  alias Cadence.Platform.Repo

  @doc """
  The plan approval's requirement check: locks the requirement row `FOR UPDATE` (inside the caller's
  transaction), then checks it is active and still at `requirement_version`, and returns its current
  version. Moved verbatim from `ContactPlanApprovals`; two concurrent approvals serialize here.
  """
  def lock_current(version, requirement_id, requirement_version) do
    version
    |> lock_requirement_row(requirement_id)
    |> validate_current_requirement(requirement_version)
  end

  defp lock_requirement_row(version, requirement_id) do
    ContactRequirementRow
    |> where(
      [requirement],
      requirement.organization_id == ^version.organization_id and
        requirement.mission_id == ^version.mission_id and
        requirement.contact_requirement_id == ^requirement_id
    )
    |> lock("FOR UPDATE")
    |> Repo.one()
  end

  defp validate_current_requirement(nil, _version),
    do: {:error, :contact_plan_requirement_not_found}

  defp validate_current_requirement(%ContactRequirementRow{lifecycle_state: state}, _version)
       when state != "active",
       do: {:error, :contact_plan_requirement_not_active}

  defp validate_current_requirement(%ContactRequirementRow{current_version: current}, expected)
       when current != expected,
       do: {:error, :contact_plan_requirement_changed}

  defp validate_current_requirement(row, _version), do: fetch_current_requirement_version(row)

  defp fetch_current_requirement_version(row) do
    case Repo.get_by(ContactRequirementVersionRow,
           organization_id: row.organization_id,
           mission_id: row.mission_id,
           contact_requirement_id: row.contact_requirement_id,
           version: row.current_version
         ) do
      nil -> {:error, :contact_plan_requirement_version_not_found}
      version_row -> {:ok, ContactRequirementVersionRow.to_domain(version_row)}
    end
  end

  @doc "The exact requirement versions a plan version references (`%{\"id\", \"version\"}` refs), or not found."
  def fetch_referenced_versions(organization_id, mission_id, refs) do
    required_keys = MapSet.new(refs, &{&1["id"], &1["version"]})
    requirement_ids = refs |> Enum.map(& &1["id"]) |> Enum.uniq()

    requirements =
      ContactRequirementVersionRow
      |> where(
        [version],
        version.organization_id == ^organization_id and version.mission_id == ^mission_id and
          version.contact_requirement_id in ^requirement_ids
      )
      |> Repo.all()
      |> Enum.map(&ContactRequirementVersionRow.to_domain/1)
      |> Enum.filter(&MapSet.member?(required_keys, {&1.contact_requirement_id, &1.version}))
      |> Enum.sort_by(&{&1.contact_requirement_id, &1.version})

    if length(requirements) == MapSet.size(required_keys),
      do: {:ok, requirements},
      else: {:error, :contact_plan_requirement_version_not_found}
  end

  @doc """
  Joins a query of run requirement refs (binding `ref`, with `contact_requirement_id` and
  `contact_requirement_version`) to the requirement and the pinned version rows, in that binding
  order. The scoped ref names an exact version through its FK, and that version has a scoped FK to
  the requirement. Join through those keys before testing for drift so PostgreSQL can use the
  requirement's primary key even on a freshly populated mission. Moved verbatim from the run store.
  """
  def join_pinned(refs_query) do
    refs_query
    |> join(:inner, [ref], requirement in ContactRequirementRow,
      on: requirement.contact_requirement_id == ref.contact_requirement_id
    )
    |> join(:inner, [ref], version in ContactRequirementVersionRow,
      on:
        version.contact_requirement_id == ref.contact_requirement_id and
          version.version == ref.contact_requirement_version
    )
  end

  @doc "The domain value of a requirement version row returned by `join_pinned/1`."
  def version_from_row(row), do: ContactRequirementVersionRow.to_domain(row)

  @doc """
  Active requirements overlapping the horizon, ordered by `latest_end` then id, at most `limit`
  (the caller asks for one more than its cap to detect overflow). Moved verbatim from the run store.
  """
  def active_in_window(organization_id, mission_id, horizon_start, horizon_end, limit) do
    ContactRequirementRow
    |> join(:inner, [r], v in ContactRequirementVersionRow,
      on:
        v.contact_requirement_id == r.contact_requirement_id and
          v.version == r.current_version and v.organization_id == r.organization_id and
          v.mission_id == r.mission_id
    )
    |> where(
      [r, v],
      r.organization_id == ^organization_id and r.mission_id == ^mission_id and
        r.lifecycle_state == "active" and v.earliest_start < ^horizon_end and
        v.latest_end > ^horizon_start
    )
    |> order_by([r, v], asc: v.latest_end, asc: r.contact_requirement_id)
    |> limit(^limit)
    |> select([r, v], {r, v})
    |> Repo.all()
    |> Enum.map(fn {r, v} ->
      {ContactRequirementRow.to_domain(r), ContactRequirementVersionRow.to_domain(v)}
    end)
  end
end
