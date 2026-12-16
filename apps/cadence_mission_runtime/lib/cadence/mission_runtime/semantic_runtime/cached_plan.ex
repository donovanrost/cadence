defmodule Cadence.MissionRuntime.SemanticRuntime.CachedPlan do
  @moduledoc """
  A node's compiled plan as the semantic runtime asks for it: a plan id and the node's
  `MonitoringPlanCache` table (#451 T1). It is the `Cadence.Semantics.PlanSource` a partition
  holds, whatever the size of the plan: every question is one ETS read that copies the plans of
  that parameter, never the catalog.

  `entries/3` is what a plan contributes to the table; `from_cache/3` reads it back. The
  library's `Cadence.Semantics.PlanIndex` answers the same questions from a decoded plan map,
  with the same answers in the same order.
  """

  alias Cadence.Semantics.{AlgorithmPlan, MonitoringPlan, PlanIndex, PlanSource}

  @type t :: %__MODULE__{table: :ets.table(), plan_id: term(), empty?: boolean()}

  @enforce_keys [:table, :plan_id]
  defstruct [:table, :plan_id, empty?: false]

  @doc "A cached plan over an ETS table filled by `MonitoringPlanCache`, for `plan_id`."
  @spec from_cache(:ets.table(), term(), boolean()) :: t()
  def from_cache(table, plan_id, empty? \\ false),
    do: %__MODULE__{table: table, plan_id: plan_id, empty?: empty?}

  @doc false
  # The entries a plan contributes to the cache, `{key, list}` under `plan_id`: what `from_cache/3`
  # reads back. The grouping is the library's, shared with its map form.
  @spec entries(term(), [AlgorithmPlan.t()], [MonitoringPlan.t()]) :: [{tuple(), list()}]
  def entries(plan_id, algorithms, monitoring) do
    # Per parameter: the mission entries under `:mission`, and for every spacecraft that has entries
    # of its own, that craft's resolved set (resolved here, once, not per update).
    monitoring_entries =
      for {parameter_id, entries} <- Enum.group_by(monitoring, & &1.parameter_id),
          {scope_key, resolved} <- monitoring_scopes(entries),
          do: {{plan_id, :monitoring, parameter_id, scope_key}, resolved}

    input_entries =
      for {parameter_id, plans} <- PlanIndex.by_input(algorithms),
          do: {{plan_id, :algorithms_for, parameter_id}, plans}

    id_entries =
      for {algorithm_id, plans} <- Enum.group_by(algorithms, & &1.algorithm_id),
          do: {{plan_id, :algorithm, algorithm_id}, plans}

    monitoring_entries ++ input_entries ++ id_entries
  end

  defp monitoring_scopes(entries) do
    crafts =
      for %MonitoringPlan{scope: :spacecraft, spacecraft_id: id} <- entries,
          is_binary(id),
          uniq: true,
          do: id

    mission = MonitoringPlan.resolve(entries, nil)
    mission_scope = if mission == [], do: [], else: [{:mission, mission}]
    mission_scope ++ Enum.map(crafts, &{&1, MonitoringPlan.resolve(entries, &1)})
  end

  @doc false
  @spec lookup(:ets.table(), tuple()) :: list()
  def lookup(table, key) do
    case :ets.lookup(table, key) do
      [{^key, plans}] -> plans
      [] -> []
    end
  end

  defimpl PlanSource do
    alias Cadence.MissionRuntime.SemanticRuntime.CachedPlan

    # From the cache this is one or two reads and no resolution: the cache stores, per parameter,
    # `{plan, :monitoring, parameter_id, :mission}` (the mission entries, which is what every craft
    # without an override of its own runs) and, for each spacecraft that has entries of its own,
    # `{plan, :monitoring, parameter_id, spacecraft_id}` (that craft's resolved set, computed once
    # when the plan is loaded). An update reads its craft's key, else the mission key, never
    # another craft's.
    def monitoring_for(%CachedPlan{table: table, plan_id: plan_id}, parameter_id, craft) do
      own =
        if craft,
          do: CachedPlan.lookup(table, {plan_id, :monitoring, parameter_id, craft}),
          else: []

      case own do
        [] -> CachedPlan.lookup(table, {plan_id, :monitoring, parameter_id, :mission})
        resolved -> resolved
      end
    end

    def algorithms_for_input(%CachedPlan{table: table, plan_id: plan_id}, parameter_id),
      do: CachedPlan.lookup(table, {plan_id, :algorithms_for, parameter_id})

    def algorithms_with_id(%CachedPlan{table: table, plan_id: plan_id}, algorithm_id),
      do: CachedPlan.lookup(table, {plan_id, :algorithm, algorithm_id})

    def empty?(%CachedPlan{empty?: empty?}), do: empty?
  end
end
