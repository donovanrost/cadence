defmodule Cadence.Semantics.PlanDecoder do
  @moduledoc """
  Decodes immutable Mission Model algorithm and monitoring plans for execution.

  Registered algorithms are bound against the registry the caller passes (see
  `Cadence.Semantics.RegisteredRegistry`); the decoder never reads configuration.
  """

  alias Cadence.Catalog.MissionModel.RuntimePlan
  alias Cadence.Semantics.{AlgorithmPlan, MonitoringPlan, RegisteredRegistry}

  @spec decode(%{optional(atom()) => RuntimePlan.t()}, map()) :: map()
  def decode(plans, registry) when is_map(plans) do
    %{
      algorithms:
        plans
        |> Map.get(:algorithm)
        |> plan_items("algorithms", :algorithms)
        |> Enum.map(&decode_algorithm(&1, registry)),
      monitoring: decode_monitoring(Map.get(plans, :monitoring))
    }
  end

  # The compiled monitoring plan's entries, one policy per parameter per scope (#451, 12-01).
  defp decode_monitoring(plan),
    do: plan |> plan_items("policies", :policies) |> Enum.map(&MonitoringPlan.new/1)

  @spec validate(%{optional(atom()) => RuntimePlan.t()}, map()) :: :ok | {:error, term()}
  def validate(plans, registry) do
    invalid =
      plans
      |> decode(registry)
      |> Map.fetch!(:algorithms)
      |> Enum.find(fn algorithm ->
        is_map(algorithm.implementation) and
          not is_nil(value(algorithm.implementation, :authorization_error))
      end)

    case invalid do
      nil -> :ok
      algorithm -> {:error, {algorithm.algorithm_id, :registered_implementation_not_allowed}}
    end
  end

  @spec registered_execution_basis(%{optional(atom()) => RuntimePlan.t()}, map()) :: [map()]
  def registered_execution_basis(plans, registry) do
    plans
    |> decode(registry)
    |> Map.fetch!(:algorithms)
    |> Enum.flat_map(fn algorithm ->
      implementation = algorithm.implementation

      if value(implementation, :kind) in [:registered, "registered"] do
        [
          %{
            algorithm_id: algorithm.algorithm_id,
            key: value(implementation, :key),
            version: value(implementation, :version),
            artifact_sha256: value(implementation, :artifact_sha256),
            authorization_error: value(implementation, :authorization_error)
          }
        ]
      else
        []
      end
    end)
    |> Enum.sort_by(& &1.algorithm_id)
  end

  @doc "Rechecks admitted executable identities without decoding the model plans."
  @spec registered_execution_basis_current?([map()], map()) :: boolean()
  def registered_execution_basis_current?(basis, registry) when is_list(basis) do
    basis
    |> Enum.uniq_by(&{&1.key, &1.version, &1.artifact_sha256, &1.authorization_error})
    |> Enum.all?(fn expected ->
      current = RegisteredRegistry.bind(Map.put(expected, :kind, :registered), registry)

      current[:artifact_sha256] == expected.artifact_sha256 and
        current[:authorization_error] == expected.authorization_error
    end)
  end

  defp plan_items(nil, _string_key, _atom_key), do: []

  defp plan_items(%RuntimePlan{status: :ready, plan: plan}, string_key, atom_key),
    do: Map.get(plan, string_key, Map.get(plan, atom_key, []))

  defp plan_items(%RuntimePlan{}, _string_key, _atom_key), do: []

  defp decode_algorithm(attrs, registry) do
    plan = AlgorithmPlan.new(attrs)

    %AlgorithmPlan{
      plan
      | implementation: RegisteredRegistry.bind(plan.implementation, registry)
    }
  end

  defp value(map, key, default \\ nil),
    do: Map.get(map, key, Map.get(map, Atom.to_string(key), default))
end
