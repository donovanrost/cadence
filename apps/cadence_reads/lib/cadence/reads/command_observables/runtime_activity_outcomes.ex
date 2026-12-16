defmodule Cadence.Reads.CommandObservables.RuntimeActivityOutcomes do
  @moduledoc """
  The command verifier outcomes of the runtime activity dashboard: Commanding's answer to
  `Cadence.MissionRuntime.RuntimeObservables.Contracts.RuntimeActivityOutcomes`, registered in
  `config :cadence_reads, :runtime_activity_outcomes`.
  """

  @behaviour Cadence.MissionRuntime.RuntimeObservables.Contracts.RuntimeActivityOutcomes

  alias Cadence.Control.Commanding

  @impl true
  def outcomes(organization_id, mission_id, release_attempt_ids) do
    Enum.flat_map(release_attempt_ids, fn command_release_attempt_id ->
      Commanding.list_command_verifier_instances(
        organization_id,
        mission_id,
        command_release_attempt_id: command_release_attempt_id
      )
    end)
  end
end
