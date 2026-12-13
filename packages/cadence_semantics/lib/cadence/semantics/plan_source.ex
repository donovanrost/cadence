defprotocol Cadence.Semantics.PlanSource do
  @moduledoc """
  What the semantic runtime asks of a compiled plan, by key (#451 T1): the monitoring policies of
  a parameter, the algorithms that read a parameter as an input, the algorithms of an id.

  The runtime asks through this protocol and does not care how the answers are stored.
  `Cadence.Semantics.PlanIndex` answers from a decoded plan map (replay, comparison, tests); a
  node cache can implement it over a table, so a partition holds only a handle and every question
  is one read. Every list answers in the plan's own order, so a result does not depend on which
  implementation served it.
  """

  @doc """
  The monitoring policies of a parameter as `spacecraft_id` runs them
  (`Cadence.Semantics.MonitoringPlan.resolve/2`); `nil` is the mission's own set.
  """
  @spec monitoring_for(t(), binary(), binary() | nil) :: [Cadence.Semantics.MonitoringPlan.t()]
  def monitoring_for(source, parameter_id, spacecraft_id)

  @doc "The algorithms that read `parameter_id` as an input (the caller applies their triggers)."
  @spec algorithms_for_input(t(), binary()) :: [Cadence.Semantics.AlgorithmPlan.t()]
  def algorithms_for_input(source, parameter_id)

  @doc "The algorithms whose id is `algorithm_id`."
  @spec algorithms_with_id(t(), binary()) :: [Cadence.Semantics.AlgorithmPlan.t()]
  def algorithms_with_id(source, algorithm_id)

  @doc "True when the plan has no algorithm and no monitoring policy."
  @spec empty?(t()) :: boolean()
  def empty?(source)
end
