defmodule Cadence.Telemetry.Semantics.Runtime.OutputSink do
  @moduledoc """
  The semantic observations' output sink of the Mission runtime.

  `persist/4` is `Observations.persist_many/1`: the transitions, the latest states, the rule
  changes and the alarm episodes are steps of its one transaction, so an episode opens in the
  observation's own transaction, as it always did. `annotate/1` derives the alarm rules of a
  result against the plans it ran under. `recovered_monitoring_states/4` answers a recovering
  partition's monitoring seed from the latest alarm states.
  """

  @behaviour Cadence.MissionRuntime.Engine.Contracts.OutputSink

  alias Cadence.Telemetry.Semantics.{AlarmRules, Observations}

  @impl true
  def init(_plugin_policy), do: nil

  @impl true
  def annotate(%{plans: plans, result: result}),
    do: %{alarm_rules: AlarmRules.for_result(plans, result)}

  @impl true
  def persist(nil, prepared_results, _opts, persisted) do
    with :ok <- Observations.persist_many(prepared_results), do: {:ok, persisted}
  end

  @impl true
  def recovered_monitoring_states(nil, mission_id, policy_ids, effective_states),
    do: Observations.latest_states_in(mission_id, policy_ids, effective_states)
end
