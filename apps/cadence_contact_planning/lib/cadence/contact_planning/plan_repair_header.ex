defmodule Cadence.ContactPlanning.PlanRepairHeader do
  @moduledoc """
  The Re-plan screen's header for a plan (ux U76; console K2): what a repair started now would
  cover and how many attempts the planning policy has left, before anything starts.

  `nil` when the plan has no source run to repair from. Otherwise `%{window: %{from, to},
  horizon_seconds, attempts: %{used, max}, available, cause}`: the window a repair POSTed without
  one covers (now to the source run's horizon end); the policy's `repair_horizon_seconds` and
  `max_repair_attempts`; `used`, the repairs already made on the plan's chain; `available`, false
  when none are left or nothing is lost to repair. `cause` is nil for now (U76 words that case).
  """

  alias Cadence.ContactPlanning.Planner
  alias Cadence.ContactPlanning.Plans, as: PlanRecords
  alias Cadence.ContactPlanning.Plans.Contracts.PlanningBasis

  @doc """
  The header of `plan_id`. `opts[:chain]` is the plan's repair chain when the caller has loaded it
  (`Planner.load_repair_chain/4`'s result): the chain is then read once for the caller and here.
  """
  @spec for_plan(binary(), binary(), binary(), DateTime.t(), keyword()) :: map() | nil
  def for_plan(organization_id, mission_id, plan_id, %DateTime{} = now, opts \\ []) do
    chain =
      Keyword.get_lazy(opts, :chain, fn ->
        Planner.load_repair_chain(organization_id, mission_id, plan_id)
      end)

    with {:ok, run} <-
           Planner.repair_source_run(organization_id, mission_id, plan_id, chain: chain),
         {:ok, chain} <- chain,
         {:ok, next} <-
           Planner.next_repair_attempt(organization_id, mission_id, run, runs: chain.runs),
         {:ok, %{policy: policy}} <-
           PlanRecords.planning_basis(organization_id, mission_id, %PlanningBasis.Query{
             policy: :active
           }) do
      document = policy.automation_repair_document
      max = document["max_repair_attempts"]

      %{
        window: %{from: now, to: run.horizon_end},
        horizon_seconds: document["repair_horizon_seconds"],
        attempts: %{used: next - 1, max: max},
        available: next <= max and Planner.lost_bookings(chain) != [],
        cause: nil
      }
    else
      _not_repairable -> nil
    end
  end
end
