defmodule Cadence.Semantics.PlanIndex do
  @moduledoc """
  A decoded plan map grouped once by key: the `Cadence.Semantics.PlanSource` for the callers that
  hold a decoded plan (replay, comparison, tests). The cost is one pass over the plan per index,
  as the scans it replaced.

  The runtime used to be handed lists and to scan every monitoring plan and every algorithm for
  each update (#451 T1). An index answers the same questions without a scan. The node-cache form
  of the same protocol belongs to the application.
  """

  alias Cadence.Semantics.{AlgorithmPlan, MonitoringPlan, PlanSource}

  @type t :: %__MODULE__{
          monitoring: %{optional(binary()) => [MonitoringPlan.t()]},
          algorithms_by_input: %{optional(binary()) => [AlgorithmPlan.t()]},
          algorithms_by_id: %{optional(binary()) => [AlgorithmPlan.t()]},
          empty?: boolean()
        }

  defstruct monitoring: %{},
            algorithms_by_input: %{},
            algorithms_by_id: %{},
            empty?: true

  @doc """
  A plan source over `plan`: a plan map (`%{algorithms: [...], monitoring: [...]}`) is indexed,
  any struct (an index, a cached plan) is returned as it is.
  """
  @spec wrap(map()) :: struct()
  def wrap(%{__struct__: _} = source), do: source
  def wrap(plan) when is_map(plan), do: from_plan(plan)

  @spec from_plan(map()) :: t()
  def from_plan(plan) when is_map(plan) do
    algorithms = plan |> Map.get(:algorithms, []) |> Enum.map(&algorithm/1)
    monitoring = plan |> Map.get(:monitoring, []) |> Enum.map(&monitoring_plan/1)

    %__MODULE__{
      monitoring: Enum.group_by(monitoring, & &1.parameter_id),
      algorithms_by_input: by_input(algorithms),
      algorithms_by_id: Enum.group_by(algorithms, & &1.algorithm_id),
      empty?: algorithms == [] and monitoring == []
    }
  end

  @doc """
  The algorithms grouped by each parameter they read as an input, a repeated input once, in the
  plan's order. One definition of the grouping for every `PlanSource`.
  """
  @spec by_input([AlgorithmPlan.t()]) :: %{optional(binary()) => [AlgorithmPlan.t()]}
  def by_input(algorithms) do
    algorithms
    |> Enum.flat_map(fn algorithm ->
      algorithm.input_parameter_ids |> Enum.uniq() |> Enum.map(&{&1, algorithm})
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp algorithm(%AlgorithmPlan{} = plan), do: plan
  defp algorithm(attrs), do: AlgorithmPlan.new(attrs)
  defp monitoring_plan(%MonitoringPlan{} = plan), do: plan
  defp monitoring_plan(attrs), do: MonitoringPlan.new(attrs)

  defimpl PlanSource do
    alias Cadence.Semantics.{MonitoringPlan, PlanIndex}

    def monitoring_for(%PlanIndex{monitoring: monitoring}, parameter_id, craft),
      do: monitoring |> Map.get(parameter_id, []) |> MonitoringPlan.resolve(craft)

    def algorithms_for_input(%PlanIndex{algorithms_by_input: by_input}, parameter_id),
      do: Map.get(by_input, parameter_id, [])

    def algorithms_with_id(%PlanIndex{algorithms_by_id: by_id}, algorithm_id),
      do: Map.get(by_id, algorithm_id, [])

    def empty?(%PlanIndex{empty?: empty?}), do: empty?
  end
end
