defmodule Cadence.ContactPlanning.Plans.PlanningBasisBuilder do
  @moduledoc """
  Builds a `Contracts.PlanningBasis` from the requirement and policy stores. The reads are the ones
  control made one by one before: the policy version, the active policy, requirements by id, and
  the active requirements of a horizon (`ContactRequirements.PlanReads.active_in_window/5`).
  Authorization is the caller's, as it was for each of them.
  """

  alias Cadence.ContactPlanning.ContactRequirements.ContactRequirements
  alias Cadence.ContactPlanning.ContactRequirements.PlanReads
  alias Cadence.ContactPlanning.PlanningPolicies.FleetPlanningPolicies
  alias Cadence.ContactPlanning.Plans.Contracts.PlanningBasis
  alias Cadence.ContactPlanning.Plans.Contracts.PlanningBasis.Query

  @batch_size 500

  @spec build(binary(), binary(), Query.t()) :: {:ok, PlanningBasis.t()} | {:error, term()}
  def build(organization_id, mission_id, %Query{} = query) do
    with {:ok, policy, active, policy_drift} <- policy(organization_id, mission_id, query),
         {:ok, requirements, drift} <-
           requirements(organization_id, mission_id, query.requirements) do
      {:ok,
       %PlanningBasis{
         organization_id: organization_id,
         mission_id: mission_id,
         policy: policy,
         active_policy: active,
         requirements: requirements,
         drift: policy_drift ++ drift,
         read_at: DateTime.utc_now() |> DateTime.truncate(:second)
       }}
    end
  end

  defp policy(_organization_id, _mission_id, %Query{policy: :none}), do: {:ok, nil, nil, []}

  defp policy(organization_id, mission_id, %Query{policy: :active, lock: lock}) do
    reader =
      if lock,
        do: &FleetPlanningPolicies.fetch_active_locked/2,
        else: &FleetPlanningPolicies.fetch_active/2

    with {:ok, _policy, version} <- reader.(organization_id, mission_id),
         do: {:ok, version, identity(version), []}
  end

  defp policy(organization_id, mission_id, %Query{policy: {:exact, policy_id, number}} = query) do
    with {:ok, version} <-
           FleetPlanningPolicies.fetch_version(organization_id, mission_id, policy_id, number),
         {:ok, active, drift} <- compare_active(organization_id, mission_id, version, query) do
      {:ok, version, active, drift}
    end
  end

  defp compare_active(_organization_id, _mission_id, _version, %Query{active_policy: false}),
    do: {:ok, nil, []}

  defp compare_active(organization_id, mission_id, version, %Query{}) do
    with {:ok, _policy, active_version} <-
           FleetPlanningPolicies.fetch_active(organization_id, mission_id) do
      active = identity(active_version)
      {:ok, active, if(active == identity(version), do: [], else: [{:policy, :changed}])}
    end
  end

  defp identity(version) do
    %{
      policy_id: version.fleet_planning_policy_id,
      version: version.version,
      content_sha256: version.content_sha256
    }
  end

  defp requirements(_organization_id, _mission_id, :none), do: {:ok, [], []}

  defp requirements(organization_id, mission_id, {:window, from, until, limit}),
    do: {:ok, PlanReads.active_in_window(organization_id, mission_id, from, until, limit), []}

  defp requirements(organization_id, mission_id, {:ids, ids}) do
    found = fetch_many(organization_id, mission_id, ids)

    {pairs, drift} =
      Enum.reduce(ids, {[], []}, fn id, {pairs, drift} ->
        case Map.get(found, id) do
          nil -> {pairs, [{{:requirement, id}, :missing} | drift]}
          pair -> {[pair | pairs], drift}
        end
      end)

    {:ok, Enum.reverse(pairs), Enum.reverse(drift)}
  end

  defp requirements(organization_id, mission_id, {:pinned, pins}) do
    found = fetch_many(organization_id, mission_id, Enum.map(pins, & &1.contact_requirement_id))

    {pairs, drift} =
      Enum.reduce(pins, {[], []}, fn pin, {pairs, drift} ->
        case current_pair(Map.get(found, pin.contact_requirement_id), pin) do
          {:ok, pair} -> {[pair | pairs], drift}
          {:drift, kind} -> {pairs, [{{:requirement, pin.contact_requirement_id}, kind} | drift]}
        end
      end)

    {:ok, Enum.reverse(pairs), Enum.reverse(drift)}
  end

  defp current_pair(nil, _pin), do: {:drift, :missing}

  defp current_pair(
         {%{lifecycle_state: :active, current_version: version} = requirement, current},
         pin
       )
       when version == pin.contact_requirement_version do
    if current.content_sha256 == pin.input_content_sha256,
      do: {:ok, {requirement, current}},
      else: {:drift, :changed}
  end

  defp current_pair(_found, _pin), do: {:drift, :changed}

  defp fetch_many(organization_id, mission_id, ids) do
    ids
    |> Enum.uniq()
    |> Enum.chunk_every(@batch_size)
    |> Enum.reduce(%{}, fn batch, found ->
      Map.merge(found, ContactRequirements.fetch_many(organization_id, mission_id, batch))
    end)
  end
end
