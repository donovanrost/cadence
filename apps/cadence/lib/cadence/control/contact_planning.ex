defmodule Cadence.Control.ContactPlanning do
  @moduledoc """
  The control half of contact planning: what runs a plan once operators have authored the intent
  (`Cadence.Management.ContactPlanning`).

  It owns the planner and the fleet planner and search that turn a requirement and a policy into
  planning runs, the fleet automation that acts on a run under an automation grant, repairs and
  their chains, the execution of an approved plan into execution items, and the booking outcomes
  that settle them.

  This module is the surface other layers call: the repair chain of a plan and the execution
  items of a plan version. Everything else in the feature is internal.
  """

  alias Cadence.Control.ContactPlanning.{ContactPlanExecutions, FleetRepairs, RepairChain}

  @doc "The repair chain of `plan_id`: the plan, the repairs applied to it and the bookings they hold."
  @spec load_repair_chain(binary(), binary(), binary()) ::
          {:ok, RepairChain.t()} | {:error, :contact_plan_not_found}
  def load_repair_chain(organization_id, mission_id, plan_id),
    do: RepairChain.load(organization_id, mission_id, plan_id)

  @doc "The bookings of `chain` that were lost (rejected or failed) and are still wanted."
  @spec lost_bookings(RepairChain.t()) :: [struct()]
  def lost_bookings(chain), do: RepairChain.lost_bookings(chain)

  @doc "The run that proposed the head of `plan_id`'s chain: the source a new repair starts from."
  @spec repair_source_run(binary(), binary(), binary()) ::
          {:ok, struct()} | {:error, :repair_source_not_found}
  def repair_source_run(organization_id, mission_id, plan_id),
    do: RepairChain.head_run(organization_id, mission_id, plan_id)

  @doc "What a repair run proposes, for its diff: the bookings it started from and the passes it proposes."
  @spec repair_review_passes(struct()) ::
          %{before: [struct()], after: [struct()], locked: MapSet.t()} | nil
  def repair_review_passes(run), do: RepairChain.review_passes(run)

  @doc "The replacements across the chains of `plan_ids`, keyed by the lost booking they replace."
  @spec repair_replacements(binary(), binary(), [binary()]) :: %{binary() => map()}
  def repair_replacements(organization_id, mission_id, plan_ids),
    do: RepairChain.replacements_for(organization_id, mission_id, plan_ids)

  @doc "The attempt number a repair of `run`'s chain would be (1 for a first repair)."
  @spec next_repair_attempt(binary(), binary(), struct()) ::
          {:ok, pos_integer()} | {:error, term()}
  def next_repair_attempt(organization_id, mission_id, run),
    do: FleetRepairs.next_attempt(organization_id, mission_id, run)

  @doc "The execution items of one plan version, in order."
  @spec execution_items(binary(), binary(), binary(), pos_integer()) :: [struct()]
  def execution_items(organization_id, mission_id, plan_id, plan_version),
    do: ContactPlanExecutions.list(organization_id, mission_id, plan_id, plan_version)
end
