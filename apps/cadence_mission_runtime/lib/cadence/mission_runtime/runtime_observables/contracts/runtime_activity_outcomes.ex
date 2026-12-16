defmodule Cadence.MissionRuntime.RuntimeObservables.Contracts.RuntimeActivityOutcomes do
  @moduledoc """
  The command outcomes the runtime activity dashboard attaches to its transport rows.

  Mission runtime owns the activity rows; Commanding owns what became of the commands they carry.
  Commanding implements this behaviour and the deployment registers the module in
  `config :cadence_mission_runtime, :runtime_activity_outcomes` (the root's composition block), so
  the runtime activity kind names no Commanding module. A deployment without Commanding leaves it
  unset and the outcome columns stay empty.

  Inversion (DEC-SP-4): config :cadence_mission_runtime, :runtime_activity_outcomes
  """

  @doc """
  The command verifier instances of the given release attempts of the mission, as the verifier
  records (structs or maps with `command_release_attempt_id`, `command_verifier_instance_id`,
  `lifecycle_state`, `matched_record_id`, `failure_reason`), one entry per instance, in attempt order.
  """
  @callback outcomes(
              organization_id :: binary(),
              mission_id :: binary(),
              release_attempt_ids :: [binary()]
            ) :: [struct() | map()]
end
