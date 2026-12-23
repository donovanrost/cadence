defmodule Cadence.ContactPlanning.Planner.RepairLinks do
  @moduledoc """
  Repair runs as links between plans (`RepairChain`): each run that proposed a candidate plan
  from a source plan, with the pairing it persisted (`result_summary_document["replaces"]`,
  `%{new snapshot_id => lost key}`) and the lost bookings single bookings cover
  (`"covered"`, `%{lost key => provider_reservation_id}`, #56), oldest first.
  """

  import Ecto.Query

  alias Cadence.ContactPlanning.Planner.Store.FleetPlanningRunRow
  alias Cadence.Platform.Repo

  @type link :: %{
          run_id: binary(),
          source: binary(),
          plan_id: binary(),
          replaces: map(),
          covered: map()
        }

  @doc """
  Every run of the mission that proposed a candidate plan (a repair or not), oldest first: the one
  read of the planning runs that the plan detail shares (the repair links, the plan's own
  `repair_of` and the run its repair starts from).
  """
  @spec runs(binary(), binary()) :: [struct()]
  def runs(organization_id, mission_id) do
    FleetPlanningRunRow
    |> where(
      [r],
      r.organization_id == ^organization_id and r.mission_id == ^mission_id and
        not is_nil(r.candidate_contact_plan_id)
    )
    |> order_by([r], asc: r.inserted_at, asc: r.fleet_planning_run_id)
    |> Repo.all()
    |> Enum.map(&FleetPlanningRunRow.to_domain/1)
  end

  @spec list(binary(), binary()) :: [link()]
  def list(organization_id, mission_id), do: organization_id |> runs(mission_id) |> links()

  @doc "The repair links among `runs` (`runs/2`'s result): the runs that have a source plan."
  @spec links([struct()]) :: [link()]
  def links(runs) do
    for run <- runs, is_binary(run.source_contact_plan_id) do
      %{
        run_id: run.fleet_planning_run_id,
        source: run.source_contact_plan_id,
        plan_id: run.candidate_contact_plan_id,
        replaces: replaces(run.result_summary_document),
        covered: covered(run.result_summary_document)
      }
    end
  end

  defp replaces(%{"replaces" => replaces}) when is_map(replaces), do: replaces
  defp replaces(_summary), do: %{}

  defp covered(%{"covered" => covered}) when is_map(covered), do: covered
  defp covered(_summary), do: %{}

  @doc "Persists a repair run's pairing (`RepairChain.backfill/2` for runs that predate it)."
  @spec put_replaces(binary(), map()) :: :ok | {:error, term()}
  def put_replaces(run_id, replaces) do
    row = Repo.get!(FleetPlanningRunRow, run_id)
    summary = Map.put(row.result_summary_document || %{}, "replaces", replaces)

    case row |> Ecto.Changeset.change(result_summary_document: summary) |> Repo.update() do
      {:ok, _row} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end
end
