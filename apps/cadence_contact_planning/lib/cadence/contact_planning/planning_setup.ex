defmodule Cadence.ContactPlanning.PlanningSetup do
  @moduledoc """
  Whether a mission can draft contact plans, and the contact demand for a UTC
  day before any draft exists. Callers authorize first.

  Drafting needs an active fleet planning policy and at least one active
  contact requirement or requirement template. Day demand counts active
  requirements whose window overlaps the day plus template occurrences due
  that day (previewed from each template's schedule; nothing is materialized).
  """

  alias Cadence.ContactPlanning.ContactRequirements
  alias Cadence.ContactPlanning.ContactRequirements.DayDemand
  alias Cadence.ContactPlanning.Plans, as: PlanRecords
  alias Cadence.ContactPlanning.Plans.Contracts.PlanningBasis

  @spec setup(binary(), binary()) :: map()
  def setup(organization_id, mission_id) do
    policy =
      case PlanRecords.planning_basis(organization_id, mission_id, %PlanningBasis.Query{
             policy: :active
           }) do
        {:ok, %{policy: version}} ->
          %{id: version.fleet_planning_policy_id, version: version.version}

        _none ->
          nil
      end

    requirements =
      ContactRequirements.count_current_requirements(organization_id, mission_id,
        lifecycle_state: :active
      )

    templates =
      ContactRequirements.count_requirement_templates(organization_id, mission_id,
        lifecycle_state: :active
      )

    missing =
      Enum.reject(
        [
          if(is_nil(policy), do: "fleet_planning_policy"),
          if(requirements + templates == 0, do: "contact_requirements")
        ],
        &is_nil/1
      )

    %{
      ready: missing == [],
      missing: missing,
      policy: policy,
      requirements: requirements,
      templates: templates
    }
  end

  @spec demand(binary(), binary(), Date.t()) :: map()
  def demand(organization_id, mission_id, %Date{} = day),
    do: organization_id |> demand_days(mission_id, [day]) |> Map.fetch!(day)

  @doc """
  `demand/3` for several UTC days in one statement (DECISIONS #100's day strip): see
  `ContactRequirements.DayDemand`. `%{day => demand}`.
  """
  @spec demand_days(binary(), binary(), [Date.t()]) :: %{Date.t() => map()}
  def demand_days(_organization_id, _mission_id, []), do: %{}

  def demand_days(organization_id, mission_id, days),
    do: DayDemand.days(organization_id, mission_id, days)
end
